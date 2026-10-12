//! NetEase Cloud Music: a large catalogue of line-synced lyrics, queried through its
//! public web endpoints without an account.

use super::{Provider, Record, bounded, lrc, matching};
use crate::state::Track;
use anyhow::Result;
use serde::Deserialize;

#[derive(Deserialize)]
struct SearchResponse {
    result: Option<SearchResult>,
}

#[derive(Deserialize)]
struct SearchResult {
    #[serde(default)]
    songs: Vec<Song>,
}

#[derive(Deserialize)]
struct Song {
    id: u64,
    #[serde(default)]
    name: String,
    #[serde(default)]
    ar: Vec<Named>,
    /// Duration in milliseconds.
    #[serde(default)]
    dt: u64,
}

#[derive(Deserialize)]
struct Named {
    #[serde(default)]
    name: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct LyricResponse {
    lrc: Option<Lrc>,
    #[serde(default)]
    pure_music: bool,
}

#[derive(Deserialize)]
struct Lrc {
    #[serde(default)]
    lyric: String,
}

/// Credit labels NetEase prepends as timed lines ("作词 : Name").
const CREDITS: &[&str] = &[
    "作词",
    "作曲",
    "编曲",
    "制作人",
    "监制",
    "混音",
    "母带",
    "录音",
    "和声",
    "吉他",
    "贝斯",
    "鼓",
    "弦乐",
    "出品",
    "发行",
    "制作",
    "词",
    "曲",
    "op",
    "sp",
    "lyrics",
    "lyricist",
    "composer",
    "composed by",
    "written by",
    "arranger",
    "arranged by",
    "producer",
    "produced by",
    "mixing",
    "mastering",
];

fn credit(text: &str) -> bool {
    let Some((label, value)) = text.split_once([':', '：']) else {
        return false;
    };
    let label = label.trim().to_lowercase();
    !value.trim().is_empty() && CREDITS.contains(&label.as_str())
}

/// Removes credit lines while keeping every lyric line and its timestamps.
fn strip_credits(source: &str) -> String {
    source
        .lines()
        .filter(|line| {
            let mut text = line.trim();
            while let Some(rest) = text.strip_prefix('[') {
                text = rest.split_once(']').map_or("", |(_, tail)| tail);
            }
            !credit(text.trim())
        })
        .collect::<Vec<_>>()
        .join("\n")
}

fn record(response: LyricResponse) -> Option<Record> {
    if response.pure_music {
        return Some(Record {
            instrumental: true,
            ..Record::default()
        });
    }
    let text = strip_credits(&response.lrc?.lyric);
    if !lrc::parse(&text).is_empty() {
        return Some(Record {
            synced_lyrics: Some(text),
            ..Record::default()
        });
    }
    (!text.trim().is_empty()).then(|| Record {
        plain_lyrics: Some(text),
        ..Record::default()
    })
}

impl Provider {
    async fn netease_json<T: for<'de> Deserialize<'de>>(
        &self,
        path: &str,
        query: &[(&str, String)],
    ) -> Result<T> {
        let response = self
            .client
            .get(format!("https://music.163.com/api/{path}"))
            .header(reqwest::header::REFERER, "https://music.163.com/")
            .query(query)
            .send()
            .await?
            .error_for_status()?;
        Ok(serde_json::from_slice(
            &bounded(response, 2_000_000).await?,
        )?)
    }

