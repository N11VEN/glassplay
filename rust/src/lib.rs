pub mod cache;
pub mod parser;
pub mod server;
pub mod torrent;
pub mod torrserver;

use std::{
    ffi::{CStr, CString},
    os::raw::c_char,
    path::PathBuf,
    sync::{Arc, OnceLock},
};

use anyhow::Context;
use base64::Engine as _;
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use tokio::runtime::Runtime;

use crate::{
    cache::{CachePolicy, DiskCacheManager, RamReadAheadCache},
    server::start_http_server,
    torrent::TorrentEngine,
    torrserver::{TorrServerClient, TorrServerConfig},
};

static RUNTIME: OnceLock<Runtime> = OnceLock::new();
static STATE: OnceLock<Mutex<Option<AppState>>> = OnceLock::new();
static TORRSERVER: OnceLock<Arc<TorrServerClient>> = OnceLock::new();

struct AppState {
    http_port: u16,
    engine: Arc<TorrentEngine>,
}

fn torrserver_client() -> Arc<TorrServerClient> {
    TORRSERVER
        .get_or_init(|| Arc::new(TorrServerClient::new()))
        .clone()
}

fn runtime() -> &'static Runtime {
    RUNTIME.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .worker_threads(4)
            .build()
            .expect("failed to create tokio runtime")
    })
}

fn state_slot() -> &'static Mutex<Option<AppState>> {
    STATE.get_or_init(|| Mutex::new(None))
}

#[derive(Debug, Deserialize)]
#[serde(tag = "cmd", content = "args")]
enum EngineRequest {
    Init {
        cache_dir: String,
        #[serde(default)]
        policy: CachePolicy,
    },
    AddMagnet {
        uri: String,
    },
    AddTorrentBytes {
        bytes_b64: String,
    },
    ListTorrents,
    GetTorrent {
        id: usize,
    },
    RemoveTorrent {
        id: usize,
        #[serde(default)]
        delete_files: bool,
    },
    GetStreamUrl {
        torrent_id: usize,
        file_idx: usize,
    },
    PrebufferFile {
        torrent_id: usize,
        file_idx: usize,
        #[serde(default = "default_head_mb")]
        head_mb: usize,
        #[serde(default = "default_tail_mb")]
        tail_mb: usize,
    },
    SetKeepOffline {
        info_hash: String,
        keep: bool,
    },
    UpdateCachePolicy {
        policy: CachePolicy,
    },
    GetCacheStats,
    ClearCache,
    TorrServerConfigure {
        config: TorrServerConfig,
    },
    TorrServerPing,
    TorrServerList,
    TorrServerAdd {
        link: String,
        title: Option<String>,
    },
    TorrServerStreamUrl {
        hash: String,
        file_id: usize,
        filename: String,
    },
}

fn default_head_mb() -> usize {
    16
}
fn default_tail_mb() -> usize {
    2
}

#[derive(Serialize)]
struct EngineResponse {
    ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    data: Option<Value>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
}

fn require_state() -> anyhow::Result<(u16, Arc<TorrentEngine>)> {
    let guard = state_slot().lock();
    let s = guard.as_ref().context("GlassPlay core is not initialized")?;
    Ok((s.http_port, s.engine.clone()))
}

