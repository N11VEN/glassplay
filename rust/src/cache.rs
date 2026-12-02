use std::{
    collections::HashSet,
    fs,
    num::NonZeroUsize,
    path::{Path, PathBuf},
};

use bytes::Bytes;
use lru::LruCache;
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};

pub const CHUNK_SIZE: usize = 512 * 1024; // 512 KiB

#[derive(Debug, Clone, Hash, PartialEq, Eq)]
pub struct ChunkKey {
    pub torrent_id: usize,
    pub file_idx: usize,
    pub chunk_idx: u64,
}

pub struct RamReadAheadCache {
    inner: Mutex<RamCacheInner>,
}

struct RamCacheInner {
    max_bytes: usize,
    used_bytes: usize,
    lru: LruCache<ChunkKey, Bytes>,
}

impl RamReadAheadCache {
    pub fn new(max_mb: usize) -> Self {
        let max_bytes = max_mb.max(8) * 1024 * 1024;
        let cap = NonZeroUsize::new((max_bytes / CHUNK_SIZE).max(16) * 2).unwrap();
        Self {
            inner: Mutex::new(RamCacheInner {
                max_bytes,
                used_bytes: 0,
                lru: LruCache::new(cap),
            }),
        }
    }

    pub fn set_limit_mb(&self, max_mb: usize) {
        let mut g = self.inner.lock();
        g.max_bytes = max_mb.max(8) * 1024 * 1024;
        while g.used_bytes > g.max_bytes {
            if let Some((_, evicted)) = g.lru.pop_lru() {
                g.used_bytes = g.used_bytes.saturating_sub(evicted.len());
            } else {
                break;
            }
        }
    }

    pub fn get(&self, key: &ChunkKey) -> Option<Bytes> {
        let mut g = self.inner.lock();
        g.lru.get(key).cloned()
    }

    pub fn put(&self, key: ChunkKey, data: Bytes) {
        let mut g = self.inner.lock();
        let data_len = data.len();
        if data_len > g.max_bytes {
            return;
        }
        if let Some(prev) = g.lru.put(key, data) {
            g.used_bytes = g.used_bytes.saturating_sub(prev.len());
        }
        g.used_bytes += data_len;
        while g.used_bytes > g.max_bytes {
            if let Some((_, evicted)) = g.lru.pop_lru() {
                g.used_bytes = g.used_bytes.saturating_sub(evicted.len());
            } else {
                break;
            }
        }
    }

    pub fn clear(&self) {
        let mut g = self.inner.lock();
        g.lru.clear();
        g.used_bytes = 0;
    }

