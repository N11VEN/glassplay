use std::{
    collections::HashSet,
    io::SeekFrom,
    path::Path,
    sync::Arc,
};

use anyhow::Context;
use bytes::Bytes;
use librqbit::{
    AddTorrent, AddTorrentOptions, AddTorrentResponse, DhtSessionConfig, ManagedTorrent, Session,
    SessionOptions, TorrentStatsState,
};
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use tokio::{
    io::{AsyncReadExt, AsyncSeekExt},
    task::AbortHandle,
};

use crate::{
    cache::{CHUNK_SIZE, ChunkKey, DiskCacheManager, RamReadAheadCache},
    parser::{ParsedMediaMeta, parse_media_filename},
};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TorrentFileInfo {
    pub index: usize,
    pub path: String,
    pub size_bytes: u64,
    pub downloaded_bytes: u64,
    pub meta: ParsedMediaMeta,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TorrentInfo {
    pub id: usize,
    pub info_hash: String,
    pub name: String,
    pub state: String,
    pub progress_bytes: u64,
    pub total_bytes: u64,
    pub download_speed_bps: u64,
    pub upload_speed_bps: u64,
    pub peers_connected: usize,
    pub peers_total: usize,
    pub finished: bool,
    pub is_pinned: bool,
    pub error: Option<String>,
    pub files: Vec<TorrentFileInfo>,
}

pub struct TorrentEngine {
    session: Arc<Session>,
    pub ram_cache: Arc<RamReadAheadCache>,
    pub disk_cache: Arc<DiskCacheManager>,
    prebuffer_abort: Mutex<Option<AbortHandle>>,
}

impl TorrentEngine {
    pub async fn new(
        cache_dir: &Path,
        ram_cache: Arc<RamReadAheadCache>,
        disk_cache: Arc<DiskCacheManager>,
    ) -> anyhow::Result<Self> {
        let make_opts = |with_dht: bool, ipv4_only: bool| {
            let mut opts = SessionOptions::default();
            opts.fastresume = false;
            opts.persistence = None;
            opts.concurrent_init_limit = Some(2);
            opts.peer_limit = Some(60);
            opts.ipv4_only = ipv4_only;
            opts.disable_local_service_discovery = true;
            opts.client_name_and_version = Some("GlassPlay/0.1.0".to_string());
            opts.dht = if with_dht {
                Some(DhtSessionConfig {
                    bootstrap_addrs: None,
                    port: None,
                    persistence: None,
                })
            } else {
                None
            };
            opts
        };

        let _ = cache_dir;
        let out_dir = disk_cache.torrents_dir().to_path_buf();
        let session = match Session::new_with_opts(out_dir.clone(), make_opts(true, false)).await {
            Ok(s) => s,
            Err(_) => match Session::new_with_opts(out_dir.clone(), make_opts(true, true)).await {
                Ok(s) => s,
                Err(e) => Session::new_with_opts(out_dir, make_opts(false, true))
                    .await
                    .with_context(|| format!("failed to initialize librqbit Session: {e:#}"))?,
            },
        };

        Ok(Self {
            session,
            ram_cache,
            disk_cache,
            prebuffer_abort: Mutex::new(None),
        })
    }

    pub async fn add_magnet(&self, magnet_uri: &str) -> anyhow::Result<TorrentInfo> {
        let opts = AddTorrentOptions {
            overwrite: true,
            ..Default::default()
        };
        let resp = self
            .session
            .add_torrent(AddTorrent::from_url(magnet_uri), Some(opts))
            .await
            .context("failed to add magnet")?;

        let handle = match resp {
            AddTorrentResponse::Added(_, h) | AddTorrentResponse::AlreadyManaged(_, h) => h,
            AddTorrentResponse::ListOnly(_) => anyhow::bail!("unexpected list_only response"),
        };

        let _ = tokio::time::timeout(
            std::time::Duration::from_secs(6),
            handle.wait_until_initialized(),
        )
        .await;

        Ok(self.build_torrent_info(&handle))
    }

    pub async fn add_torrent_bytes(&self, bytes: Vec<u8>) -> anyhow::Result<TorrentInfo> {
        let opts = AddTorrentOptions {
            overwrite: true,
            ..Default::default()
        };
        let resp = self
            .session
            .add_torrent(AddTorrent::from_bytes(Bytes::from(bytes)), Some(opts))
            .await
            .context("failed to add torrent bytes")?;

        let handle = match resp {
            AddTorrentResponse::Added(_, h) | AddTorrentResponse::AlreadyManaged(_, h) => h,
            AddTorrentResponse::ListOnly(_) => anyhow::bail!("unexpected list_only response"),
        };

        let _ = tokio::time::timeout(
            std::time::Duration::from_secs(4),
            handle.wait_until_initialized(),
        )
        .await;

        Ok(self.build_torrent_info(&handle))
    }

    pub fn list_torrents(&self) -> Vec<TorrentInfo> {
        self.session.with_torrents(|iter| {
            iter.map(|(_, handle)| self.build_torrent_info(handle))
                .collect()
        })
    }

    pub fn get_torrent(&self, id: usize) -> Option<TorrentInfo> {
        self.session
            .get(id.into())
            .map(|handle| self.build_torrent_info(&handle))
    }

    pub fn get_handle(&self, id: usize) -> Option<Arc<ManagedTorrent>> {
        self.session.get(id.into())
    }

    pub async fn remove_torrent(&self, id: usize, delete_files: bool) -> anyhow::Result<()> {
        self.session
            .delete(id.into(), delete_files)
            .await
            .context("failed to remove torrent")
    }

    pub fn active_hashes(&self) -> HashSet<String> {
        self.session.with_torrents(|iter| {
            iter.map(|(_, h)| h.info_hash().as_string().to_ascii_lowercase())
                .collect()
        })
    }

    pub async fn prebuffer_file(
        &self,
        torrent_id: usize,
        file_idx: usize,
        head_mb: usize,
        tail_mb: usize,
    ) -> anyhow::Result<()> {
        let handle = self
            .get_handle(torrent_id)
            .context("torrent not found for prebuffer")?;
        let ram = self.ram_cache.clone();

        if let Some(prev) = self.prebuffer_abort.lock().take() {
            prev.abort();
        }

        let join = tokio::spawn(async move {
            let Ok(mut stream) = handle.stream(file_idx).await else {
                return;
            };
            let len = stream.len();
            let head_limit = ((head_mb.max(2) as u64) * 1024 * 1024).min(len);
            let mut offset = 0u64;
            let mut buf = vec![0u8; CHUNK_SIZE];

            while offset < head_limit {
                let to_read = ((head_limit - offset) as usize).min(CHUNK_SIZE);
                if stream.read_exact(&mut buf[..to_read]).await.is_err() {
                    break;
                }
                let chunk_idx = offset / CHUNK_SIZE as u64;
                ram.put(
                    ChunkKey {
                        torrent_id,
                        file_idx,
                        chunk_idx,
                    },
                    Bytes::copy_from_slice(&buf[..to_read]),
                );
                offset += to_read as u64;
            }

            let tail_bytes = (tail_mb.max(1) as u64) * 1024 * 1024;
            if len > head_limit + tail_bytes {
                let tail_start = ((len - tail_bytes) / CHUNK_SIZE as u64) * CHUNK_SIZE as u64;
                if stream.seek(SeekFrom::Start(tail_start)).await.is_ok() {
                    let mut pos = tail_start;
                    while pos < len {
                        let to_read = ((len - pos) as usize).min(CHUNK_SIZE);
                        if stream.read_exact(&mut buf[..to_read]).await.is_err() {
                            break;
                        }
                        let chunk_idx = pos / CHUNK_SIZE as u64;
                        ram.put(
                            ChunkKey {
                                torrent_id,
                                file_idx,
                                chunk_idx,
                            },
                            Bytes::copy_from_slice(&buf[..to_read]),
                        );
                        pos += to_read as u64;
                    }
                }
            }
        });

        *self.prebuffer_abort.lock() = Some(join.abort_handle());
        Ok(())
    }

    fn build_torrent_info(&self, handle: &Arc<ManagedTorrent>) -> TorrentInfo {
        let id = handle.id();
        let info_hash = handle.info_hash().as_string().to_ascii_lowercase();
        let name = handle
            .name()
            .unwrap_or_else(|| format!("Torrent #{id}"));
        let stats = handle.stats();

        let state_str = match stats.state {
            TorrentStatsState::Initializing { .. } => "initializing",
            TorrentStatsState::Live => "live",
            TorrentStatsState::Paused => "paused",
            TorrentStatsState::Error => "error",
        }
        .to_string();

        let (dl_bps, ul_bps, peers_connected, peers_total) = match &stats.live {
            Some(live) => {
                let down = (live.download_speed.mbps * 125_000.0).max(0.0) as u64;
                let up = (live.upload_speed.mbps * 125_000.0).max(0.0) as u64;
                let ps = &live.snapshot.peer_stats;
                (down, up, ps.live as usize, ps.seen as usize)
            }
            None => (0, 0, 0, 0),
        };

        let mut files = Vec::new();
        let _ = handle.with_metadata(|meta| {
            for (idx, fi) in meta.file_infos.iter().enumerate() {
                let rel_path = fi.relative_filename.to_string_lossy().replace('\\', "/");
                let downloaded = stats.file_progress.get(idx).copied().unwrap_or(0);
                let parsed = parse_media_filename(&rel_path, &name);
                files.push(TorrentFileInfo {
                    index: idx,
                    path: rel_path,
                    size_bytes: fi.len,
                    downloaded_bytes: downloaded,
                    meta: parsed,
                });
            }
        });

        files.sort_by(|a, b| {
            (
                !a.meta.is_video,
                a.meta.season.unwrap_or(u32::MAX),
                a.meta.episode.unwrap_or(u32::MAX),
                &a.path,
            )
                .cmp(&(
                    !b.meta.is_video,
                    b.meta.season.unwrap_or(u32::MAX),
                    b.meta.episode.unwrap_or(u32::MAX),
                    &b.path,
                ))
        });

        let is_pinned = self.disk_cache.is_pinned(&info_hash);

        TorrentInfo {
            id,
            info_hash,
            name,
            state: state_str,
            progress_bytes: stats.progress_bytes,
            total_bytes: stats.total_bytes,
            download_speed_bps: dl_bps,
            upload_speed_bps: ul_bps,
            peers_connected,
            peers_total,
            finished: stats.finished,
            is_pinned,
            error: stats.error,
            files,
        }
    }
}
