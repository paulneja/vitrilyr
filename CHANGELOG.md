# Changelog

## 1.1.0

### Added

- Native macOS 26 app in `macos/`, written in SwiftUI and AppKit:
  - System Liquid Glass panel, tinted by the album.
  - Metal-drawn rim light, inner edges and a pointer caustic.
  - Artwork glow.
  - Spotify through distributed notifications and Apple Events. Lyrics still
    work if the Automation permission is declined.
  - Controls on hover, a scrubbable progress line and an expanding full-lyrics
    view where a tap on a line seeks to it.
  - Menu bar mini player.
  - Carbon global shortcuts and Start at login.
  - Option to hide the overlay from screen capture.
  - `vitrilyr://` URLs and a `vitrilyr` command.
- Shared lyric engine ported to Swift (`VitrilyrCore`) with the Rust test cases.
  Settings files import across platforms.
- macOS lyric search:
  - Kugou as a third synced source.
  - lyrics.ovh as an unsynced last resort.
  - Title and artist variants for every service.
  - A relaxed second round for remasters and single edits.
  - Network retries and automatic re-searches of missing songs.
- Battery-aware overlay. It draws nothing between lines, polls more slowly on
  battery, in Low Power Mode or when hot, and keeps the glow still by default.
## 1.0.0

### Changed

- Liquid Glass is now clear glass: an almost untinted panel, specular key and
  back light on the rim, double inner edge and a feathered shadow behind lyrics.
- The optional compositor shader refracts only at a squircle bevel, with Fresnel
  reflections and dispersion, and keeps the centre sharp and unblurred.
- Removed the experimental Compose Desktop renderer and its Java dependency.

### Added

- Lyric lookups fall back to cleaned titles, a scored LRCLIB search and NetEase
  Cloud Music; the source is shown next to synced lyrics.
- Preference to turn off NetEase lookups.
- `vitrilyr lyrics` opens the full lyrics view.
- Total cache limits: 20 MB of lyrics and 64 MB of artwork, oldest first.

### Fixed

- Repeated "Spotify not running" events no longer redraw the idle screen.
- Cached misses from the single exact LRCLIB lookup are retried with the new chain.

## 0.1.0

### Fixed

- Flush pending preference writes on Quit, SIGINT and SIGTERM.
- Export live preferences before the disk-write debounce completes.
- Save clamped coordinates instead of the original out-of-bounds request.
- Refresh open settings after external changes and keep the selected tab.
- Preserve song and artist tooltips when changing the interface language.
- Match compositor corners, blur and reflections to the selected style.
- Keep neighboring lyrics readable in High Contrast.
- Remove a duplicate X11 window-state request.
- Avoid querying Wayland layer-shell APIs on X11 displays.
- Use English defaults for remaining Spotify and lyric-provider errors.
- Enforce read limits while reading cache and startup configuration files.

### Added

- Vitrilyr name, with migration from existing LyricGlass preferences.
- One-command builds and a private Linux ELF release workflow.
- Ubuntu 24.04 release baseline with layer-shell included in the executable.
- Restore access action and `vitrilyr recover` command.
- Native regression coverage for immediate export, graceful exit, recovery,
  bounded configuration loading and language changes within settings.