async fn handle_request(req: EngineRequest) -> anyhow::Result<Value> {
    match req {
        EngineRequest::Init { cache_dir, policy } => {
            if let Some(existing) = state_slot().lock().as_ref() {
                return Ok(json!({ "http_port": existing.http_port }));
            }
            let base = PathBuf::from(&cache_dir);
            let ram = Arc::new(RamReadAheadCache::new(policy.ram_buffer_mb));
            let disk = Arc::new(DiskCacheManager::new(&base, policy)?);
            let engine = Arc::new(TorrentEngine::new(&base, ram, disk).await?);
            let port = start_http_server(engine.clone()).await?;

            let mut guard = state_slot().lock();
            if guard.is_none() {
                *guard = Some(AppState {
                    http_port: port,
                    engine,
                });
            }
            let actual_port = guard.as_ref().unwrap().http_port;
            Ok(json!({ "http_port": actual_port }))
        }
        EngineRequest::AddMagnet { uri } => {
            let (_, engine) = require_state()?;
            let info = engine.add_magnet(&uri).await?;
            Ok(serde_json::to_value(info)?)
        }
        EngineRequest::AddTorrentBytes { bytes_b64 } => {
            let (_, engine) = require_state()?;
            let raw = base64::engine::general_purpose::STANDARD
                .decode(bytes_b64.trim())
                .context("invalid base64 torrent payload")?;
            let info = engine.add_torrent_bytes(raw).await?;
            Ok(serde_json::to_value(info)?)
        }
        EngineRequest::ListTorrents => {
            let (_, engine) = require_state()?;
            Ok(serde_json::to_value(engine.list_torrents())?)
        }
        EngineRequest::GetTorrent { id } => {
            let (_, engine) = require_state()?;
            Ok(serde_json::to_value(engine.get_torrent(id))?)
        }
        EngineRequest::RemoveTorrent { id, delete_files } => {
            let (_, engine) = require_state()?;
            engine.remove_torrent(id, delete_files).await?;
            Ok(json!({ "removed": true }))
        }
        EngineRequest::GetStreamUrl {
            torrent_id,
            file_idx,
        } => {
            let (port, engine) = require_state()?;
            anyhow::ensure!(
                engine.get_handle(torrent_id).is_some(),
                "torrent {torrent_id} not found"
            );
            Ok(json!({
                "url": format!("http://127.0.0.1:{port}/stream/{torrent_id}/{file_idx}")
            }))
        }
        EngineRequest::PrebufferFile {
            torrent_id,
            file_idx,
            head_mb,
            tail_mb,
        } => {
            let (_, engine) = require_state()?;
            engine
                .prebuffer_file(torrent_id, file_idx, head_mb, tail_mb)
                .await?;
            Ok(json!({ "prebuffering": true }))
        }
        EngineRequest::SetKeepOffline { info_hash, keep } => {
            let (_, engine) = require_state()?;
            engine.disk_cache.set_keep_offline(&info_hash, keep)?;
            Ok(json!({ "info_hash": info_hash, "keep": keep }))
        }
        EngineRequest::UpdateCachePolicy { policy } => {
            let (_, engine) = require_state()?;
            engine.ram_cache.set_limit_mb(policy.ram_buffer_mb);
            engine.disk_cache.update_policy(policy);
            let freed = engine.disk_cache.enforce_disk_quota(&engine.active_hashes());
            Ok(json!({ "freed_bytes": freed }))
        }
        EngineRequest::GetCacheStats => {
            let (_, engine) = require_state()?;
            let stats = engine.disk_cache.get_stats(&engine.ram_cache);
            Ok(serde_json::to_value(stats)?)
        }
        EngineRequest::ClearCache => {
            let (_, engine) = require_state()?;
            engine.ram_cache.clear();
            let freed = engine.disk_cache.clear_non_pinned(&engine.active_hashes());
            Ok(json!({ "freed_bytes": freed }))
        }
        EngineRequest::TorrServerConfigure { config } => {
            torrserver_client().configure(config);
            Ok(json!({ "configured": true }))
        }
        EngineRequest::TorrServerPing => {
            let echo = torrserver_client().ping().await?;
            Ok(json!({ "echo": echo }))
        }
        EngineRequest::TorrServerList => {
            let list = torrserver_client().list().await?;
            Ok(serde_json::to_value(list)?)
        }
        EngineRequest::TorrServerAdd { link, title } => {
            let hash = torrserver_client().add(&link, title.as_deref()).await?;
            Ok(json!({ "hash": hash }))
        }
        EngineRequest::TorrServerStreamUrl {
            hash,
            file_id,
            filename,
        } => {
            let url = torrserver_client().stream_url(&hash, file_id, &filename)?;
            Ok(json!({ "url": url }))
        }
    }
}

#[no_mangle]
pub extern "C" fn glassplay_invoke(req_ptr: *const c_char) -> *mut c_char {
    let resp = if req_ptr.is_null() {
        EngineResponse {
            ok: false,
            data: None,
            error: Some("null request pointer".to_string()),
        }
    } else {
        let c_str = unsafe { CStr::from_ptr(req_ptr) };
        match c_str.to_str() {
            Ok(json_str) => match serde_json::from_str::<EngineRequest>(json_str) {
                Ok(req) => match runtime().block_on(handle_request(req)) {
                    Ok(data) => EngineResponse {
                        ok: true,
                        data: Some(data),
                        error: None,
                    },
                    Err(e) => EngineResponse {
                        ok: false,
                        data: None,
                        error: Some(format!("{e:#}")),
                    },
                },
                Err(e) => EngineResponse {
                    ok: false,
                    data: None,
                    error: Some(format!("invalid request json: {e}")),
                },
            },
            Err(e) => EngineResponse {
                ok: false,
                data: None,
                error: Some(format!("invalid utf8: {e}")),
            },
        }
    };

    let out = serde_json::to_string(&resp)
        .unwrap_or_else(|_| r#"{"ok":false,"error":"serialization error"}"#.to_string());
    CString::new(out)
        .unwrap_or_else(|_| CString::new(r#"{"ok":false,"error":"interior nul"}"#).unwrap())
        .into_raw()
}

#[no_mangle]
pub extern "C" fn glassplay_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            let _ = CString::from_raw(ptr);
        }
    }
}
