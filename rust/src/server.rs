use std::{io::SeekFrom, net::SocketAddr, sync::Arc};

use axum::{
    Router,
    body::Body,
    extract::{Path, State},
    http::{HeaderMap, HeaderValue, Method, StatusCode, header},
    response::{IntoResponse, Response},
    routing::get,
};
use bytes::Bytes;
use futures::stream;
use tokio::{
    io::{AsyncReadExt, AsyncSeekExt},
    net::TcpListener,
};
use tower_http::cors::CorsLayer;

use crate::{
    cache::{CHUNK_SIZE, ChunkKey},
    torrent::TorrentEngine,
};

#[derive(Clone)]
struct ServerState {
    engine: Arc<TorrentEngine>,
}

pub async fn start_http_server(engine: Arc<TorrentEngine>) -> anyhow::Result<u16> {
    let listener = TcpListener::bind(SocketAddr::from(([127, 0, 0, 1], 0))).await?;
    let port = listener.local_addr()?.port();

    let app = build_router(engine);
    tokio::spawn(async move {
        let _ = axum::serve(listener, app).await;
    });

    Ok(port)
}

fn build_router(engine: Arc<TorrentEngine>) -> Router {
    Router::new()
        .route("/health", get(|| async { (StatusCode::OK, "ok") }))
        .route("/stream/{torrent_id}/{file_idx}", get(stream_handler).head(stream_handler))
        .layer(CorsLayer::permissive())
        .with_state(ServerState { engine })
}

async fn stream_handler(
    State(state): State<ServerState>,
    Path((torrent_id, file_idx)): Path<(usize, usize)>,
    method: Method,
    headers: HeaderMap,
) -> Response {
    let Some(handle) = state.engine.get_handle(torrent_id) else {
        return (StatusCode::NOT_FOUND, "torrent not found").into_response();
    };

    let file_name = handle
        .with_metadata(|m| {
            m.file_infos
                .get(file_idx)
                .map(|f| f.relative_filename.to_string_lossy().to_string())
        })
        .ok()
        .flatten()
        .unwrap_or_else(|| "video.mkv".to_string());

    let Ok(file_stream) = handle.stream(file_idx).await else {
        return (StatusCode::NOT_FOUND, "file stream unavailable").into_response();
    };

    let total_len = file_stream.len();
    if total_len == 0 {
        return (StatusCode::NO_CONTENT, "").into_response();
    }

    let range_header = headers
        .get(header::RANGE)
        .and_then(|v| v.to_str().ok());

    let (start, end, is_partial) = match parse_range_header(range_header, total_len) {
        Ok(Some((s, e))) => (s, e, true),
        Ok(None) => (0, total_len - 1, false),
        Err(_) => {
            let mut resp = (StatusCode::RANGE_NOT_SATISFIABLE, "invalid range").into_response();
            if let Ok(val) = HeaderValue::from_str(&format!("bytes */{total_len}")) {
                resp.headers_mut().insert(header::CONTENT_RANGE, val);
            }
            return resp;
        }
    };

    let content_len = end - start + 1;
    let content_type = mime_for_filename(&file_name);
    let status = if is_partial {
        StatusCode::PARTIAL_CONTENT
    } else {
        StatusCode::OK
    };

    let mut builder = Response::builder()
        .status(status)
        .header(header::ACCEPT_RANGES, "bytes")
        .header(header::CONTENT_TYPE, content_type)
        .header(header::CONTENT_LENGTH, content_len.to_string());

    if is_partial {
        builder = builder.header(
            header::CONTENT_RANGE,
            format!("bytes {start}-{end}/{total_len}"),
        );
    }

    if method == Method::HEAD {
        return builder.body(Body::empty()).unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response());
    }

    let ram = state.engine.ram_cache.clone();
    let stream_state = (file_stream, ram, torrent_id, file_idx, start, end, total_len);

    let body_stream = stream::unfold(stream_state, |(mut fs, ram, tid, fid, pos, end, total)| async move {
        if pos > end {
            return None;
        }
        let chunk_idx = pos / CHUNK_SIZE as u64;
        let chunk_start = chunk_idx * CHUNK_SIZE as u64;
        let offset_in_chunk = (pos - chunk_start) as usize;

        let chunk_bytes = if let Some(cached) = ram.get(&ChunkKey {
            torrent_id: tid,
            file_idx: fid,
            chunk_idx,
        }) {
            cached
        } else {
            let expected_len = ((total - chunk_start) as usize).min(CHUNK_SIZE);
            if fs.seek(SeekFrom::Start(chunk_start)).await.is_err() {
                return Some((Err(std::io::Error::other("seek failed")), (fs, ram, tid, fid, end + 1, end, total)));
            }
            let mut buf = vec![0u8; expected_len];
            let mut read_total = 0usize;
            while read_total < expected_len {
                match fs.read(&mut buf[read_total..]).await {
                    Ok(0) => break,
                    Ok(n) => read_total += n,
                    Err(e) => {
                        return Some((Err(e), (fs, ram, tid, fid, end + 1, end, total)));
                    }
                }
            }
            buf.truncate(read_total);
            let bytes = Bytes::from(buf);
            if !bytes.is_empty() {
                ram.put(
                    ChunkKey {
                        torrent_id: tid,
                        file_idx: fid,
                        chunk_idx,
                    },
                    bytes.clone(),
                );
            }
            bytes
        };

        if offset_in_chunk >= chunk_bytes.len() {
            return None;
        }
        let avail = chunk_bytes.len() - offset_in_chunk;
        let remaining = (end - pos + 1) as usize;
        let take = avail.min(remaining);
        let slice = chunk_bytes.slice(offset_in_chunk..offset_in_chunk + take);
        let next_pos = pos + take as u64;
        Some((Ok::<Bytes, std::io::Error>(slice), (fs, ram, tid, fid, next_pos, end, total)))
    });

    builder
        .body(Body::from_stream(body_stream))
        .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response())
}

