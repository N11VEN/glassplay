use once_cell::sync::Lazy;
use regex::Regex;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct ParsedMediaMeta {
    pub is_video: bool,
    pub series_key: String,
    pub display_title: String,
    pub season: Option<u32>,
    pub episode: Option<u32>,
    pub resolution: Option<String>,
    pub hdr_tags: Vec<String>,
    pub video_codec: Option<String>,
    pub release_group: Option<String>,
}

static RE_SXXEXX: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)(?:^|[\s._\-\[\(])S(\d{1,2})\s*E(\d{1,3})(?:$|[\s._\-\]\)])").unwrap()
});
static RE_NXNN: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)(?:^|[\s._\-\[\(])(\d{1,2})x(\d{1,3})(?:$|[\s._\-\]\)])").unwrap()
});
static RE_RU_SE_EP: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)(\d{1,2})\s*(?:сезон|season)\D{0,12}(\d{1,3})\s*(?:серия|сер\.?|ep\.?|episode)")
        .unwrap()
});
static RE_RU_EP_ONLY: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)(?:^|[\s._\-\[\(])(?:(\d{1,3})\s*(?:серия|сер\.?)|(?:серия|сер\.?|ep\.?|episode)\s*(\d{1,3}))(?:$|[\s._\-\]\)])")
        .unwrap()
});
static RE_SEASON_FOLDER: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)(?:season|сезон|s)\s*0*(\d{1,2})(?:$|[\s._\-\/\\\]\)])").unwrap()
});
static RE_RES: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)\b(2160p|4k|1080p|720p|480p)\b").unwrap());
static RE_CODEC: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)\b(x265|h\.?265|hevc|av1|x264|h\.?264|vp9)\b").unwrap());
static RE_HDR: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?i)(hdr10\+|hdr10plus|\b(?:dolby[\s._-]?vision|dovi|dv|hdr10|hdr)\b)")
        .unwrap()
});
static RE_BRACKET_GROUP: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"\[([^\[\]]{2,32})\]").unwrap());
static RE_DASH_GROUP: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"-([A-Za-zА-Яа-я0-9_]{2,24})(?:\.[a-z0-9]{2,5})?$").unwrap());
static RE_YEAR: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"(?i)[\s._\-\[\(]+(19\d{2}|20\d{2})(?:$|[\s._\-\]\)])").unwrap());

const VIDEO_EXTS: &[&str] = &[
    "mkv", "mp4", "m2ts", "ts", "avi", "webm", "mov", "m4v", "mpg", "mpeg",
];

pub fn is_video_extension(path: &str) -> bool {
    let ext = path
        .rsplit('.')
        .next()
        .unwrap_or("")
        .to_ascii_lowercase();
    VIDEO_EXTS.contains(&ext.as_str())
}

