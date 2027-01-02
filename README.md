# Guido's Jukebox

A cross-platform, local-first collaborative jukebox that plays music from a dynamic shared playlist, featuring a walk-up Kiosk UI, QR-code guest phone controls, a full-screen TV Stage View, live audio-reactive visualizers, synchronized song lyrics, and smart dynamic blendovers between songs.

**Target platforms:** Windows, macOS, and Android tablets (Host or Thin Remote), plus zero-install browser views for guest phones (`/`), TV displays (`/stage`), and the PIN-protected Host Console (`/host`).

> **Status:** Available on the [Microsoft Store](https://apps.microsoft.com/detail/9NXKLCZSTP4L) (Windows Release `v0.1.0+38` / MSIX `0.1.38.0`); macOS & Android tablet builds next. All 4 phases of the [Party-Ready Roadmap](./docs/PARTY_ROADMAP.md) are implemented.

### Install on Windows

<a href="https://apps.microsoft.com/detail/9NXKLCZSTP4L?launch=true&mode=full">
  <img src="https://get.microsoft.com/images/en-us%20dark.svg" alt="Get it from Microsoft" width="200" />
</a>

- **Open in Microsoft Store App:** [Launch Microsoft Store (`9NXKLCZSTP4L`)](https://apps.microsoft.com/detail/9NXKLCZSTP4L?launch=true&mode=full)
- **Microsoft Store Web Page:** [apps.microsoft.com/detail/9NXKLCZSTP4L](https://apps.microsoft.com/detail/9NXKLCZSTP4L)
- **Direct Windows URI (`Win+R`):** `ms-windows-store://pdp/?productid=9NXKLCZSTP4L`

---

## Screenshots

### Kiosk Main View (Desktop Host)
Frameless, resizable Kiosk layout with live spectrum/oscilloscope/turntable visualizers, synchronized lyrics (`±0.5s` nudge + manual search), full-song 3-band waveform mix timeline, and locked `#1` Next Up queue.

![Guido's Jukebox Kiosk Main View](./docs/screenshots/kiosk-main.png)

### Kiosk Host Hub — Stage Announcements, Soundboard, Requests & Photos
Central top-bar Host Hub for sending live TV announcements (`/stage`), triggering loud music-ducking soundboard jingles, moderating Party Photos (with click-to-enlarge lightbox), and fulfilling missing-song Wish List requests.

![Guido's Jukebox Host Hub — Stage & Sound](./docs/screenshots/kiosk-host-hub.png)

### TV Stage View (`/stage`)
Full-screen browser visualizer built for TVs and projectors — showing cover art, highlighted synced lyrics with upcoming lines, live spectrum bars, progress bar, the next 3 queued tracks, floating emoji reactions, Party Photo Wall backdrop, live announcements, and QR join codes (plus optional Wi-Fi QR).

![Guido's Jukebox TV Stage View](./docs/screenshots/stage-view.png)

### Companion Mobile Web Apps (`/` Guest Remote & `/host` Host Console)
| Guest Remote (`/`) | PIN-Protected Host Console (`/host`) |
| :---: | :---: |
| <img src="./docs/screenshots/guest-remote.png" alt="Guest Remote Mobile Web UI" width="340" /> | <img src="./docs/screenshots/host-console.png" alt="Host Console Mobile Web UI" width="340" /> |

---

## Features

### Dual-Deck Audio Engine & Smart Blendovers
- **Dual-Deck Crossfading (`flutter_soloud`):** Seamless Deck A / Deck B equal-power crossfades (default `8s`, configurable `2–16s`) with beat-aware outro/intro transition stretching so beats never clash.
- **Volume-Stable Adaptive Mix:** Automatically brings in the incoming track faster when the outgoing track fades early, keeping room loudness consistent.
- **Silence Trimming:** Cuts leading, trailing, and long internal silence automatically (on by default, configurable threshold defaulting to **`-60 dB`**).
- **Loudness Normalization & Enhancer:** Per-track EBU R128 / ReplayGain trim plus an optional master compressor & safety limiter to keep tracks evenly loud.
- **Karaoke Vocal Reduction:** Live deck-level vocal cancellation toggle for spontaneous sing-alongs.
- **Music-Only Speech & Jingle Ducking:** Smooth **Speech Duck (`15%`)** lowers only the music decks while keeping **Soundboard Jingles** (`Chime`, `Fanfare`, `Drumroll`, `Party Horn`) at full loudness with fast auto-ducking.
- **Safe Volume Ceiling & Live Device Switching:** Configurable max volume cap (`30%–100%`), smooth play/pause fades, live audio output device selector, and 1-tap reconnect.

### Visualizers, Waveform Timeline, Lyrics & Cover Art
- **60fps Audio-Reactive Visualizers:** Switch between **Studio Spectrum** (log-frequency bars), **Oscilloscope**, and **Turntable Halo** — click directly to cycle visualizer color palettes or enlarge cover art.
- **Full-Song 3-Band Waveform Mix Timeline:** Precomputed static waveform with separate colors for **Bass**, **Vocals**, and **Instruments** — scroll/pinch to zoom, click to seek, right-click to cycle color schemes, and preview the exact upcoming crossfade transition.
- **Synchronized Lyrics:** Resolution chain `Embedded tags → local .lrc → LRCLIB API` with source badges (`Embedded` / `Online • LRCLIB`), automatic sampler `Artist - Title` parsing, editable manual lyrics search with error reporting, auto-hide when unavailable, and live **`±0.5s` sync nudge** buttons.
- **Multi-Source Cover Art:** Local embedded art plus fuzzy + strict online matching across **iTunes (US/DE)**, **Deezer**, **TheAudioDB**, and **MusicBrainz / Cover Art Archive** — with manual cover search, restore-embedded option, and sampler `Artist - Title` splitting.

### Collaborative Guest Remote (`/`) & Queue Governance
- **Zero-Install QR Join & Name Prompt:** Guests scan the QR code on their phone (optional **Wi-Fi QR** right alongside it and on `/stage`). Renaming a guest updates their existing queued songs live.
- **Fair Round-Robin Queue & Locked `#1` Slot:** Balances turns fairly per guest, locks the very next track so upvotes cannot overwrite it, animates queue reordering on upvote, blocks self-upvotes, and turns duplicate adds into upvotes.
- **Recently-Played Cooldown:** Configurable block timer (default `2h`) prevents re-queueing songs that just played, showing the remaining wait time.
- **Discovery, Search & Genre Filtering:** Paginated search with *"Show More"*, genre filter icon, **Surprise Me**, **Recently Added**, browse by **Artist / Album / Folder**, and **Recently Played** history.
- **Dedications & Live Emoji Reactions:** Optional 100-char song dedication notes shown on `/stage` plus rate-limited floating reactions (`🔥 ❤️ 🙌 💃 🎉 👏`).
- **Guest Audio Uploads & Party Photo Wall:** Guests can upload MP3/FLAC/M4A/OGG/WAV tracks and party photos (JPG/PNG/WebP up to 10 MB, magic-byte checked), optionally gated by Host approval.
- **Hybrid Missing-Song Wish List (`yt-dlp` + `ffmpeg`):** When a song isn't in the local library, guests submit a request; hosts search and pick the exact track in the Kiosk **Host Hub** or `/host` console and play it natively through SoLoud with full crossfading and lyrics.

### Stage View (`/stage`), Host Hub & Party Management
- **TV Announcements (`/stage`):** Push large, high-visibility banners with quick presets, configurable duration (`5s`–`2m` or *Until cleared*), and optional music ducking from both the **Kiosk Host Hub** and **`/host`**.
- **Party Photo Wall Moderation:** Displays approved photos softly framed (`object-fit: contain`) behind a halo-shadowed lyrics scrim on `/stage`, with a live **Show on TV** toggle and click-to-enlarge **lightbox** in both Kiosk and `/host`.
- **Party Moods (Auto-DJ Profiles):** Define named genre/folder/playlist moods (*Warm-up*, *Dance*, *Late Night*) and switch live from Settings or `/host`.
- **Crowd Governance & Guardrails:** "Do Not Play" exclusion rules (track/genre/folder), max track duration cap, per-guest queue limit, crowd **Vote-to-Skip** threshold, and duplicate finder with automatic higher-quality/larger-file deduplication and in-place metadata swap.
- **Library & Database Maintenance:** Background low-priority folder scanning, playable-file validation, folder removal, DB stats, purge/re-scan tools, and right-click metadata editor (full path, Show in Explorer, manual cover/lyrics search, duplicate swap).
- **Party Reliability & Recap:** SQLite queue & playback session persistence (restores safely paused with cached lyrics), Windows keep-awake during playback, close-while-playing guard, **1-minute CPU history graph** in the version pill, **Party Recap** summary, and **M3U / CSV** session export.

### Security, Themes & UI Polish
- **Security Hardening ([`docs/SECURITY_REPORT.md`](./docs/SECURITY_REPORT.md)):** Salted iterated SHA-256 PIN hashing (`20,000` rounds), per-IP brute-force lockout, 12h expiring bearer tokens + logout, strict YouTube URL allowlist & `yt-dlp` safeguards, streaming capped uploads with magic-byte verification, opaque folder tokens, no wildcard CORS, CSP/security headers, and CSV formula neutralization.
- **6 Modern Dark & Bright Themes:** Precision turntable identity with instant live theme switching (`Obsidian Studio`, `Nordic Slate`, and more — see [`docs/brand-and-themes.html`](./docs/brand-and-themes.html)).
- **Resizable Frameless Kiosk UI:** Drag pane dividers to customize visualizer, cover art, and queue proportions; persisted across launches.

---

## Architecture Overview

- **Native App & UI:** **Flutter (Dart)** with custom `CustomPainter` / GPU visualizers across Windows, macOS, and Android tablets.
- **Audio Engine & DSP:** **`flutter_soloud`** (C++ SoLoud FFI) with dual-deck equal-power adaptive crossfades, music-only ducking bus, global compressor/limiter, EBU R128 loudness normalization, and real-time 256-bin FFT + waveform analysis.
- **Embedded LAN Server & Discovery:** Dart **`shelf`** HTTP/WebSocket server + **`bonsoir`** mDNS + QR code generator serving Guest (`/`), TV Stage (`/stage`), and Host Console (`/host`).
- **Persistence & Search:** Local **SQLite (`sqlite3` + `FTS5`)** for instant library search across 77k+ tracks, cached waveform analysis, lyrics cache, play history, session queue, wish list, and photo metadata.

---

## Quick Start (Windows)

**Prerequisites:** Flutter SDK (with Windows Desktop toolchain), MSVC Build Tools; optional `yt-dlp` and `ffmpeg` for Wish List fetching and karaoke preprocessing.

```powershell
cd app
flutter pub get

# Static analysis & unit/widget tests
dart analyze
flutter test --no-pub -r expanded

# Parallel Windows Release build
$env:CMAKE_BUILD_PARALLEL_LEVEL = [Environment]::ProcessorCount
$env:CL = '/MP'
flutter build windows --release

# Launch
.\build\windows\x64\runner\Release\guidos_jukebox.exe
```

### Microsoft Store Package (MSIX)

```powershell
# Builds unsigned x64 MSIX for Partner Center upload
.\scripts\build-msix.ps1
```

See [`docs/MICROSOFT_STORE.md`](./docs/MICROSOFT_STORE.md) for Product Identity details, Store ID (`9NXKLCZSTP4L` — [Microsoft Store](https://apps.microsoft.com/detail/9NXKLCZSTP4L) / `ms-windows-store://pdp/?productid=9NXKLCZSTP4L`), upload steps, and certification notes.

> **Tip:** Set `JUKEBOX_DATA_DIR` to launch an isolated instance with its own database and caches without touching your main library.

---

## Living Documentation

- **[Architecture & Technical Specification (`docs/ARCHITECTURE.md`)](./docs/ARCHITECTURE.md)** — Full design baseline, ADRs (`ADR-001` – `ADR-012`), Mermaid diagrams, SQLite schema, and LAN API contract.
- **[Party-Ready Roadmap (`docs/PARTY_ROADMAP.md`)](./docs/PARTY_ROADMAP.md)** — Completed Phases 1–4 covering survival, curation, Wish List/DSP polish, and guest delight.
- **[Security Audit & Hardening Report (`docs/SECURITY_REPORT.md`)](./docs/SECURITY_REPORT.md)** — Defensive security review findings and verified hardening controls.
- **[Microsoft Store Packaging (`docs/MICROSOFT_STORE.md`)](./docs/MICROSOFT_STORE.md)** — Unsigned x64 MSIX build script, Product Identity, asset generator, and Partner Center upload guide.
- **[Privacy Policy (`PRIVACY.md`)](./PRIVACY.md)** — Local-first privacy statement covering local library access, LAN web server, and optional metadata APIs.
- **[Interactive Architecture Explorer (`docs/architecture-visualizer.html`)](./docs/architecture-visualizer.html)** — Self-contained offline HTML visualizer with interactive topology, blendover/FFT simulator, fair-queue simulator, and ADR cards.
- **[Brand Identity & Theme Studio (`docs/brand-and-themes.html`)](./docs/brand-and-themes.html)** — Turntable app icon suite (`assets/branding/app-icon-*.svg`) and 6 Dark & Bright color schemes ([`assets/branding/theme-tokens.json`](./assets/branding/theme-tokens.json)).

> **Living-Doc Convention:** Whenever architectural decisions, APIs, schemas, or subsystem boundaries evolve, update `docs/ARCHITECTURE.md` and `docs/architecture-visualizer.html` in the same commit.
