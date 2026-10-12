use crate::{cache, lrc, state::Track};
use anyhow::{Context, Result, bail};
use futures_util::StreamExt;
use serde::{Deserialize, Serialize};
use std::{
    path::PathBuf,
    sync::Arc,
    time::{Duration, SystemTime, UNIX_EPOCH},
};
use tokio::{sync::Mutex, time::Instant};

#[derive(Clone, Debug)]
pub enum Lyrics {
    Synced(Vec<lrc::LyricLine>),
    Plain(String),
    Instrumental,
    Missing,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Record {
    #[serde(default)]
    pub instrumental: bool,
    pub plain_lyrics: Option<String>,
    pub synced_lyrics: Option<String>,
}

impl Record {
    pub fn lyrics(&self) -> Lyrics {
        if self.instrumental {
            return Lyrics::Instrumental;
        }
        if let Some(raw) = &self.synced_lyrics {
            let lines = lrc::parse(raw);
            if !lines.is_empty() {
                return Lyrics::Synced(lines);
            }
        }
        if let Some(raw) = &self.plain_lyrics
            && !raw.trim().is_empty()
        {
            return Lyrics::Plain(raw.clone());
        }
        Lyrics::Missing
    }
}

mod lrclib;
pub mod matching;
mod netease;

/// Lyrics together with the service that supplied them.
#[derive(Clone, Debug)]
pub struct Found {
    pub lyrics: Lyrics,
    pub source: String,
}

/// Optional services the user may turn off. LRCLIB is always consulted first.
#[derive(Clone, Copy, Debug)]
pub struct Sources {
    pub netease: bool,
}

impl Default for Sources {
    fn default() -> Self {
        Self { netease: true }
    }
}

const CACHE_VERSION: u8 = 2;
const LYRICS_CACHE_BYTES: u64 = 20 * 1024 * 1024;
const ARTWORK_CACHE_BYTES: u64 = 64 * 1024 * 1024;

pub const LRCLIB: &str = "LRCLIB";
pub const NETEASE: &str = "NetEase";

#[derive(Serialize, Deserialize)]
struct Cached {
    version: u8,
    fetched: u64,
    /// Absent in version 1 records, which always came from LRCLIB.
    #[serde(default)]
    source: Option<String>,
    record: Option<Record>,
}

impl Cached {
    fn found(&self) -> Found {
        Found {
            lyrics: self
                .record
                .as_ref()
                .map(Record::lyrics)
                .unwrap_or(Lyrics::Missing),
            source: self.source.clone().unwrap_or_else(|| LRCLIB.into()),
        }
    }
}

/// Progress of one lookup across providers: the best result so far and whether any
/// service answered at all (so a total network failure can fall back to stale cache).
#[derive(Default)]
struct Search {
    best: Option<(Record, &'static str)>,
    answered: bool,
    failure: Option<anyhow::Error>,
}

impl Search {
    /// Records one provider's answer. Returns true when the search can stop: synced
    /// lyrics or a definite instrumental. Plain lyrics are kept as a fallback only.
    fn consider(&mut self, result: Result<Option<Record>>, source: &'static str) -> bool {
        match result {
            Ok(Some(record)) => {
                self.answered = true;
                let lyrics = record.lyrics();
                if matches!(lyrics, Lyrics::Synced(_) | Lyrics::Instrumental) {
                    self.best = Some((record, source));
                    return true;
                }
                if self.best.is_none() && matches!(lyrics, Lyrics::Plain(_)) {
                    self.best = Some((record, source));
                }
                false
            }
            Ok(None) => {
                self.answered = true;
                false
            }
            Err(error) => {
                tracing::debug!(%error, source, "Lyrics provider failed");
                self.failure.get_or_insert(error);
                false
            }
        }
    }
}

#[derive(Clone)]
pub struct Provider {
    client: reqwest::Client,
    next_request: Arc<Mutex<Instant>>,
    root: PathBuf,
}

pub struct Artwork {
    pub rgba: Vec<u8>,
    pub width: u32,
    pub height: u32,
}

impl Provider {
    pub fn new() -> Result<Self> {
        Ok(Self {
            client: reqwest::Client::builder()
                .user_agent(concat!(
                    "Vitrilyr/",
                    env!("CARGO_PKG_VERSION"),
                    " (+https://github.com/paulneja/vitrilyr)"
                ))
                .connect_timeout(Duration::from_secs(5))
                .timeout(Duration::from_secs(12))
                .build()?,
            next_request: Arc::new(Mutex::new(Instant::now())),
            root: cache::root(),
        })
    }