pub fn parse_media_filename(rel_path: &str, torrent_name: &str) -> ParsedMediaMeta {
    let is_video = is_video_extension(rel_path);
    let file_name = rel_path
        .rsplit(['/', '\\'])
        .next()
        .unwrap_or(rel_path);

    let mut season: Option<u32> = None;
    let mut episode: Option<u32> = None;

    if let Some(caps) = RE_SXXEXX.captures(file_name) {
        season = caps.get(1).and_then(|m| m.as_str().parse().ok());
        episode = caps.get(2).and_then(|m| m.as_str().parse().ok());
    } else if let Some(caps) = RE_NXNN.captures(file_name) {
        season = caps.get(1).and_then(|m| m.as_str().parse().ok());
        episode = caps.get(2).and_then(|m| m.as_str().parse().ok());
    } else if let Some(caps) = RE_RU_SE_EP.captures(file_name) {
        season = caps.get(1).and_then(|m| m.as_str().parse().ok());
        episode = caps.get(2).and_then(|m| m.as_str().parse().ok());
    } else if let Some(caps) = RE_RU_EP_ONLY.captures(file_name) {
        episode = caps
            .get(1)
            .or_else(|| caps.get(2))
            .and_then(|m| m.as_str().parse().ok());
    }

    if season.is_none() {
        if let Some(caps) = RE_SEASON_FOLDER
            .captures(rel_path)
            .or_else(|| RE_SEASON_FOLDER.captures(torrent_name))
        {
            season = caps.get(1).and_then(|m| m.as_str().parse().ok());
        }
    }

    let combined = format!("{torrent_name} {rel_path}");

    let resolution = RE_RES.captures(&combined).map(|c| {
        let r = c[1].to_ascii_lowercase();
        if r == "4k" {
            "2160p".to_string()
        } else {
            r
        }
    });

    let video_codec = RE_CODEC.captures(&combined).map(|c| {
        let v = c[1].to_ascii_lowercase().replace('.', "");
        match v.as_str() {
            "x265" | "h265" | "hevc" => "HEVC".to_string(),
            "x264" | "h264" => "H264".to_string(),
            "av1" => "AV1".to_string(),
            "vp9" => "VP9".to_string(),
            _ => v.to_ascii_uppercase(),
        }
    });

    let mut hdr_tags = Vec::new();
    for cap in RE_HDR.captures_iter(&combined) {
        let raw = cap[1].to_ascii_lowercase();
        let tag = if raw.contains("vision") || raw == "dovi" || raw == "dv" {
            "DV"
        } else if raw.contains('+') || raw.contains("plus") {
            "HDR10+"
        } else if raw.contains("10") {
            "HDR10"
        } else {
            "HDR"
        };
        if !hdr_tags.iter().any(|t| t == tag) {
            hdr_tags.push(tag.to_string());
        }
    }

    let release_group = RE_BRACKET_GROUP
        .captures(torrent_name)
        .or_else(|| RE_BRACKET_GROUP.captures(file_name))
        .map(|c| c[1].trim().to_string())
        .or_else(|| {
            RE_DASH_GROUP
                .captures(file_name)
                .map(|c| c[1].trim().to_string())
        });

    let display_title = clean_title(torrent_name, file_name);
    let series_key = normalize_series_key(&display_title);

    ParsedMediaMeta {
        is_video,
        series_key,
        display_title,
        season,
        episode,
        resolution,
        hdr_tags,
        video_codec,
        release_group,
    }
}

fn clean_title(torrent_name: &str, file_name: &str) -> String {
    let base = if !torrent_name.trim().is_empty() {
        torrent_name
    } else {
        file_name.rsplit_once('.').map(|(s, _)| s).unwrap_or(file_name)
    };

    let mut s = base.replace(['.', '_'], " ");
    for pat in [&*RE_SXXEXX, &*RE_NXNN, &*RE_RU_SE_EP, &*RE_SEASON_FOLDER, &*RE_RES, &*RE_YEAR] {
        if let Some(m) = pat.find(&s) {
            if m.start() >= 2 {
                s = s[..m.start()].to_string();
            }
        }
    }
    let s = RE_BRACKET_GROUP.replace_all(&s, " ");
    let cleaned = s
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .trim_matches(|c: char| !c.is_alphanumeric())
        .to_string();

    if cleaned.is_empty() {
        base.trim().to_string()
    } else {
        cleaned
    }
}

fn normalize_series_key(title: &str) -> String {
    title
        .to_lowercase()
        .chars()
        .map(|c| if c.is_alphanumeric() { c } else { ' ' })
        .collect::<String>()
        .split_whitespace()
        .collect::<Vec<_>>()
        .join("_")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_english_series_hdr() {
        let m = parse_media_filename(
            "Season 2/Severance.S02E04.2160p.DV.HDR10+.HEVC-NTb.mkv",
            "Severance.S02.2160p.WEB-DL.DV.HEVC",
        );
        assert!(m.is_video);
        assert_eq!(m.season, Some(2));
        assert_eq!(m.episode, Some(4));
        assert_eq!(m.resolution.as_deref(), Some("2160p"));
        assert_eq!(m.video_codec.as_deref(), Some("HEVC"));
        assert_eq!(m.hdr_tags, vec!["DV", "HDR10+"]);
        assert_eq!(m.display_title, "Severance");
        assert_eq!(m.series_key, "severance");
    }

    #[test]
    fn parses_russian_series_naming() {
        let m = parse_media_filename(
            "Сезон 1/Аркейн - 1 сезон 03 серия (1080p) [LostFilm].mkv",
            "Аркейн (Сезон 1) [LostFilm]",
        );
        assert!(m.is_video);
        assert_eq!(m.season, Some(1));
        assert_eq!(m.episode, Some(3));
        assert_eq!(m.resolution.as_deref(), Some("1080p"));
        assert_eq!(m.release_group.as_deref(), Some("LostFilm"));
        assert_eq!(m.series_key, "аркейн");
    }

    #[test]
    fn detects_non_video_files() {
        let m = parse_media_filename("Subs/English.srt", "Movie.2024");
        assert!(!m.is_video);
    }
}
