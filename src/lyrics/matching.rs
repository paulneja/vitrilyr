//! Title clean-up and candidate scoring shared by the lyric providers.

use crate::state::Track;

/// Words that mark a bracketed or dashed suffix as release metadata rather than part
/// of the song name, e.g. "Song (feat. X)" or "Song - 2011 Remaster".
const DECORATIONS: &[&str] = &[
    "feat",
    "ft",
    "featuring",
    "with",
    "remaster",
    "remastered",
    "live",
    "vivo",
    "version",
    "edit",
    "mono",
    "stereo",
    "deluxe",
    "explicit",
    "clean",
    "bonus",
    "anniversary",
    "single",
    "radio",
    "demo",
    "acoustic",
    "from",
    "soundtrack",
    "mix",
    "remix",
];

fn decorative(segment: &str) -> bool {
    fold(segment)
        .split(' ')
        .any(|word| DECORATIONS.contains(&word))
}

/// Removes release decorations from a title while keeping the song name itself.
pub fn clean_title(title: &str) -> String {
    let mut out = String::new();
    let mut rest = title;
    while let Some(start) = rest.find(['(', '[']) {
        let close = if rest[start..].starts_with('(') {
            ')'
        } else {
            ']'
        };
        let Some(length) = rest[start..].find(close) else {
            break;
        };
        let inner = &rest[start + 1..start + length];
        out.push_str(&rest[..start]);
        if !decorative(inner) {
            out.push_str(&rest[start..=start + length]);
        }
        rest = &rest[start + length + 1..];
    }
    out.push_str(rest);
    if let Some((head, tail)) = out.rsplit_once(" - ")
        && decorative(tail)
        && !head.trim().is_empty()
    {
        out = head.into();
    }
    let lower = out.to_lowercase();
    if let Some(index) = [" feat. ", " ft. ", " featuring "]
        .iter()
        .filter_map(|marker| lower.find(marker))
        .min()
    {
        out.truncate(index);
    }
    out.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// The first credited artist: "A, B & C feat. D" becomes "A".
pub fn primary_artist(artist: &str) -> String {
    let lower = artist.to_lowercase();
    let end = [",", " & ", " x ", " feat", " ft.", " and ", ";"]
        .iter()
        .filter_map(|separator| lower.find(separator))
        .filter(|&index| index > 0)
        .min()
        .unwrap_or(artist.len());
    artist[..end].trim().into()
}

fn fold_char(c: char) -> char {
    match c {
        'á' | 'à' | 'â' | 'ä' | 'ã' | 'å' | 'ā' => 'a',
        'é' | 'è' | 'ê' | 'ë' | 'ē' | 'ę' => 'e',
        'í' | 'ì' | 'î' | 'ï' | 'ī' => 'i',
        'ó' | 'ò' | 'ô' | 'ö' | 'õ' | 'ø' | 'ō' => 'o',
        'ú' | 'ù' | 'û' | 'ü' | 'ū' => 'u',
        'ñ' | 'ń' => 'n',
        'ç' | 'ć' | 'č' => 'c',
        'ý' | 'ÿ' => 'y',
        'š' | 'ś' => 's',
        'ž' | 'ź' | 'ż' => 'z',
        'ł' => 'l',
        '’' | '‘' | '`' => '\'',
        other => other,
    }
}

/// Lowercase, accent-free, punctuation-free form used only for comparisons.
pub fn fold(value: &str) -> String {
    let folded: String = value
        .to_lowercase()
        .chars()
        .map(fold_char)
        .map(|c| if c.is_alphanumeric() { c } else { ' ' })
        .collect();
    folded.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Jaro-Winkler similarity in 0..=1.
pub fn similarity(a: &str, b: &str) -> f64 {
    let a: Vec<char> = a.chars().collect();
    let b: Vec<char> = b.chars().collect();
    if a.is_empty() && b.is_empty() {
        return 1.0;
    }
    if a.is_empty() || b.is_empty() {
        return 0.0;
    }
    let window = (a.len().max(b.len()) / 2).saturating_sub(1);
    let mut a_matched = vec![false; a.len()];
    let mut b_matched = vec![false; b.len()];
    let mut matches = 0.0;
    for (i, &ca) in a.iter().enumerate() {
        let start = i.saturating_sub(window);
        let end = (i + window + 1).min(b.len());
        for j in start..end {
            if !b_matched[j] && b[j] == ca {
                a_matched[i] = true;
                b_matched[j] = true;
                matches += 1.0;
                break;
            }
        }
    }
    if matches == 0.0 {
        return 0.0;
    }
    let a_order = a
        .iter()
        .zip(&a_matched)
        .filter(|(_, m)| **m)
        .map(|(c, _)| c);
    let b_order = b
        .iter()
        .zip(&b_matched)
        .filter(|(_, m)| **m)
        .map(|(c, _)| c);
    let transpositions = a_order.zip(b_order).filter(|(x, y)| x != y).count() as f64 / 2.0;
    let jaro = (matches / a.len() as f64
        + matches / b.len() as f64
        + (matches - transpositions) / matches)
        / 3.0;
    let prefix = a.iter().zip(&b).take(4).take_while(|(x, y)| x == y).count() as f64;
    jaro + prefix * 0.1 * (1.0 - jaro)
}

fn title_similarity(wanted: &str, found: &str) -> f64 {
    similarity(&fold(wanted), &fold(found)).max(similarity(
        &fold(&clean_title(wanted)),
        &fold(&clean_title(found)),
    ))
}

fn artist_similarity(wanted: &[String], found: &str) -> f64 {
    let found = fold(found);
    wanted
        .iter()
        .map(|artist| {
            let artist = fold(artist);
            if !artist.is_empty() && found.contains(&artist) {
                1.0
            } else {
                similarity(&artist, &found).max(similarity(&fold(&primary_artist(&artist)), &found))
            }
        })
        .fold(0.0, f64::max)
}

/// How well a provider's candidate matches the playing track, or `None` when it is
/// a different song: wrong title, wrong artist, or a duration more than 4 s away.
pub fn score(track: &Track, title: &str, artist: &str, seconds: Option<f64>) -> Option<f64> {
    let wanted = track.duration().as_secs_f64();
    let delta = match seconds {
        Some(found) if track.length_us > 0 && found > 0.0 => {
            let delta = (found - wanted).abs();
            if delta > 4.0 {
                return None;
            }
            Some(delta)
        }
        _ => None,
    };
    let title = title_similarity(&track.title, title);
    let artist = artist_similarity(&track.artists, artist);
    if title < 0.86 || artist < 0.75 {
        return None;
    }
    let timing = delta.map_or(0.05, |delta| 0.1 * (1.0 - delta / 4.0));
    Some(title * 0.6 + artist * 0.3 + timing)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn track(title: &str, artists: &[&str], seconds: u64) -> Track {
        Track {
            title: title.into(),
            artists: artists.iter().map(|a| (*a).into()).collect(),
            length_us: seconds * 1_000_000,
            ..Track::default()
        }
    }

    #[test]
    fn clean_title_removes_release_decorations_only() {
        for (raw, clean) in [
            ("Here Comes the Sun - Remastered 2009", "Here Comes the Sun"),
            ("Hey Jude - 2015 Remaster", "Hey Jude"),
            ("Despacito (feat. Daddy Yankee)", "Despacito"),
            ("Despacito - Remix", "Despacito"),
            ("Song [Live]", "Song"),
            ("Bad Guy (with Justin Bieber)", "Bad Guy"),
            ("Titi Me Preguntó - En Vivo", "Titi Me Preguntó"),
            ("Song feat. Somebody", "Song"),
            ("(Don't Fear) The Reaper", "(Don't Fear) The Reaper"),
            ("Hold On - Single Version", "Hold On"),
            ("Mr. Brightside", "Mr. Brightside"),
            ("Stayin' Alive", "Stayin' Alive"),
            ("Song (Alive)", "Song (Alive)"),
            ("Part 1 - Intro", "Part 1 - Intro"),
        ] {
            assert_eq!(clean_title(raw), clean, "{raw}");
        }
    }

    #[test]
    fn primary_artist_keeps_the_first_credit() {
        assert_eq!(primary_artist("Bad Bunny, Jhay Cortez"), "Bad Bunny");
        assert_eq!(primary_artist("Simon & Garfunkel"), "Simon");
        assert_eq!(primary_artist("AC/DC"), "AC/DC");
        assert_eq!(primary_artist("Queen"), "Queen");
    }

    #[test]
    fn fold_ignores_case_accents_and_punctuation() {
        assert_eq!(fold("Tití Me Preguntó!"), "titi me pregunto");
        assert_eq!(fold("Don’t  Stop"), "don t stop");
        assert_eq!(fold("夜に駆ける"), "夜に駆ける");
    }

    #[test]
    fn similarity_is_bounded_and_ordered() {
        assert_eq!(similarity("queen", "queen"), 1.0);
        assert_eq!(similarity("", "abc"), 0.0);
        assert!(similarity("martha", "marhta") > 0.95);
        assert!(
            similarity("bohemian rhapsody", "bohemian rapsody")
                > similarity("bohemian rhapsody", "radio gaga")
        );
    }

    #[test]
    fn score_accepts_variants_and_rejects_other_songs() {
        let wanted = track("Bohemian Rhapsody - Remastered 2011", &["Queen"], 355);
        assert!(score(&wanted, "Bohemian Rhapsody", "Queen", Some(354.0)).is_some());
        assert!(score(&wanted, "Bohemian rhapsody", "Queen", None).is_some());
        assert!(score(&wanted, "Bohemian Rhapsody", "Queen", Some(317.0)).is_none());
        assert!(score(&wanted, "NOKIA", "Drake", Some(355.0)).is_none());
        assert!(
            score(
                &wanted,
                "Bohemian Rhapsody",
                "Panic! at the Disco",
                Some(355.0)
            )
            .is_none()
        );
        let collaboration = track("Dákiti", &["Bad Bunny", "Jhay Cortez"], 205);
        assert!(
            score(
                &collaboration,
                "DAKITI",
                "Bad Bunny & Jhay Cortez",
                Some(205.0)
            )
            .is_some()
        );
        let exact = score(&wanted, "Bohemian Rhapsody", "Queen", Some(355.0)).unwrap();
        let near = score(&wanted, "Bohemian Rhapsody", "Queen", Some(358.0)).unwrap();
        assert!(exact > near);
    }
}