    pub async fn lyrics(&self, track: &Track, force: bool, sources: Sources) -> Result<Found> {
        if track.title.is_empty() || track.artists.is_empty() {
            return Ok(Found {
                lyrics: Lyrics::Missing,
                source: LRCLIB.into(),
            });
        }
        let path = self
            .root
            .join("lyrics")
            .join(format!("{}.json", track.key()));
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_secs();
        let cached = cache::read(&path, 2_000_000)
            .await
            .and_then(|b| serde_json::from_slice::<Cached>(&b).ok())
            .filter(|c| c.version == 1 || c.version == CACHE_VERSION);
        if !force && let Some(cached) = &cached {
            let ttl = match (&cached.record, cached.version) {
                (Some(_), _) => 30 * 86400,
                // Version 1 misses were decided by a single exact LRCLIB lookup.
                (None, 1) => 0,
                (None, _) => 6 * 3600,
            };
            if now.saturating_sub(cached.fetched) < ttl {
                return Ok(cached.found());
            }
        }
        match self.search(track, sources).await {
            Ok(best) => {
                let (record, source) = best.map_or((None, None), |(record, source)| {
                    (Some(record), Some(source.to_string()))
                });
                let entry = Cached {
                    version: CACHE_VERSION,
                    fetched: now,
                    source,
                    record,
                };
                let data = serde_json::to_vec(&entry)?;
                if let Err(error) = cache::write(&path, &data).await {
                    tracing::warn!(%error,"Lyrics cache write failed");
                }
                cache::evict_later(self.root.join("lyrics"), LYRICS_CACHE_BYTES);
                Ok(entry.found())
            }
            Err(error) => match cached.filter(|c| c.record.is_some()) {
                Some(cached) => {
                    tracing::warn!(%error,"Using stale lyrics while offline");
                    Ok(cached.found())
                }
                None => Err(error),
            },
        }
    }

    /// Tries progressively looser lookups and stops at the first synced result.
    async fn search(
        &self,
        track: &Track,
        sources: Sources,
    ) -> Result<Option<(Record, &'static str)>> {
        let mut search = Search::default();
        let artist = &track.artists[0];
        let album = (!track.album.is_empty()).then_some(track.album.as_str());
        if search.consider(
            self.lrclib_get(track, &track.title, artist, album).await,
            LRCLIB,
        ) {
            return Ok(search.best);
        }
        let title = matching::clean_title(&track.title);
        let primary = matching::primary_artist(artist);
        if (title != track.title || primary != *artist)
            && search.consider(self.lrclib_get(track, &title, &primary, None).await, LRCLIB)
        {
            return Ok(search.best);
        }
        if search.consider(self.lrclib_search(track, &title, &primary).await, LRCLIB) {
            return Ok(search.best);
        }
        if sources.netease && search.consider(self.netease(track, &title, &primary).await, NETEASE)
        {
            return Ok(search.best);
        }
        match (search.best, search.answered, search.failure) {
            (Some(best), _, _) => Ok(Some(best)),
            (None, true, _) => Ok(None),
            (None, false, Some(error)) => Err(error),
            (None, false, None) => Ok(None),
        }
    }

