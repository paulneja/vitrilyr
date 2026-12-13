# Vitrilyr for macOS

A native SwiftUI and AppKit version of Vitrilyr for **macOS 26 Tahoe**. It uses the
system's Liquid Glass, renders a GPU light field with Metal, and talks to the
Spotify desktop app directly. It has no browser runtime and needs no Spotify
account tokens.

It shares the lyric engine with the Linux app, extended with more services and
search variants: LRCLIB first, then NetEase and Kugou, with the same title
clean-up, candidate scoring, cache rules and translations. A settings file
exported on either platform imports on the other.

## What macOS adds

- **System Liquid Glass.** The overlay is an `NSGlassEffectView`, so the window
  server refracts whatever is behind it on every desktop. No compositor patch is
  needed. Liquid Glass uses clear glass, Frosted uses regular glass, and Dark and
  Light are tinted glass. High Contrast and Minimal stay solid or bare, and
  Reduce Transparency is respected.
- **GPU glass light and artwork glow.** A Metal shader, compiled at runtime,
  draws the glass's own light:
  - a bevel with a key light and a back light along the rim;
  - a double inner edge and a top sheen;
  - a caustic that follows the pointer.

  Behind it lies a light field in the album's colours. It holds still by
  default; with **Animated glow** on it flows at 30 fps, only while music plays,
  the overlay is visible and the Mac is plugged in.
- **Line-exact, low-energy sync.** The app sets one timer for the moment the next
  lyric line begins, so it does not redraw every frame. Spotify is checked for
  seeks every 0.5 s while playing (1.5 s on battery), every 6 s while paused,
  and never while it is closed.
- **Works without permissions.** Track changes and play/pause arrive instantly
  through Spotify's distributed notification. The exact position, artwork and
  controls use Apple Events, which macOS asks you to allow once. If you decline,
  lyrics keep following the notification clock and artwork comes from Spotify's
  public oEmbed endpoint.
- **More places to look.**
  - LRCLIB comes first, then NetEase, then Kugou: a large catalogue of synced
    lyrics with many Spanish and English songs missing elsewhere.
  - Each service is asked with several variants: the cleaned title, the bare
    title before any " - " or bracket, every credited artist, and an
    accent-free form.
  - If nothing is within 4 s of the track's length, a second round accepts up to
    20 s, but only for a near-identical title and artist that names no other
    take (live, remix, acoustic…). Remasters and single edits are found this
    way, and a different recording never is.
  - lyrics.ovh supplies unsynced lyrics as a last resort.
  - Transient network failures are retried three times. A song still missing
    is looked up again 20 s and 90 s into playback.
  - A miss is asked again as soon as a service that was not asked is turned on.
  - Every extra service can be turned off in Settings.
- **Light on battery.** The overlay draws nothing between lyric lines.
  - The progress line updates once a second without animation.
  - The artwork glow holds still unless **Animated glow** is on, and then only
    while plugged in.
  - Spotify's position is read with a raw Apple Event, without the AppleScript
    interpreter.
  - On battery, in Low Power Mode or when the Mac runs hot, polling slows down
    further.
- **Controls on hover**, like Picture in Picture. The progress line grows into a
  scrubber, and **Full lyrics** expands the same glass panel into a scrollable
  view: tap a line to jump there.
- **Menu bar mini player** with artwork, the current line, transport, volume and
  quick toggles: overlay, full lyrics, click-through and lock.
- **Native settings** with a sidebar and grouped forms, applied live.
- **macOS integration:**
  - global shortcuts without Accessibility permission (Carbon hot keys);
  - Start at login (`SMAppService`);
  - every Space and above full-screen apps;
  - hide from screenshots and screen sharing where macOS honours it;
  - an artwork-derived accent colour;
  - the system language, appearance and VoiceOver;
  - `vitrilyr://` URLs for Terminal, Shortcuts and launchers.

## Install

Requires macOS 26 and Xcode 26 or the Command Line Tools with Swift 6.2 or later.

```sh
macos/scripts/install.sh            # ~/Applications, plus ~/.local/bin/vitrilyr
macos/scripts/install.sh --system   # /Applications
```

The first time Vitrilyr reads Spotify, macOS asks whether it may control
Spotify. Allow it for the exact position, artwork and controls. You can change
this later in **System Settings › Privacy & Security › Automation**. Ad-hoc builds
are signed again on every build, so macOS may ask again after an update.

To build without installing:

```sh
macos/scripts/build-app.sh          # dist/Vitrilyr.app
macos/scripts/build-app.sh --zip    # plus dist/Vitrilyr-<version>-macos.zip
SIGN_IDENTITY="Developer ID Application: …" macos/scripts/build-app.sh --zip
```

## Everyday controls

| Default key | Action |
| --- | --- |
| ⌥⌘L | Show / hide |
| ⌥⌘K | Full lyrics |
| ⌥⌘, | Settings |
| ⌥⌘G | Click-through game mode |
| ⌥⌘P | Play / pause |
| ⌥⌘← / ⌥⌘→ | Previous / next track |

Change them in **Settings › Shortcuts**. Click a shortcut and press the new keys.
Delete clears it and Escape cancels. A shortcut taken by another app is
reported.

Drag the overlay anywhere to place it freely. Otherwise it sits centred below the
menu bar, or above the Dock with **Bottom**. Opening the app again while it runs
opens Settings, which is the way back in when the overlay and the menu bar icon
are both hidden.

```sh
vitrilyr toggle
vitrilyr settings
vitrilyr lyrics
vitrilyr layout square        # normal | line | square
vitrilyr style frosted        # glass | frosted | dark | light | contrast | minimal
vitrilyr position 120 180
vitrilyr recover              # visible, clickable, unlocked; appearance kept
open -g "vitrilyr://play-pause"
```

## Files

| What | Where |
| --- | --- |
| Settings | `~/Library/Application Support/Vitrilyr/config.json` |
| Lyrics and artwork cache | `~/Library/Caches/Vitrilyr` (20 MB lyrics, 64 MB artwork) |

## Development

```sh
cd macos
scripts/test.sh                     # Swift Testing suite for VitrilyrCore
swift run Vitrilyr --demo           # preview song, no Spotify needed
swift run Vitrilyr --demo --render /tmp/shots   # PNGs of each layout and Settings
```

`Sources/VitrilyrCore` is Foundation-only: LRC parsing, providers, matching,
cache, settings and translations. It is tested against the same cases as the
Rust crate. `Sources/Vitrilyr` is the app:

| File | Role |
| --- | --- |
| `Spotify.swift` | Spotify bridge |
| `AppModel.swift` | Observable state and the lyric clock |
| `OverlayPanel.swift` | Glass panel |
| `OverlayView.swift`, `LyricsView.swift` | SwiftUI layouts |
| `AmbientView.swift` | Metal glass light and artwork glow |
| `PowerMonitor.swift` | Battery, Low Power Mode and heat |
| `Hotkeys.swift` | Global shortcuts |
| `SettingsView.swift`, `MenuBarView.swift` | Settings and menu bar player |

Rendered PNGs do not include the system glass or the Metal glow, because the
window server composites both.