    pub(super) async fn netease(
        &self,
        track: &Track,
        title: &str,
        artist: &str,
    ) -> Result<Option<Record>> {
        let search: SearchResponse = self
            .netease_json(
                "cloudsearch/pc",
                &[
                    ("s", format!("{title} {artist}")),
                    ("type", "1".into()),
                    ("limit", "10".into()),
                ],
            )
            .await?;
        let Some(id) = best(track, search.result.map(|r| r.songs).unwrap_or_default()) else {
            return Ok(None);
        };
        let lyric: LyricResponse = self
            .netease_json("song/lyric", &[("id", id.to_string()), ("lv", "1".into())])
            .await?;
        Ok(record(lyric))
    }
}

fn best(track: &Track, songs: Vec<Song>) -> Option<u64> {
    songs
        .into_iter()
        .filter_map(|song| {
            let artists = song
                .ar
                .iter()
                .map(|a| a.name.as_str())
                .collect::<Vec<_>>()
                .join(", ");
            let seconds = (song.dt > 0).then(|| song.dt as f64 / 1000.0);
            Some((
                matching::score(track, &song.name, &artists, seconds)?,
                song.id,
            ))
        })
        .max_by(|a, b| a.0.total_cmp(&b.0))
        .map(|(_, id)| id)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::lyrics::Lyrics;

    #[test]
    fn search_respects_title_artist_and_duration() {
        let track = Track {
            title: "Bohemian Rhapsody".into(),
            artists: vec!["Queen".into()],
            length_us: 355_000_000,
            ..Track::default()
        };
        let search: SearchResponse = serde_json::from_str(
            r#"{"result":{"songs":[
                {"id":1,"name":"Bohemian Rhapsody (Live)","ar":[{"name":"Queen"}],"dt":317962},
                {"id":2,"name":"Bohemian Rhapsody","ar":[{"name":"Queen"}],"dt":355195},
                {"id":3,"name":"Bohemian Rhapsody","ar":[{"name":"Cover Band"}],"dt":355000}
            ]},"code":200}"#,
        )
        .unwrap();
        assert_eq!(best(&track, search.result.unwrap().songs), Some(2));
        let empty: SearchResponse = serde_json::from_str(r#"{"code":400}"#).unwrap();
        assert!(empty.result.is_none());
    }

    #[test]
    fn lyrics_drop_credits_and_keep_timing() {
        let response: LyricResponse = serde_json::from_str(
            r#"{"lrc":{"lyric":"[00:00.000] 作词 : Freddie Mercury\n[00:00.025] 作曲 : Freddie Mercury\n[00:00.100]\n[00:00.136]Is this the real life\n[00:03.872]Is this just fantasy\n[00:07.438]Caught in a landslide: no escape"},"code":200}"#,
        )
        .unwrap();
        let lyrics = record(response).unwrap().lyrics();
        let Lyrics::Synced(lines) = lyrics else {
            panic!("expected synced lyrics");
        };
        let text: Vec<_> = lines.iter().map(|l| l.text.as_str()).collect();
        assert_eq!(
            text,
            [
                "",
                "Is this the real life",
                "Is this just fantasy",
                "Caught in a landslide: no escape"
            ]
        );
        let instrumental: LyricResponse = serde_json::from_str(
            r#"{"pureMusic":true,"lrc":{"lyric":"[00:00.00]纯音乐，请欣赏"}}"#,
        )
        .unwrap();
        assert!(matches!(
            record(instrumental).unwrap().lyrics(),
            Lyrics::Instrumental
        ));
        let none: LyricResponse = serde_json::from_str(r#"{"nolyric":true,"code":200}"#).unwrap();
        assert!(record(none).is_none());
    }

    /// Live check against NetEase; run with `cargo test -- --ignored live_netease`.
    #[tokio::test]
    #[ignore = "needs network access to music.163.com"]
    async fn live_netease_lookup() {
        let provider = Provider::new().unwrap();
        let track = Track {
            title: "Bohemian Rhapsody - Remastered 2011".into(),
            artists: vec!["Queen".into()],
            length_us: 355_000_000,
            ..Track::default()
        };
        let title = matching::clean_title(&track.title);
        let record = provider
            .netease(&track, &title, "Queen")
            .await
            .unwrap()
            .expect("NetEase should find this track");
        assert!(matches!(record.lyrics(), Lyrics::Synced(_)));
        assert!(!record.synced_lyrics.unwrap().contains("作词"));
    }
}