    pub async fn artwork(&self, uri: &str) -> Result<Option<Artwork>> {
        if uri.is_empty() {
            return Ok(None);
        }
        let url = url::Url::parse(uri)?;
        let path = self.root.join("artwork").join(cache::key(uri.as_bytes()));
        if let Some(bytes) = cache::read(&path, 10_000_000).await
            && let Ok(art) = decode(bytes).await
        {
            return Ok(Some(art));
        }
        let bytes = match url.scheme() {
            "https" | "http" => {
                bounded(
                    self.client.get(url).send().await?.error_for_status()?,
                    10_000_000,
                )
                .await?
            }
            "file" => {
                let local = url
                    .to_file_path()
                    .map_err(|_| anyhow::anyhow!("Invalid artwork file URI"))?;
                cache::read(&local, 10_000_000)
                    .await
                    .context("Artwork file unavailable or too large")?
            }
            _ => bail!("Unsupported artwork URI"),
        };
        let art = decode(bytes.clone()).await?;
        if let Err(error) = cache::write(&path, &bytes).await {
            tracing::warn!(%error,"Artwork cache write failed");
        }
        cache::evict_later(self.root.join("artwork"), ARTWORK_CACHE_BYTES);
        Ok(Some(art))
    }
}

async fn bounded(response: reqwest::Response, max: usize) -> Result<Vec<u8>> {
    if response.content_length().is_some_and(|n| n > max as u64) {
        bail!("Response too large");
    }
    let mut bytes = Vec::new();
    let mut stream = response.bytes_stream();
    while let Some(chunk) = stream.next().await {
        let chunk = chunk?;
        if bytes.len() + chunk.len() > max {
            bail!("Response too large");
        }
        bytes.extend_from_slice(&chunk);
    }
    Ok(bytes)
}

async fn decode(bytes: Vec<u8>) -> Result<Artwork> {
    tokio::task::spawn_blocking(move || {
        let mut reader =
            image::ImageReader::new(std::io::Cursor::new(bytes)).with_guessed_format()?;
        let mut limits = image::Limits::default();
        limits.max_image_width = Some(8192);
        limits.max_image_height = Some(8192);
        limits.max_alloc = Some(128 * 1024 * 1024);
        reader.limits(limits);
        let image = reader
            .decode()?
            .resize_to_fill(64, 64, image::imageops::FilterType::Triangle)
            .into_rgba8();
        Ok(Artwork {
            width: image.width(),
            height: image.height(),
            rgba: image.into_raw(),
        })
    })
    .await?
}

#[cfg(test)]
mod tests {
    use super::*;
    fn offline_provider(root: PathBuf) -> Provider {
        Provider {
            client: reqwest::Client::builder()
                .proxy(reqwest::Proxy::all("http://127.0.0.1:1").unwrap())
                .timeout(Duration::from_millis(100))
                .build()
                .unwrap(),
            next_request: Arc::new(Mutex::new(Instant::now())),
            root,
        }
    }
    fn track() -> Track {
        Track {
            title: "Test".into(),
            artists: vec!["Artist".into()],
            ..Track::default()
        }
    }
    #[tokio::test]
    async fn offline_uses_stale_success_but_not_corrupt_cache() {
        let dir = tempfile::tempdir().unwrap();
        let provider = offline_provider(dir.path().to_owned());
        let track = track();
        let path = provider
            .root
            .join("lyrics")
            .join(format!("{}.json", track.key()));
        let cached = Cached {
            version: 1,
            fetched: 0,
            source: None,
            record: Some(Record {
                synced_lyrics: Some("[00:01.00]Original test line".into()),
                ..Record::default()
            }),
        };
        cache::write(&path, &serde_json::to_vec(&cached).unwrap())
            .await
            .unwrap();
        let found = provider
            .lyrics(&track, false, Sources::default())
            .await
            .unwrap();
        assert!(matches!(found.lyrics, Lyrics::Synced(_)));
        assert_eq!(found.source, LRCLIB);
        cache::write(&path, b"corrupt JSON").await.unwrap();
        assert!(
            provider
                .lyrics(&track, false, Sources::default())
                .await
                .is_err()
        );
    }
    #[tokio::test]
    async fn negative_cache_avoids_network_and_bad_artwork_is_recoverable() {
        let dir = tempfile::tempdir().unwrap();
        let provider = offline_provider(dir.path().to_owned());
        let track = track();
        let path = provider
            .root
            .join("lyrics")
            .join(format!("{}.json", track.key()));
        let cached = Cached {
            version: 2,
            source: None,
            fetched: SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_secs(),
            record: None,
        };
        cache::write(&path, &serde_json::to_vec(&cached).unwrap())
            .await
            .unwrap();
        assert!(matches!(
            provider
                .lyrics(&track, false, Sources::default())
                .await
                .unwrap()
                .lyrics,
            Lyrics::Missing
        ));
        assert!(provider.artwork("").await.unwrap().is_none());
        assert!(decode(b"not an image".to_vec()).await.is_err());
    }
    #[test]
    fn honest_fallback_modes() {
        let plain = Record {
            synced_lyrics: Some("broken".into()),
            plain_lyrics: Some("A static verse".into()),
            ..Record::default()
        };
        assert!(matches!(plain.lyrics(), Lyrics::Plain(_)));
        assert!(matches!(Record::default().lyrics(), Lyrics::Missing));
        assert!(matches!(
            Record {
                instrumental: true,
                ..plain
            }
            .lyrics(),
            Lyrics::Instrumental
        ));
    }
    #[tokio::test]
    async fn version_one_misses_are_retried_but_hits_are_kept() {
        let dir = tempfile::tempdir().unwrap();
        let provider = offline_provider(dir.path().to_owned());
        let track = track();
        let path = provider
            .root
            .join("lyrics")
            .join(format!("{}.json", track.key()));
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_secs();
        let miss = br#"{"version":1,"fetched":0,"record":null}"#.to_vec();
        let miss = String::from_utf8(miss)
            .unwrap()
            .replace("\"fetched\":0", &format!("\"fetched\":{now}"));
        cache::write(&path, miss.as_bytes()).await.unwrap();
        // The offline provider cannot reach any service, so a retried miss fails.
        assert!(
            provider
                .lyrics(&track, false, Sources::default())
                .await
                .is_err()
        );
        let entry = Cached {
            version: CACHE_VERSION,
            fetched: now,
            source: Some(NETEASE.into()),
            record: Some(Record {
                synced_lyrics: Some("[00:01.00]Line".into()),
                ..Record::default()
            }),
        };
        cache::write(&path, &serde_json::to_vec(&entry).unwrap())
            .await
            .unwrap();
        let found = provider
            .lyrics(&track, false, Sources::default())
            .await
            .unwrap();
        assert_eq!(found.source, NETEASE);
    }
}
