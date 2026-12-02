use parking_lot::RwLock;
use reqwest::Client;
use serde::{Deserialize, Serialize};
use serde_json::json;

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct TorrServerConfig {
    pub enabled: bool,
    pub base_url: String,
    pub username: Option<String>,
    pub password: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TorrServerTorrent {
    pub hash: String,
    pub title: String,
    pub poster: Option<String>,
    pub torrent_size: u64,
    pub file_stats: Vec<TorrServerFileStat>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TorrServerFileStat {
    pub id: usize,
    pub path: String,
    pub length: u64,
}

pub struct TorrServerClient {
    config: RwLock<TorrServerConfig>,
    http: Client,
}

impl TorrServerClient {
    pub fn new() -> Self {
        let http = Client::builder()
            .timeout(std::time::Duration::from_secs(12))
            .build()
            .unwrap_or_else(|_| Client::new());
        Self {
            config: RwLock::new(TorrServerConfig::default()),
            http,
        }
    }

    pub fn configure(&self, mut cfg: TorrServerConfig) {
        cfg.base_url = cfg.base_url.trim_end_matches('/').to_string();
        *self.config.write() = cfg;
    }

    pub fn config(&self) -> TorrServerConfig {
        self.config.read().clone()
    }

    fn apply_auth(&self, req: reqwest::RequestBuilder, cfg: &TorrServerConfig) -> reqwest::RequestBuilder {
        match (&cfg.username, &cfg.password) {
            (Some(u), p) if !u.is_empty() => req.basic_auth(u, p.as_deref()),
            _ => req,
        }
    }

    pub async fn ping(&self) -> anyhow::Result<String> {
        let cfg = self.config();
        anyhow::ensure!(!cfg.base_url.is_empty(), "TorrServer URL is not configured");
        let url = format!("{}/echo", cfg.base_url);
        let resp = self.apply_auth(self.http.get(url), &cfg).send().await?;
        anyhow::ensure!(resp.status().is_success(), "TorrServer HTTP {}", resp.status());
        Ok(resp.text().await?)
    }

    pub async fn list(&self) -> anyhow::Result<Vec<TorrServerTorrent>> {
        let cfg = self.config();
        anyhow::ensure!(!cfg.base_url.is_empty(), "TorrServer URL is not configured");
        let url = format!("{}/torrents", cfg.base_url);
        let resp = self
            .apply_auth(self.http.post(url), &cfg)
            .json(&json!({ "action": "list" }))
            .send()
            .await?;
        anyhow::ensure!(resp.status().is_success(), "TorrServer HTTP {}", resp.status());
        let raw: serde_json::Value = resp.json().await?;
        let arr = raw.as_array().cloned().unwrap_or_default();
        let mut out = Vec::with_capacity(arr.len());
        for item in arr {
            let hash = item["hash"].as_str().unwrap_or_default().to_string();
            let title = item["title"]
                .as_str()
                .or_else(|| item["name"].as_str())
                .unwrap_or(&hash)
                .to_string();
            let poster = item["poster"].as_str().map(|s| s.to_string());
            let torrent_size = item["torrent_size"].as_u64().unwrap_or(0);
            let mut file_stats = Vec::new();
            if let Some(files) = item["file_stats"].as_array() {
                for f in files {
                    file_stats.push(TorrServerFileStat {
                        id: f["id"].as_u64().unwrap_or(0) as usize,
                        path: f["path"].as_str().unwrap_or_default().to_string(),
                        length: f["length"].as_u64().unwrap_or(0),
                    });
                }
            }
            out.push(TorrServerTorrent {
                hash,
                title,
                poster,
                torrent_size,
                file_stats,
            });
        }
        Ok(out)
    }

    pub async fn add(&self, link: &str, title: Option<&str>) -> anyhow::Result<String> {
        let cfg = self.config();
        anyhow::ensure!(!cfg.base_url.is_empty(), "TorrServer URL is not configured");
        let url = format!("{}/torrents", cfg.base_url);
        let resp = self
            .apply_auth(self.http.post(url), &cfg)
            .json(&json!({
                "action": "add",
                "link": link,
                "title": title.unwrap_or(""),
                "save_to_db": true
            }))
            .send()
            .await?;
        anyhow::ensure!(resp.status().is_success(), "TorrServer HTTP {}", resp.status());
        let val: serde_json::Value = resp.json().await?;
        Ok(val["hash"].as_str().unwrap_or_default().to_string())
    }

    pub fn stream_url(&self, hash: &str, file_id: usize, filename: &str) -> anyhow::Result<String> {
        let cfg = self.config();
        anyhow::ensure!(!cfg.base_url.is_empty(), "TorrServer URL is not configured");
        let safe_name = urlencoding::encode(
            filename
                .rsplit(['/', '\\'])
                .next()
                .unwrap_or("video.mkv"),
        );
        Ok(format!(
            "{}/stream/{}?link={}&index={}&play",
            cfg.base_url, safe_name, hash, file_id
        ))
    }
}