    pub fn stats(&self) -> (u64, u64) {
        let g = self.inner.lock();
        (g.used_bytes as u64, g.max_bytes as u64)
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CachePolicy {
    pub ram_buffer_mb: usize,
    pub disk_cache_limit_mb: u64,
    pub auto_clear_on_exit: bool,
}

impl Default for CachePolicy {
    fn default() -> Self {
        Self {
            ram_buffer_mb: 128,
            disk_cache_limit_mb: 4096,
            auto_clear_on_exit: false,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CacheStats {
    pub ram_used_bytes: u64,
    pub ram_limit_bytes: u64,
    pub disk_cache_bytes: u64,
    pub disk_limit_bytes: u64,
    pub offline_bytes: u64,
    pub pinned_count: usize,
}

pub struct DiskCacheManager {
    torrents_dir: PathBuf,
    pinned_file: PathBuf,
    pinned: Mutex<HashSet<String>>,
    policy: Mutex<CachePolicy>,
}

impl DiskCacheManager {
    pub fn new(base_cache_dir: &Path, policy: CachePolicy) -> anyhow::Result<Self> {
        let torrents_dir = base_cache_dir.join("torrents");
        fs::create_dir_all(&torrents_dir)?;
        let pinned_file = base_cache_dir.join("pinned.json");
        let pinned_set: HashSet<String> = if pinned_file.exists() {
            let raw = fs::read_to_string(&pinned_file).unwrap_or_default();
            serde_json::from_str(&raw).unwrap_or_default()
        } else {
            HashSet::new()
        };

        Ok(Self {
            torrents_dir,
            pinned_file,
            pinned: Mutex::new(pinned_set),
            policy: Mutex::new(policy),
        })
    }

    pub fn torrents_dir(&self) -> &Path {
        &self.torrents_dir
    }

    pub fn update_policy(&self, policy: CachePolicy) {
        *self.policy.lock() = policy;
    }

    pub fn policy(&self) -> CachePolicy {
        self.policy.lock().clone()
    }

    pub fn is_pinned(&self, info_hash: &str) -> bool {
        self.pinned.lock().contains(&info_hash.to_ascii_lowercase())
    }

    pub fn set_keep_offline(&self, info_hash: &str, keep: bool) -> anyhow::Result<()> {
        let key = info_hash.to_ascii_lowercase();
        let snapshot: Vec<String> = {
            let mut g = self.pinned.lock();
            if keep {
                g.insert(key);
            } else {
                g.remove(&key);
            }
            g.iter().cloned().collect()
        };
        let json = serde_json::to_string_pretty(&snapshot)?;
        fs::write(&self.pinned_file, json)?;
        Ok(())
    }

    pub fn get_stats(&self, ram: &RamReadAheadCache) -> CacheStats {
        let (ram_used, ram_limit) = ram.stats();
        let policy = self.policy();
        let pinned = self.pinned.lock().clone();

        let mut disk_cache_bytes = 0u64;
        let mut offline_bytes = 0u64;

        if let Ok(entries) = fs::read_dir(&self.torrents_dir) {
            for entry in entries.flatten() {
                let name = entry.file_name().to_string_lossy().to_ascii_lowercase();
                let sz = dir_size(&entry.path());
                if pinned.contains(&name) {
                    offline_bytes += sz;
                } else {
                    disk_cache_bytes += sz;
                }
            }
        }

        CacheStats {
            ram_used_bytes: ram_used,
            ram_limit_bytes: ram_limit,
            disk_cache_bytes,
            disk_limit_bytes: policy.disk_cache_limit_mb * 1024 * 1024,
            offline_bytes,
            pinned_count: pinned.len(),
        }
    }

    pub fn enforce_disk_quota(&self, active_hashes: &HashSet<String>) -> u64 {
        let limit = self.policy.lock().disk_cache_limit_mb * 1024 * 1024;
        let pinned = self.pinned.lock().clone();
        let mut candidates = Vec::new();
        let mut total_non_pinned = 0u64;

        if let Ok(entries) = fs::read_dir(&self.torrents_dir) {
            for entry in entries.flatten() {
                let name = entry.file_name().to_string_lossy().to_ascii_lowercase();
                if pinned.contains(&name) {
                    continue;
                }
                let path = entry.path();
                let sz = dir_size(&path);
                total_non_pinned += sz;
                if !active_hashes.contains(&name) {
                    let mtime = entry
                        .metadata()
                        .and_then(|m| m.modified())
                        .unwrap_or(std::time::SystemTime::UNIX_EPOCH);
                    candidates.push((mtime, sz, path));
                }
            }
        }

        if total_non_pinned <= limit {
            return 0;
        }

        candidates.sort_by_key(|(mtime, _, _)| *mtime);
        let mut freed = 0u64;
        for (_, sz, path) in candidates {
            if total_non_pinned.saturating_sub(freed) <= limit {
                break;
            }
            if remove_path_any(&path).is_ok() {
                freed += sz;
            }
        }
        freed
    }

    pub fn clear_non_pinned(&self, active_hashes: &HashSet<String>) -> u64 {
        let pinned = self.pinned.lock().clone();
        let mut freed = 0u64;
        if let Ok(entries) = fs::read_dir(&self.torrents_dir) {
            for entry in entries.flatten() {
                let name = entry.file_name().to_string_lossy().to_ascii_lowercase();
                if pinned.contains(&name) || active_hashes.contains(&name) {
                    continue;
                }
                let path = entry.path();
                let sz = dir_size(&path);
                if remove_path_any(&path).is_ok() {
                    freed += sz;
                }
            }
        }
        freed
    }
}

fn remove_path_any(path: &Path) -> std::io::Result<()> {
    if path.is_dir() {
        fs::remove_dir_all(path)
    } else {
        fs::remove_file(path)
    }
}

fn dir_size(path: &Path) -> u64 {
    let Ok(meta) = fs::metadata(path) else {
        return 0;
    };
    if meta.is_file() {
        return meta.len();
    }
    let mut sum = 0u64;
    if let Ok(entries) = fs::read_dir(path) {
        for entry in entries.flatten() {
            sum += dir_size(&entry.path());
        }
    }
    sum
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ram_cache_enforces_byte_limit() {
        let cache = RamReadAheadCache::new(8); // 8 MiB min
        for i in 0..24u64 {
            let key = ChunkKey {
                torrent_id: 1,
                file_idx: 0,
                chunk_idx: i,
            };
            cache.put(key, Bytes::from(vec![0xAB; CHUNK_SIZE]));
        }
        let (used, limit) = cache.stats();
        assert!(used <= limit);
        assert_eq!(limit, 8 * 1024 * 1024);
    }

    #[test]
    fn disk_cache_respects_pinned_hashes() {
        let tmp = std::env::temp_dir().join(format!("glassplay_cache_test_{}", std::process::id()));
        let _ = fs::remove_dir_all(&tmp);
        let mgr = DiskCacheManager::new(
            &tmp,
            CachePolicy {
                ram_buffer_mb: 16,
                disk_cache_limit_mb: 1,
                auto_clear_on_exit: false,
            },
        )
        .unwrap();

        let pinned_dir = mgr.torrents_dir().join("aaaa1111");
        let temp_dir = mgr.torrents_dir().join("bbbb2222");
        fs::create_dir_all(&pinned_dir).unwrap();
        fs::create_dir_all(&temp_dir).unwrap();
        fs::write(pinned_dir.join("movie.mkv"), vec![1u8; 2 * 1024 * 1024]).unwrap();
        fs::write(temp_dir.join("ep1.mkv"), vec![2u8; 2 * 1024 * 1024]).unwrap();

        mgr.set_keep_offline("aaaa1111", true).unwrap();
        let freed = mgr.enforce_disk_quota(&HashSet::new());
        assert!(freed >= 2 * 1024 * 1024);
        assert!(pinned_dir.exists());
        assert!(!temp_dir.exists());

        let _ = fs::remove_dir_all(&tmp);
    }
}
