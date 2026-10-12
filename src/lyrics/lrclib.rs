//! LRCLIB: exact signature lookups first, then a scored full-text search.

use super::{Provider, Record, bounded, matching};
use crate::state::Track;
use anyhow::{Result, bail};
use serde::Deserialize;
use std::time::Duration;
use tokio::time::Instant;

/// One `/api/search` result: a lyric record plus the metadata used to score it.
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Hit {
    #[serde(flatten)]
    record: Record,
    #[serde(default)]
    track_name: String,
    #[serde(default)]
    artist_name: String,
    duration: Option<f64>,
}

impl Provider {
    /// Sends one LRCLIB request with the shared courtesy gap and 429 back-off.
    /// Returns `None` for 404.
    async fn lrclib(&self, endpoint: &str, query: &[(&str, String)]) -> Result<Option<Vec<u8>>> {
        let mut next = self.next_request.lock().await;
        if *next > Instant::now() + Duration::from_secs(12) {
            bail!("LRCLIB is limiting requests. Try again later.");
        }
        tokio::time::sleep_until(*next).await;
        *next = Instant::now() + Duration::from_millis(350);
        let response = self
            .client
            .get(format!("https://lrclib.net/api/{endpoint}"))
            .query(query)
            .send()
            .await?;
        *next = Instant::now() + Duration::from_millis(350);
        if response.status() == reqwest::StatusCode::TOO_MANY_REQUESTS {
            let seconds = response
                .headers()
                .get("retry-after")
                .and_then(|h| h.to_str().ok())
                .and_then(|s| s.parse::<u64>().ok())
                .unwrap_or(60)
                .min(86400);
            *next = Instant::now() + Duration::from_secs(seconds);
            bail!("LRCLIB: wait {seconds} seconds before retrying");
        }
        if response.status() == reqwest::StatusCode::NOT_FOUND {
            return Ok(None);
        }
        Ok(Some(
            bounded(response.error_for_status()?, 2_000_000).await?,
        ))
    }

    pub(super) async fn lrclib_get(
        &self,
        track: &Track,
        title: &str,
        artist: &str,
        album: Option<&str>,
    ) -> Result<Option<Record>> {
        let mut query = vec![("track_name", title.into()), ("artist_name", artist.into())];
        if let Some(album) = album {
            query.push(("album_name", album.into()));
        }
        if track.length_us > 0 {
            query.push(("duration", track.duration().as_secs_f64().to_string()));
        }
        match self.lrclib("get", &query).await? {
            Some(bytes) => Ok(Some(serde_json::from_slice(&bytes)?)),
            None => Ok(None),
        }
    }

    pub(super) async fn lrclib_search(
        &self,
        track: &Track,
        title: &str,
        artist: &str,
    ) -> Result<Option<Record>> {
        let query = [("track_name", title.into()), ("artist_name", artist.into())];
        let Some(bytes) = self.lrclib("search", &query).await? else {
            return Ok(None);
        };
        Ok(best(track, serde_json::from_slice(&bytes)?))
    }
}

/// The best-scoring hit, preferring synced lyrics when two hits score alike.
fn best(track: &Track, hits: Vec<Hit>) -> Option<Record> {
    hits.into_iter()
        .filter_map(|hit| {
            let score = matching::score(track, &hit.track_name, &hit.artist_name, hit.duration)?;
            let synced = hit
                .record
                .synced_lyrics
                .as_deref()
                .is_some_and(|text| !text.trim().is_empty());
            Some((score + if synced { 0.05 } else { 0.0 }, hit.record))
        })
        .max_by(|a, b| a.0.total_cmp(&b.0))
        .map(|(_, record)| record)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn search_picks_matching_synced_hit() {
        let track = Track {
            title: "Bohemian Rhapsody - Remastered 2011".into(),
            artists: vec!["Queen".into()],
            length_us: 355_000_000,
            ..Track::default()
        };
        let hits: Vec<Hit> = serde_json::from_str(
            r#"[
            {"trackName":"Bohemian Rhapsody (Live)","artistName":"Queen","duration":317,
             "instrumental":false,"plainLyrics":"live","syncedLyrics":"[00:01.00]live"},
            {"trackName":"Bohemian Rhapsody","artistName":"Queen","duration":354,
             "instrumental":false,"plainLyrics":"plain only","syncedLyrics":null},
            {"trackName":"Bohemian rhapsody","artistName":"Queen","duration":355,
             "instrumental":false,"plainLyrics":"studio","syncedLyrics":"[00:01.00]studio"},
            {"trackName":"NOKIA","artistName":"Drake","duration":355,
             "instrumental":false,"plainLyrics":"x","syncedLyrics":"[00:01.00]x"}
        ]"#,
        )
        .unwrap();
        let record = best(&track, hits).unwrap();
        assert_eq!(record.synced_lyrics.as_deref(), Some("[00:01.00]studio"));
        assert!(best(&track, Vec::new()).is_none());
    }
}
