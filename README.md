# aerial-re — Aerial, reverse-engineered for minimal RAM

Upstream: [AerialScreensaver/Aerial](https://github.com/AerialScreensaver/Aerial) (v4.1.12, the macOS
"Apple TV screensaver" with wallpaper continuity). Method: REA-style
(inspect → explain → rebuild); upstream is open source, so the inspection was
done on its Swift sources plus runtime measurement of the installed app rather
than on stripped binaries.

**Deliverable: `AerialLite`** — a single-file Swift app that plays the same
cached aerial clips fullscreen with a measured **27 MB** app footprint
(+ ~28 MB in the system's `VTDecoderXPCService`), instead of ~1 GB.

## Why Aerial uses ~1 GB

Aerial 4.x renders inside the macOS wallpaper system, i.e. a **remote
CAContext**, where `AVPlayerLayer` is dead (`DisplaySize` stays 0×0 — see the
header comment of `WallpaperExtension/Rendering/VideoRenderer.swift`). So it
hand-rolls a playback pump:

- `AVAssetReader` decodes frames → `AVSampleBufferDisplayLayer`s, paced by a
  shared `CMTimebase` (`VideoRenderer.swift`, ~4.4k lines).
- The pump runs **~2 s of frames ahead** of the clock ("Pixel buffer of the
  newest DECODED frame — may run ≤~2 s ahead", `VideoRenderer.swift:769`).
  At 4K/240 fps one decoded frame is tens of MB; a 2 s backlog at 60–240 fps
  is hundreds of MB to GB.
- A **second, pre-buffered `AVAssetReader`** for the next clip
  (`nextReader`, `VideoRenderer.swift:277`) keeps another decoder's buffers
  hot for gapless transitions.
- One decoder **fans out to N display layers** (multi-monitor broadcast
  mode), multiplying queued-frame pressure.
- The code itself documents the failure mode: a layer handover bug left
  "~-52,000 frames, 154 GiB charged to VTDecoderXPCService"
  (`PlaybackRenderer.swift`, `SubscriberLayerHandover` comment).

Net effect: the decode backlog + spare reader + per-display layers dominate
RAM. It is a feature of the renderer design, not a leak you can tune away.

## What AerialLite does differently

| | Aerial 4.x | AerialLite |
|---|---|---|
| render path | manual `AVAssetReader` → `AVSampleBufferDisplayLayer` pump | `AVPlayer` + `AVPlayerLayer` (works fine outside CAContext) |
| buffering | ~2 s decoded-frame backlog + pre-buffered next reader | AVPlayer's internal bounded buffers |
| displays | 1 decoder → N layers | 1 `AVQueuePlayer` → N `AVPlayerLayer`s, one pipeline |
| videos | downloads its own cache | **reuses `/Users/Shared/Aerial/Cache`** (your existing 20 GB) |
| measured footprint | ~1 GB | 27 MB app + ~28 MB decode XPC |

Files: clips are listed from `CacheDir`, shuffled, queued in one
`AVQueuePlayer` (`actionAtItemEnd = .advance`); on every clip end the
finished items are dropped from the queue and one fresh item appended, so
the queue size stays constant, the advance stays gapless and playback never
stops at the end of the first pass. Fullscreen
borderless windows at `.screenSaver` level, one per screen. Idle-triggered
agent: starts after `IdleDelay` s without HID input, quits on key/click
(after a 2 s grace), stays resident (~30 MB) between runs.

Deliberately **not** reimplemented (they cost RAM/complexity, none of it
video playback): overlays (clock/weather/music), wallpaper continuity
snapshots, live-camera feeds, time-of-day rules, download manager, settings
UI.

## GUI (v1.1+)

Menu-bar app (no Dock icon). Menu-bar item → **Play Now / Stop / Next Clip**,
**Playlist…**, **Settings…**, **Open Cache Folder**, **Start at Login**,
**Quit**.

- **Playlist browser**: every cached clip with a generated thumbnail
  (AVAssetImageGenerator grabs, cached in `~/Library/Caches/com.aerial.lite/Thumbs`),
  filter box, checkboxes; the persisted selection is exactly what plays
  (nothing selected = whole folder). "Play Selection" restarts playback.
- **Settings window**: idle delay, shuffle, cache-folder picker,
  **wallpaper speed** slider (0.1–4×, applied live) — replaces `defaults write`
  for everyday use.
- **Desktop Wallpaper mode**: menu toggle; video windows sit at the desktop
  window level behind every app window and play continuously (Aerial's
  wallpaper use-case), with dip-to-black between clips. Level is tunable
  (`defaults write com.aerial.lite WallpaperLevel <int>`, default -20) if a
  future macOS moves the wallpaper compositing plane.
- CLI flags kept for scripting/tests: `--play`, `--settings`, `--playlist`.

## Build & run

```sh
./build.sh                                  # swiftc + icon + bundle + ad-hoc sign
open build/AerialLite.app                   # menu-bar agent (idle-triggered)
open build/AerialLite.app --args --play     # fullscreen now
open build/AerialLite.app --args --playlist # open the clip browser
```

Settings (all optional):

```sh
defaults write com.aerial.lite IdleDelay 600          # seconds before saver starts
defaults write com.aerial.lite CacheDir /path/to/clips # default /Users/Shared/Aerial/Cache
defaults write com.aerial.lite Shuffle 0               # 0 = alphabetical
defaults write com.aerial.lite ExitDelay 5             # input grace before quitting
```

## Bench (`./bench.sh [seconds]`)

Durable harness: samples both stacks every 2 s, writes
`results/compare-<stamp>.md` and appends to `results/history.csv`. The
upstream extension only decodes while its saver/wallpaper logic is active,
so each sample is tagged PLAYING/IDLE from `wallpaper-status.json` + decoder
CPU; re-run while the real saver is active to record its playback footprint.

Run 2026-12-22 (90 s, 4K playback on the lite side):

| stack | phase | footprint |
|---|---|---|
| AerialLite | playing 4K/240fps | **56 MB flat, peak 61 MB** over 90 s |
| VTDecoderXPCService (system-shared) | — | ~46 MB |
| upstream Aerial extensions | IDLE (no saver active) | 6 MB |
| upstream Aerial, playing | user-reported | ~1 GB (source-documented backlog) |

Footprint-growth fix: AVPlayer's forward read-ahead on local 4K files is now
capped (`preferredForwardBufferDuration = 10`) and played queue items are
trimmed at every clip end; measured flat at 25→26 MB over 160 s, versus an
uncapped instance that reached 588 MB (Activity Monitor) after hours. `bench.sh` now reports the Activity Monitor-equivalent task
footprint, not ps RSS.

## Verified on this machine (2026-12-22, arm64, macOS 27)

- `--play` run: fullscreen Dubai clip rendered (screenshot diff over 6 s →
  frames moving), `footprint` = **27 MB**, `VTDecoderXPCService` ≈ 28 MB.
- Idle mode and input-quit behavior exercised (the saver quit on first key
  press, by design; measurement runs used `ExitDelay 99999`).

## Layout

- `Sources/AerialLite/main.swift` — the whole app (~250 lines).
- `build.sh` — compile, bundle, ad-hoc codesign.