pub fn parse_range_header(
    header_val: Option<&str>,
    total_len: u64,
) -> Result<Option<(u64, u64)>, ()> {
    let Some(raw) = header_val else {
        return Ok(None);
    };
    let trimmed = raw.trim();
    let Some(spec) = trimmed.strip_prefix("bytes=") else {
        return Err(());
    };
    let first = spec.split(',').next().unwrap_or("").trim();
    let Some((s_str, e_str)) = first.split_once('-') else {
        return Err(());
    };
    if total_len == 0 {
        return Err(());
    }
    if s_str.is_empty() {
        let suffix: u64 = e_str.parse().map_err(|_| ())?;
        if suffix == 0 {
            return Err(());
        }
        let start = total_len.saturating_sub(suffix);
        return Ok(Some((start, total_len - 1)));
    }
    let start: u64 = s_str.parse().map_err(|_| ())?;
    if start >= total_len {
        return Err(());
    }
    let end = if e_str.is_empty() {
        total_len - 1
    } else {
        let e: u64 = e_str.parse().map_err(|_| ())?;
        e.min(total_len - 1)
    };
    if end < start {
        return Err(());
    }
    Ok(Some((start, end)))
}

fn mime_for_filename(name: &str) -> &'static str {
    let ext = name.rsplit('.').next().unwrap_or("").to_ascii_lowercase();
    match ext.as_str() {
        "mkv" => "video/x-matroska",
        "mp4" | "m4v" => "video/mp4",
        "webm" => "video/webm",
        "ts" | "m2ts" => "video/mp2t",
        "avi" => "video/x-msvideo",
        "mov" => "video/quicktime",
        _ => "application/octet-stream",
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_valid_and_invalid_ranges() {
        assert_eq!(parse_range_header(None, 1000).unwrap(), None);
        assert_eq!(parse_range_header(Some("bytes=0-99"), 1000).unwrap(), Some((0, 99)));
        assert_eq!(parse_range_header(Some("bytes=500-"), 1000).unwrap(), Some((500, 999)));
        assert_eq!(parse_range_header(Some("bytes=-200"), 1000).unwrap(), Some((800, 999)));
        assert_eq!(parse_range_header(Some("bytes=900-5000"), 1000).unwrap(), Some((900, 999)));
        assert!(parse_range_header(Some("bytes=1000-1001"), 1000).is_err());
        assert!(parse_range_header(Some("bytes=500-100"), 1000).is_err());
    }
}
