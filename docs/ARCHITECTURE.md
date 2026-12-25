# Guido's Jukebox — Architecture & Technical Specification

> **Document Status:** Living Architecture Specification (v1.1 — Party-Ready Roadmap Baseline)  
> **Target Platforms:** Windows, macOS, Android Tablets (Host or Remote) + Browser Clients (Guest Phones & TV Stage)  
> **Interactive Companion:** [docs/architecture-visualizer.html](./architecture-visualizer.html) (open locally in any browser for interactive topology, blendover DSP, fair-queue, and ADR exploration)  
> **Party Roadmap:** [docs/PARTY_ROADMAP.md](./PARTY_ROADMAP.md) (4-phase plan for house & birthday parties)

---

## 1. Vision, Goals & Non-Goals

### Vision
**Guido's Jukebox** is a cross-platform, local-first collaborative jukebox built for living rooms, parties, and gatherings. Anyone in the room can browse the music library or upload their own songs—either directly on the host/tablet screen or by scanning a QR code on their phone—while the main display delivers an audio-reactive GPU visualizer, synchronized song lyrics, and smooth DJ-inspired dynamic blendovers between tracks.

### Core Goals
- **Local-First & Offline-Capable:** Core playback, library search, dynamic crossfading, FFT visualizers, embedded/local lyrics, and LAN guest queueing work with zero internet dependency.
- **True Cross-Platform Parity:** Runs natively on **Windows**, **macOS**, and **Android tablets** from a single Flutter/Dart codebase, with zero-install browser access for **guest phones** and **TV/projector stage displays**.
- **Seamless Dynamic Blendover:** Dual-deck playback with loudness normalization, silence/outro energy detection, equal-power crossfade curves, and optional subtle filter sweeps—eliminating jarring gaps and volume jumps.
- **Fair, Effortless Collaboration:** Fair round-robin queue interleaving, upvoting, duplicate cooldowns, Auto-DJ fallback, and Host PIN moderation keep the party flowing without one guest dominating the queue.
- **Cohesive Audio-Visual Experience:** 60fps GPU fragment-shader visualizers driven by real-time 256-bin FFT + beat-onset detection, morphing album-art color palettes during transitions, and synchronized scrolling lyrics.

### Explicit Non-Goals (v1)
- **DRM Streaming Integrations (Spotify, Apple Music, Tidal):** Commercial streaming SDKs restrict raw PCM audio access required for custom dual-deck DSP crossfading and true FFT analysis.
- **Full DJ Beat-Grid Tempo/Pitch Warping (v1):** BPM-matched time-stretching is deferred beyond v1; v1 establishes the `TransitionStrategy` abstraction so beat-matching can be plugged in later without rewriting the audio engine.
- **Cloud Accounts or Public Internet Hosting:** Designed strictly for local device and trusted LAN/Wi-Fi usage.

---

## 2. Architectural Decision Log (ADRs)

| ID | Area | Decision Summary | Status |
| :--- | :--- | :--- | :--- |
| **ADR-001** | Music Sources | Local files / NAS (`MP3`, `FLAC`, `M4A`, `OGG`, `WAV`) + optional guest uploads | Accepted |
| **ADR-002** | Playback Topology | Flexible Host (Win/macOS/Android tablet) + LAN Companion remotes/displays | Accepted |
| **ADR-003** | Cross-Platform Stack | **Flutter (Dart)** native app + lightweight bundled Web UI for LAN clients | Accepted |
| **ADR-004** | Audio & LAN Server Core | Pure Dart + **`flutter_soloud`** (C++ audio/FFT) + Dart **`shelf`** HTTP/WS server | Accepted |
| **ADR-005** | Dynamic Blendover | Smart Dynamic Crossfade v1 (Dual-deck equal-power + ReplayGain + outro energy cue + subtle EQ sweep) | Accepted |
| **ADR-006** | Queue Governance | Fair Round-Robin per guest + Upvotes + Duplicate cooldown + Auto-DJ + Host PIN | Accepted |
| **ADR-007** | Guest Companion & Uploads | Lightweight static Web App (`<100 KB`, HTML/CSS/TS) + sandboxed guest uploads | Accepted |
| **ADR-008** | Song Texts (Lyrics) | Hybrid pipeline: Embedded tags -> local `.lrc` -> **LRCLIB** API fallback -> SQLite cache | Accepted |
| **ADR-009** | Visualizer & Display Modes | Multi-preset Impeller GLSL shaders + Album-Art Color Morphing + Split/Stage + LAN `/stage` | Accepted |
| **ADR-010** | Persistence & Discovery | Local **SQLite (`Drift` + `FTS5`)** + **mDNS (`bonsoir`)** + LAN **QR Code** | Accepted |
| **ADR-011** | Architecture Docs | Living `docs/ARCHITECTURE.md` (ADRs + Mermaid) + `docs/architecture-visualizer.html` | Accepted |
| **ADR-012** | Brand & Theme System | Precision turntable SVG icons + 6 industrial dark/bright color schemes (`theme-tokens.json`) | Accepted |
| **ADR-013** | Host Remote & Announcements | PIN-protected `/host` mobile console, smooth Speech Ducking & live TV `/stage` banner announcements | Accepted |
| **ADR-014** | Party Uptime Safeguards | OS WakeLock, SQLite queue persistence, live audio output switching, volume ceiling & Wi-Fi Join QR | Accepted |
| **ADR-015** | Curation & Crowd Moderation | Auto-DJ Mood profiles, Do-Not-Play exclusions, duration/queue caps, Vote-to-Skip & upload approval | Accepted |
| **ADR-016** | Wish List & Karaoke DSP | Hybrid `yt-dlp` + `ffmpeg` session fetch + per-track LUFS + lightweight L−R vocal reduction | Accepted |

### Detailed ADR Records

#### ADR-001: Local Music Library + Optional Guest Uploads
- **Context:** Real-time FFT spectrum visualization, loudness normalization, and dynamic outro-aware crossfades require direct access to decoded PCM audio samples.
- **Decision:** Source audio from local folders / mounted NAS shares (`MP3`, `FLAC`, `M4A/AAC`, `OGG/Opus`, `WAV`) plus optional validated audio uploads from guests over LAN.
- **Rationale:** Guarantees 100% offline reliability, zero DRM barriers, low latency, and complete DSP control.
- **Consequences:** Requires a fast background library scanner, metadata tag parser, and upload validation/sandboxing.

#### ADR-002: Flexible Host + LAN Companion Topology
- **Context:** Sometimes a Windows/macOS machine drives the living-room speakers; other times an Android tablet is plugged directly into a Bluetooth/AUX speaker, or acts as a coffee-table controller for a desktop host.
- **Decision:** Every Flutter binary (Windows, macOS, Android tablet) can boot either as a **Standalone Player Host** (running audio + DB + embedded LAN server) or as a **Thin Remote Client** connected to another host on the LAN.
- **Rationale:** Avoids locking Android tablets to remote-only mode while still supporting dedicated host + thin remote setups.
- **Consequences:** UI state must bind cleanly to an abstract `JukeboxSessionPort` (local host engine or WebSocket remote proxy). Android host mode requires a Foreground Service + WakeLock to keep audio and the HTTP/WS server alive when the screen dims.

#### ADR-003: Flutter (Dart) Native App + Bundled Web Companion
- **Context:** Needs consistent touch ergonomics on Android tablets, native desktop windowing on Windows/macOS, and smooth 60fps shader rendering.
- **Decision:** Build the primary app in **Flutter (Dart)** using Impeller GPU rendering (`FragmentProgram` GLSL shaders) for Windows, macOS, and Android, while bundling a tiny static web frontend for phone guests and `/stage` TV browsers.
- **Rationale:** Single native UI codebase across all three primary targets with top-tier tablet touch performance and GPU shader support, while phones require zero app install.
- **Consequences:** The guest/stage web assets are maintained as a small, zero-framework (or ultra-light TypeScript/Vite) bundle embedded in Flutter's assets directory.

#### ADR-004: Pure Dart + `flutter_soloud` + Dart `shelf` Server
- **Context:** Needed a cross-platform dual-deck audio engine with real-time FFT and an embedded LAN HTTP/WebSocket server without maintaining custom C++/Rust NDK toolchains in v1.
- **Decision:** Use **`flutter_soloud`** (FFI bindings to the C++ SoLoud audio engine) for multi-voice playback, per-voice volume/filter fades, and real-time 256-bin FFT/waveform data; use Dart **`shelf`** + **`shelf_web_socket`** for the embedded LAN HTTP/WebSocket server.
- **Rationale:** Single Dart/Flutter build pipeline across Windows, macOS, and Android with built-in audio analysis and low-latency mixing.
- **Consequences:** Offline track analysis (loudness/RMS outro cue extraction) runs in background Dart isolates (or via SoLoud/FFmpeg helper if needed for exotic codecs) and caches results in SQLite so playback starts instantaneously.

#### ADR-005: Smart Dynamic Crossfade (v1)
- **Context:** Fixed crossfades often cut off vocal endings or overlap two loud choruses awkwardly; full DJ beat-grid warping adds heavy DSP complexity.
- **Decision:** Implement a dual-deck (`Deck A` / `Deck B`) **Smart Dynamic Crossfade** behind a pluggable `TransitionStrategy` interface:
  1. ReplayGain / LUFS loudness normalization per track.
  2. Automatic leading silence trim + trailing RMS energy-drop outro detection (`fadeOutCueMs`).
  3. Equal-power gain curve ($\cos(\frac{\pi}{2} t)$ out / $\sin(\frac{\pi}{2} t)$ in).
  4. Optional subtle biquad high-pass/low-pass gentle sweep during overlap.
- **Rationale:** Delivers smooth, musical, radio/club-grade blendovers immediately while keeping the architecture open for a future `BeatMatchedStrategy`.
- **Consequences:** Tracks need an initial lightweight analysis pass (cached in `track_analysis` table); unanalyzed tracks gracefully fall back to a configurable equal-power crossfade.

#### ADR-006: Fair Round-Robin Queue Governance + Upvotes + Auto-DJ + Host PIN
- **Context:** Shared party playlists break down when one person queues 15 songs in a row, repeats hits endlessly, or leaves the queue empty.
- **Decision:** Use **Fair Round-Robin** turn scheduling per guest (weighted by upvotes within a guest's turn/tier), recent-play duplicate cooldown, an **Auto-DJ** fallback selector when the queue empties, and a **Host PIN** guarding destructive/admin actions (skip, remove, reorder, volume, guest upload toggle).
- **Rationale:** Keeps the playlist democratic, responsive to crowd favorites, and safe from accidental or mischievous skips.
- **Consequences:** Every queue entry tracks `requested_by_guest_id`, `priority_round`, and `vote_score`; recalculation happens deterministically on queue mutation.

#### ADR-007: Lightweight Bundled Guest Web UI (`<100 KB`) + Managed Uploads
- **Context:** Guests scanning a QR code on party Wi-Fi expect instant page load without downloading a multi-megabyte SPA.
- **Decision:** Bundle a minimalist static HTML/CSS/TS web app (`<100 KB` gzipped) served directly by Dart `shelf`, supporting library search, queue viewing, upvoting, and validated audio uploads (`MP3`, `M4A`, `FLAC`, `OGG`, `WAV`) into a configurable **Session Temporary** or **Permanent Guest Imports** folder.
- **Rationale:** Sub-second load on any mobile browser; keeps uploads isolated and configurable by the host.
- **Consequences:** Upload endpoint must enforce strict file-extension + magic-byte validation, max file size limits, disk-space checks, and optional Host PIN/approval gates.

#### ADR-008: Hybrid Synced Lyrics Pipeline
- **Context:** Party sing-alongs need time-synced lyrics even when offline, while gracefully enriching tracks that lack embedded `.lrc` data when internet is available.
- **Decision:** Resolve lyrics in strict priority order: (1) Embedded audio tags (`SYLT`, `USLT`, Vorbis `LYRICS`), (2) local `.lrc` sidecar file, (3) **LRCLIB** public REST API (when online & enabled), caching every resolved result in local SQLite (`lyrics_cache`).
- **Rationale:** Offline-first, zero API key required, and automatically builds a permanent offline lyrics cache over time.
- **Consequences:** Plain unsynced lyrics must be supported gracefully alongside timestamped LRC lines, and lyrics timelines must interpolate smoothly across deck crossfades.

#### ADR-009: Multi-Preset GPU Visualizer + Color Morphing + `/stage` TV Display
- **Context:** The jukebox acts as both an interactive kiosk and visual centerpiece on desktops, tablets, or living-room TVs.
- **Decision:** Build an extensible `VisualizerPreset` system powered by Flutter Impeller GLSL `FragmentProgram` shaders + Canvas overlays driven by 256-bin FFT, waveform, and beat-onset energy. Extract dominant album-art palettes and interpolate colors smoothly during track blendovers. Support **Split Kiosk**, **Fullscreen Stage**, and a **LAN `/stage` browser view** synced via WebSocket (`~20–30 Hz` downsampled FFT + lyrics + artwork).
- **Rationale:** Native 60fps visuals on desktop/tablet plus instant zero-install big-screen TV/projector casting via any browser.
- **Consequences:** WebSocket `/stage` frames must be throttled and compact (e.g., 24-band quantized `Uint8` FFT array) so Wi-Fi bandwidth stays negligible.

#### ADR-010: SQLite (`Drift` + `FTS5`) + mDNS (`bonsoir`) + QR Code
- **Context:** Searching 50,000+ local tracks across guests and remotes must be instant, and Android tablets should find a desktop host without typing IP addresses.
- **Decision:** Persist library metadata, FTS5 search index, audio analysis cues, lyrics cache, play history, and settings in local **SQLite via Drift**. Advertise the host via **mDNS/Bonjour (`bonsoir`)** for automatic Flutter-to-Flutter pairing and display a **QR Code** (`http://<lan-ip>:<port>/?join=<session>`) for guest phones.
- **Rationale:** ACID crash-safety, instant typo-tolerant full-text search, and zero-config LAN onboarding.
- **Consequences:** Host needs clean LAN IP interface selection (preferring active Wi-Fi/Ethernet over virtual VPN adapters) and clear firewall prompts on Windows/macOS.

#### ADR-011: Living Architecture Documentation & Interactive Explorer
- **Context:** Architectural clarity should stay synchronized as implementation evolves across milestones.
- **Decision:** Maintain `docs/ARCHITECTURE.md` (ADRs + GitHub-native Mermaid diagrams) alongside a zero-dependency interactive HTML explorer at `docs/architecture-visualizer.html`.
- **Rationale:** Mermaid gives clean diffable diagrams directly on GitHub; the HTML explorer lets stakeholders interactively inspect topology modes, simulate blendover curves, test fair-queue ordering, and filter ADRs.
- **Consequences:** Any architectural change or new ADR must update both files in the same PR/commit.

#### ADR-012: Visual Identity, App Icon & Theme System
- **Context:** The application needs a modern, native industrial aesthetic across Windows, macOS, and Android tablets that remains readable in both dark living-room parties and bright daylight environments—without falling into generic neon AI clichés.
- **Decision:** Adopt a precision turntable SVG icon suite (`assets/branding/app-icon-dark.svg`, `app-icon-light.svg`, `app-icon-mono.svg`) paired with 6 curated, high-contrast color schemes (3 Dark: `Obsidian Studio`, `Midnight Vinyl`, `Nordic Slate`; 3 Bright: `Dieter Ceramic`, `Sunlit Linen`, `Alabaster Cobalt`) defined in `assets/branding/theme-tokens.json` and showcased in `docs/brand-and-themes.html`. Album-art tinting is capped at `<= 14%` surface wash on Stage/Now Playing backdrops so foreground typography and controls always respect theme tokens.
- **Rationale:** Tactile matte surfaces, `1px` structural borders, and single-source design tokens translate directly into Flutter `ThemeData` / `ColorScheme` and web CSS variables while keeping lyrics and queue lists crisp.

#### ADR-013: PIN-Protected `/host` Phone Remote, Speech Ducking & TV Announcements
- **Context:** At 20–60 guest house parties the host mingles away from the laptop and needs instant playback, queue, and crowd-communication controls from a phone.
- **Decision:** Serve a dedicated mobile-first `/host` web console backed by `/api/host/*` bearer-token auth (random 32-byte tokens issued via Host PIN and invalidated immediately when the PIN changes or clears). Expose Play/Pause, Blend Skip, smooth 15% Speech Ducking, Volume + Max Ceiling, Queue Reorder/Remove, Auto-DJ quick toggles, and live TV `/stage` announcement banners (with optional auto-ducking).
- **Rationale:** Keeps guest `/` UI uncluttered while letting the host moderate reliably from any phone browser with zero extra app installs.

#### ADR-014: Party Uptime Safeguards
- **Context:** Six-hour party runs fail if Windows sleeps, the app closes mid-song, a USB DAC disconnects, a speaker gets clipped, or guests struggle to join Wi-Fi.
- **Decision:** Enable native Windows keep-awake (`SetThreadExecutionState`) while playing, prompt before closing mid-song, persist `session_queue` and active track/position in SQLite (restoring paused on boot), support live `flutter_soloud` playback device selection/reconnect, enforce a configurable master volume ceiling (`30%`–`100%`), display a standard `WIFI:` Join QR alongside the Jukebox QR + `/print-qr` poster, and probe LAN port reachability.
- **Rationale:** Prevents the most common real-world party failures without relying on external watchdogs or manual OS tweaking.

#### ADR-015: Party Curation & Crowd Moderation
- **Context:** Large local libraries (77k+ tracks) contain tracks unsuitable for parties (holiday, spoken, 20-minute mixes), and guests need fair limits without heavy policing.
- **Decision:** Add switchable Auto-DJ Mood profiles (multi-genre/folder/playlist), Do-Not-Play exclusions, max track duration guards, per-guest active queue caps, configurable Crowd Vote-to-Skip, guest self-removal (except locked `#1`), and a 1-tap toggle for Host Approval of guest audio/photo uploads (auto-approve by default for trusted friend groups).
- **Rationale:** Balances spontaneous friend collaboration with consistent party pacing.

#### ADR-016: Hybrid External Song Wish List & Karaoke Vocal Reduction
- **Context:** Guests occasionally request tracks missing from local storage, while DRM streaming SDKs block dual-deck DSP crossfades, waveforms, and FFT visualizers.
- **Decision:** Support a hybrid Wish List workflow where guests submit missing songs for host approval (or optional auto-fetch) using local `yt-dlp` + `ffmpeg` into a temporary session folder played natively through SoLoud. Complement the master compressor with per-track EBU R128 loudness normalization and a lightweight L−R phase-cancellation Karaoke toggle.
- **Rationale:** Preserves 100% native dual-deck mixing and visualizer parity while gracefully covering rare requests and sing-alongs.
- **Consequences:** Platform icon generators (`flutter_launcher_icons`, macOS `.icns`, Windows `.ico`, Android adaptive layers) derive from `assets/branding/app-icon-*.svg`.

---

## 3. System Topology & Deployment Modes

Guido's Jukebox supports three seamless deployment topologies using the exact same application binary:

1. **Mode A — Standalone All-in-One Kiosk:** A single Windows PC, macOS Mac, or Android tablet connects to speakers, reads local music, runs the dual-deck engine + visualizer + lyrics, and takes walk-up touch/mouse input.
2. **Mode B — Party Host + Guest QR Phones + Optional TV `/stage`:** The host runs playback and the embedded Dart `shelf` server. Guests scan the on-screen QR code with their phones to search, queue, upvote, and upload tracks. A smart TV or projector browser opens `http://<host-ip>:<port>/stage` for fullscreen visuals + lyrics.
3. **Mode C — Desktop Host + Android Tablet Thin Remote:** A desktop/mini-PC stays wired to the Hi-Fi speakers as Host; an Android tablet on the coffee table discovers the host via mDNS (`_guidosjukebox._tcp`) and runs in **Remote Kiosk Mode** (synchronized queue, artwork, lyrics, and host PIN controls).

```mermaid
flowchart LR
    subgraph Storage["Local & Network Storage"]
        LocalFiles["Local Music Folder / NAS (MP3, FLAC, M4A, OGG, WAV)"]
        GuestStore["Guest Uploads Folder (Session or Permanent)"]
        SQLite["SQLite + FTS5 DB (Metadata, Cues, Lyrics, Queue)"]
    end

    subgraph Host["Host Device (Windows / macOS / Android Tablet)"]
        UI["Flutter Presentation Layer (Split Kiosk / Stage / Admin)"]
        Domain["Domain Core (Queue Engine, Blendover, Lyrics, Auto-DJ)"]
        Audio["flutter_soloud Engine (Deck A + Deck B + 256-bin FFT)"]
        LanServer["Dart shelf Server (HTTP REST + WebSockets + Static Web)"]
        MDNS["mDNS Advertiser (_guidosjukebox._tcp) + QR Generator"]
    end

    subgraph LAN["Local Wi-Fi / LAN Clients"]
        Phones["Guest Phones (Zero-Install Web UI via QR)"]
        TabletRemote["Android Tablet Remote (Flutter Thin Client via mDNS)"]
        TVStage["TV / Projector Browser (/stage Fullscreen Visuals + Lyrics)"]
    end

    Internet["LRCLIB Public API (Optional Online Synced Lyrics)"]

    LocalFiles --> Domain
    GuestStore --> Domain
    Domain <--> SQLite
    Domain --> Audio
    Audio -->|"60fps FFT & Waveform"| UI
    Domain --> UI
    Domain <--> LanServer
    LanServer <-->|"HTTP + WS /ws/guest"| Phones
    Phones -->|"Audio Upload (MP3/FLAC/M4A/OGG)"| LanServer
    LanServer <-->|"HTTP + WS /ws/remote"| TabletRemote
    LanServer -->|"WS /ws/stage (25Hz FFT + Lyrics)"| TVStage
    MDNS -.->|"Auto-Discovery"| TabletRemote
    Domain -.->|"HTTPS Fallback + Cache"| Internet
```

---

## 4. Application Layered Architecture (Flutter + Dart Core)

The codebase follows a clean **Hexagonal / Ports-and-Adapters** separation so UI screens stay identical whether bound to a **LocalHostSession** or a **RemoteWebSocketSession**.

```mermaid
flowchart TD
    subgraph Presentation["Presentation Layer (Flutter + Impeller GPU)"]
        Shell["App Shell & Mode Switcher (Host vs Remote Client)"]
        SplitView["Jukebox Split View (Now Playing + Visualizer + Queue + Search)"]
        StageView["Party Stage Fullscreen (Shaders + Synced Lyrics + Next-Up Toast)"]
        QrOverlay["QR Join & Host PIN Admin Modals"]
        ShaderEngine["Impeller GLSL Visualizer Engine (60fps FragmentProgram)"]
        LyricsWidget["Synced Lyrics Timeline Renderer"]
    end

    subgraph Application["Application & Domain Layer (Pure Dart)"]
        SessionPort["JukeboxSessionPort (Unified Host / Remote Interface)"]
        Orchestrator["PlaybackOrchestrator (Clock, Track Lifecycle, Events)"]
        BlendEngine["DualDeckBlendoverEngine (TransitionStrategy + Curves)"]
        QueueEngine["QueueGovernanceEngine (Round-Robin, Votes, Cooldowns)"]
        AutoDJ["AutoDjEngine (Smart Fallback Selector)"]
        LyricsService["LyricsResolver (Embedded -> .lrc -> LRCLIB -> Cache)"]
        Scanner["LibraryScanner & AudioAnalyzer (Tags, ReplayGain, Outro Cues)"]
        PaletteService["ColorPaletteExtractor (Artwork Palette + Lerp)"]
    end

    subgraph Infrastructure["Infrastructure & Adapters"]
        SoLoudAdapter["flutter_soloud Adapter (Deck A/B Voices, Filters, 256-bin FFT)"]
        DriftRepo["Drift SQLite + FTS5 Repository"]
        ShelfServer["Dart shelf HTTP + WebSocket Server + Static Assets"]
        UploadGuard["Upload Validator (Magic Bytes, Size Cap, Quarantine)"]
        MdnsService["bonsoir mDNS Advertiser & Discovery"]
        LrclibClient["LRCLIB REST Client (Rate-limited HTTPS)"]
        OsBridge["Platform Services (Android ForegroundService / WakeLock / File Pickers)"]
    end

    Presentation --> SessionPort
    Shell --> Presentation
    SessionPort --> Orchestrator
    SessionPort --> QueueEngine
    Orchestrator --> BlendEngine
    Orchestrator --> LyricsService
    Orchestrator --> PaletteService
    QueueEngine --> AutoDJ
    BlendEngine --> SoLoudAdapter
    Orchestrator --> DriftRepo
    QueueEngine --> DriftRepo
    Scanner --> DriftRepo
    LyricsService --> DriftRepo
    LyricsService --> LrclibClient
    ShelfServer --> SessionPort
    ShelfServer --> UploadGuard
    UploadGuard --> Scanner
    MdnsService --> ShelfServer
    SoLoudAdapter -->|"FFT + Waveform Stream"| ShaderEngine
    OsBridge --> SoLoudAdapter
```

### Key Architectural Boundary: `JukeboxSessionPort`
- **On a Host device:** `LocalJukeboxSession` implements `JukeboxSessionPort` directly against in-memory Domain services + `flutter_soloud`, while `ShelfServer` subscribes to its state streams to broadcast updates over WebSockets.
- **On a Remote Android Tablet:** `RemoteJukeboxSession` implements `JukeboxSessionPort` over WebSockets (`/ws/remote`) + REST calls to the discovered Host. All queue, search, lyrics, and PIN admin UI widgets work unchanged.

---

## 5. Dual-Deck Dynamic Blendover Audio Pipeline

The blendover engine eliminates dead air and jarring transitions using two independent playback voices (**Deck A** and **Deck B**) inside `flutter_soloud`, coordinated by a deterministic state machine and background track analysis.

### Signal & DSP Pipeline

```mermaid
flowchart LR
    TrackFile["Audio File (FLAC / MP3 / M4A / OGG / WAV)"] --> Analyzer["Offline Track Analyzer (Cached in SQLite)"]
    Analyzer -->|"ReplayGain dB, fadeInCueMs, fadeOutCueMs"| GainCalc["Loudness Target (-14 LUFS Normalized)"]

    subgraph Mixer["flutter_soloud Real-Time Audio Graph"]
        DeckA["Deck A Voice (Source + Pre-Gain + Optional Biquad Filter)"]
        DeckB["Deck B Voice (Source + Pre-Gain + Optional Biquad Filter)"]
        Curve["Equal-Power Crossfade Gain: cos(pi/2 * t) / sin(pi/2 * t)"]
        MasterBus["Master Bus + Soft Limiter (Prevents Clipping During Overlap)"]
        FftTap["Real-Time Analysis Tap (256-bin FFT + Waveform PCM)"]
    end

    GainCalc --> DeckA
    GainCalc --> DeckB
    DeckA --> Curve
    DeckB --> Curve
    Curve --> MasterBus
    MasterBus --> Speakers["OS Audio Output (WASAPI / CoreAudio / Oboe-AAudio)"]
    MasterBus --> FftTap
    FftTap -->|"60fps Local"| LocalVis["Flutter Impeller GLSL Shaders"]
    FftTap -->|"25Hz 24-Band Uint8"| StageWS["WebSocket /ws/stage TV Display"]
```

### Dynamic Blendover Mechanics (v1)
1. **Loudness Normalization:** During library scan (and lazily on first play if unanalyzed), integrated loudness or ReplayGain tags are resolved. Each deck applies per-track pre-gain targeting `-14 LUFS` (clamped with headroom protection so quiet acoustic tracks aren't over-boosted into clipping).
2. **Silence & Outro Energy Detection:**
   - **Leading Silence Trim (`fadeInCueMs`):** Skips initial digital silence (`< -55 dBFS`) so incoming tracks start crisply.
   - **Dynamic Outro Cue (`fadeOutCueMs`):** Analyzes the final `25s` of the track in `100ms` RMS windows. Instead of always waiting for the end timestamp, the blendover triggers early when trailing energy drops below `-28 dBFS` (sustained for `> 1.5s`) or falls back to `durationMs - configuredFadeMs` for tracks that end abruptly.
3. **Equal-Power Crossfade Curve:**
   - Given normalized transition progress $t \in [0, 1]$:
     - Outgoing deck gain: $g_{\text{out}}(t) = \cos\left(\frac{\pi}{2} t\right)$
     - Incoming deck gain: $g_{\text{in}}(t) = \sin\left(\frac{\pi}{2} t\right)$
   - Preserves perceived constant acoustic power ($g_{\text{out}}^2 + g_{\text{in}}^2 = 1$) across the overlap without a mid-fade volume dip.
4. **Optional Subtle Filter Sweep:** Users can toggle *Smooth EQ Blend*—gently rolling off sub-bass (`< 120 Hz`) on the outgoing track during the final 40% of the fade so two kick drums don't clash.
5. **Pluggable `TransitionStrategy` Interface:** Exposes `computeOverlapPlan(outgoingAnalysis, incomingAnalysis, settings)` so v2 can introduce `BeatMatchedTransitionStrategy` without touching UI or queue layers.

### Dual-Deck State Machine

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> LoadingDeckA : "Track queued or Auto-DJ starts"
    LoadingDeckA --> PlayingA : "Cue ready (fadeInCueMs applied)"
    PlayingA --> PreloadingB : "Remaining time <= 15s (fetch next + lyrics)"
    PreloadingB --> BlendingAtoB : "Reached fadeOutCueMs or manual Next"
    BlendingAtoB --> PlayingB : "Transition complete (t = 1.0); unload A"
    PlayingB --> PreloadingA : "Remaining time <= 15s (fetch next + lyrics)"
    PreloadingA --> BlendingBtoA : "Reached fadeOutCueMs or manual Next"
    BlendingBtoA --> PlayingA : "Transition complete (t = 1.0); unload B"
    PlayingA --> Idle : "Queue empty and Auto-DJ disabled"
    PlayingB --> Idle : "Queue empty and Auto-DJ disabled"
```

---

## 6. Dynamic Playlist Governance & Multi-User Collaboration

### Fair Round-Robin Scheduling Algorithm
To ensure everybody in the room gets their music played without one enthusiastic user monopolizing the next hour:

1. **Guest Identity:** Every walk-up request uses a `"Kiosk"` guest ID (or optional guest nickname); every phone browser receives a persistent `guest_token` cookie/localStorage ID + chosen display name.
2. **Turn Assignment (`round_index`):** When Guest $G$ adds a track, it is assigned `round_index = max(current_active_round, G_last_round + 1)`.
   - Example: Alice adds 3 songs -> Alice gets rounds `1, 2, 3`. Bob then adds 1 song -> Bob gets round `1` (playing right after the current round-1 tracks, ahead of Alice's 2nd and 3rd songs!).
3. **Upvote Weighting:** Within the same `round_index`, tracks sort by **net `vote_score` descending**, then by **`created_at` ascending** (FIFO tie-breaker).
   - Configurable **Crowd Boost**: Optionally, tracks reaching a high upvote threshold (e.g., `+5` votes) can promote by 1 round.
4. **Duplicate & Cooldown Guard:** Prevents queuing a track already in the active queue or played within the last $N$ minutes (configurable, default `45 min`; Host PIN can override).
5. **Auto-DJ Fallback:** When the active queue becomes empty, `AutoDjEngine` selects a track from the local library (filtering out tracks within the cooldown window and preferring balanced genres/artists) and marks it `source = auto_dj`. Whenever any guest adds a real request, it immediately takes priority ahead of queued Auto-DJ filler.
6. **Host PIN Controls:** A 4–6 digit Host PIN protects: force skip, remove any queued track, drag-reorder override, master volume cap, toggle guest uploads on/off, and clear/ban a misbehaving guest token.

### Multi-User Request & Sync Sequence

```mermaid
sequenceDiagram
    actor Guest as "Guest (Phone Browser)"
    participant Server as "Dart shelf HTTP / WS"
    participant Queue as "QueueGovernanceEngine"
    participant DB as "SQLite + FTS5"
    participant Audio as "DualDeckBlendoverEngine"
    participant Stage as "Host UI & TV /stage"

    Guest->>Server: "Scan QR -> GET / (Loads <100KB Web UI)"
    Guest->>Server: "GET /api/library/search?q=daft"
    Server->>DB: "FTS5 Query (tracks_fts)"
    DB-->>Server: "Matching Tracks (<10ms)"
    Server-->>Guest: "JSON Search Results"

    alt "Guest Uploads Own Audio File"
        Guest->>Server: "POST /api/upload (Multipart Audio)"
        Server->>Server: "Validate Magic Bytes, Size & Format"
        Server->>DB: "Extract Metadata + Index Track"
    end

    Guest->>Server: "POST /api/queue (trackId, guestToken)"
    Server->>Queue: "Enqueue + Assign Fair Round Index"
    Queue->>DB: "Persist queue_entries"
    Queue-->>Server: "Emit queue_updated"
    Server-->>Guest: "WS Broadcast: Updated Queue"
    Server-->>Stage: "WS Broadcast: Updated Queue & Next-Up"

    Note over Audio,Stage: "Current track hits fadeOutCueMs"
    Audio->>Audio: "Start Deck A -> Deck B Equal-Power Blend"
    Audio-->>Stage: "Emit transition_started + Morph Palette + Crossfade Lyrics"
```

### Guest Upload Safety & Lifecycle
- **Supported Formats:** `.mp3`, `.m4a`, `.aac`, `.flac`, `.ogg`, `.opus`, `.wav`.
- **Validation (`UploadGuard`):** Checks file extension, verifies binary header magic bytes (rejects disguised executables/HTML), enforces configurable max size (default `50 MB`), and enforces free disk space floor.
- **Storage Modes (Host Setting):**
  - *Session Mode (default):* Stored under `<appData>/session_uploads/<sessionId>/` and cleaned up when the host starts a new party session (or kept on prompt).
  - *Permanent Mode:* Moved to `<libraryRoot>/Guest Imports/<guestName>/` and indexed permanently.

---

## 7. Song Texts (Lyrics) & Audio Visualizer Architecture

### Hybrid Lyrics Resolution Pipeline
1. **Priority 1 — Embedded Tags:** Inspect ID3v2 (`SYLT` synced, `USLT` unsynced), MP4 `©lyr`, or FLAC/Vorbis `LYRICS`/`SYNCEDLYRICS`.
2. **Priority 2 — Local Sidecar:** Check `<audio_basename>.lrc` (or `.txt`) in the same directory.
3. **Priority 3 — LRCLIB API Fallback:** If online and enabled in settings, query `https://lrclib.net/api/get` using `(track_name, artist_name, album_name, duration)`. Prefer `syncedLyrics`; fall back to `plainLyrics`.
4. **Local Cache & Source Transparency:** Store resolved payload + format (`lrc` vs `plain` vs `none`) in SQLite `lyrics_cache` keyed by `track_id` (plus TTL for `none` entries so newly added community lyrics can be rechecked later). Display a source badge (**Embedded**, **Local .lrc**, or **Online • LRCLIB**) in the UI.
5. **Online Cover Art Fallback (`ArtworkResolver`):** When a track lacks embedded cover art, query iTunes Search API (600×600) with MusicBrainz/Cover Art Archive fallback and cache the image locally in SQLite + `artwork/`.
6. **Transition Choreography:** During a `4–10s` blendover, Deck A's lyrics gently dim and slide out as its gain drops below `35%`, while Deck B's lyrics fade in smoothly synchronized to Deck B's playback clock (`positionMs`).

### Audio Visualizer & Album-Art Color Morphing
- **Real-Time Audio Data (`AudioFrame`):** Sampled at display refresh (`60 Hz` locally via `flutter_soloud` FFT/waveform):
  - `fft[256]`: Mapped through `SpectrumMapper` (logarithmic frequency spacing + pink-noise treble tilt + dB/log amplitude compression) so bass does not overpower mids and highs.
  - `waveform[256]`: Time-domain normalized PCM samples.
  - `bassEnergy`, `midEnergy`, `highEnergy`, `beatOnset`: Computed per frame using rolling energy variance for snappy beat pulses.
- **Album-Art Color Morphing:** On preload (`T - 15s`), `ColorPaletteExtractor` extracts 3–4 vibrant/accent colors from the incoming track's artwork (cached in `tracks`). During the crossfade (`t: 0.0 -> 1.0`), shader color uniforms linearly interpolate in **OKLab/HSLuv perceptual color space** from `paletteA` to `paletteB` so the room's lighting mood transitions organically with the music.
- **Built-in Visualizer Presets (`VisualizerPreset`):**
  1. **Nebula Pulse (GLSL Shader):** Organic audio-reactive fluid plasma driven by bass beat-onset and album-art colors (high readability behind centered lyrics).
  2. **Spectrum Horizon (GLSL + Canvas):** Symmetrical mirrored frequency bars + glowing waveform ribbon.
  3. **Vinyl / Jukebox Stage:** Spinning/floating album art with subtle reactive halo, VU meter needles, and crisp large-format lyrics.
  4. **Minimal Ambient (Lyrics Focus):** Soft breathing gradient backdrop optimized for bright readability during sing-alongs.
- **TV `/stage` Browser Sync:** Host downsamples the 256-bin FFT into a 24-band `Uint8` array + beat pulse at `~25 Hz` over `/ws/stage`, driving an HTML5 Canvas / WebGL2 shader on any smart TV browser with minimal Wi-Fi overhead (`< 1.5 KB/s`).

---

## 8. Data Model & Persistence (`SQLite` via `Drift` + `FTS5`)

```mermaid
erDiagram
    TRACKS ||--o| TRACK_ANALYSIS : "has audio cues"
    TRACKS ||--o| LYRICS_CACHE : "caches lyrics"
    TRACKS ||--o{ QUEUE_ENTRIES : "scheduled in"
    TRACKS ||--o{ PLAY_HISTORY : "recorded in"
    GUESTS ||--o{ QUEUE_ENTRIES : "requests"
    GUESTS ||--o{ VOTES : "casts"
    QUEUE_ENTRIES ||--o{ VOTES : "receives"

    TRACKS {
        text id PK
        text file_path UK
        text title
        text artist
        text album
        text genre
        int duration_ms
        text artwork_hash
        text palette_json
        text source_type
        int file_mtime
        int added_at
    }

    TRACK_ANALYSIS {
        text track_id PK, FK
        real replay_gain_db
        real integrated_lufs
        int fade_in_cue_ms
        int fade_out_cue_ms
        real estimated_bpm
        int analyzed_at
    }

    LYRICS_CACHE {
        text track_id PK, FK
        text source
        text format
        text content_lrc
        int fetched_at
    }

    GUESTS {
        text id PK
        text display_name
        text token_hash
        int is_banned
        int last_seen_at
    }

    QUEUE_ENTRIES {
        text id PK
        text track_id FK
        text guest_id FK
        int round_index
        int vote_score
        text status
        int created_at
    }

    VOTES {
        text queue_entry_id FK
        text guest_id FK
        int value
        int created_at
    }

    PLAY_HISTORY {
        text id PK
        text track_id FK
        text guest_id
        int started_at
        int finished_at
        int was_skipped
    }
```

- **`tracks_fts` Virtual Table:** SQLite FTS5 index over `(title, artist, album, genre)` kept in sync via Drift triggers/batch updates for `<10ms` instant search on 50,000+ tracks across both local UI and LAN guest phones.

---

## 9. LAN HTTP & WebSocket API Contract (Draft)

All LAN routes are served by the embedded Dart `shelf` server on a configurable port (default `8765`), bound to `0.0.0.0` on the local network.

### HTTP Endpoints
| Method | Path | Access | Purpose |
| :--- | :--- | :--- | :--- |
| `GET` | `/` | Public (LAN) | Serves lightweight Guest Companion Web App (`<100 KB`) |
| `GET` | `/stage` | Public (LAN) | Serves TV/Projector Fullscreen Stage View (incl. live announcement banner) |
| `GET` | `/host` | Public (LAN) | Serves PIN-protected mobile Host Console |
| `GET` | `/api/wifi-qr.svg` | Public (LAN) | Vector SVG QR for optional guest Wi-Fi auto-join (`WIFI:`) |
| `GET` | `/api/host-qr.svg` | Public (LAN) | Vector SVG QR pointing directly to `/host` |
| `GET` | `/api/info` | Public (LAN) | Host name, session ID, upload enabled flag, guest rules |
| `GET` | `/api/library/genres` | Public (LAN) | Case-insensitively grouped genre counts (respects duplicate filter) |
| `GET` | `/api/library/search?q=&genre=&limit=&offset=` | Public (LAN) | FTS5 library search with optional genre filter |
| `GET` | `/api/artwork/:trackId` | Public (LAN) | Cached album cover image (`image/webp` or `jpeg`) |
| `GET` | `/api/queue` | Public (LAN) | Now Playing + ordered upcoming queue + recent history |
| `POST` | `/api/queue` | Guest Token | Enqueue a track (`{ trackId, guestName }`) |
| `POST` | `/api/queue/:entryId/vote` | Guest Token | Toggle upvote (`+1` / `0`) |
| `POST` | `/api/upload` | Guest Token | Audio upload (validated by `UploadGuard`) |
| `POST` | `/api/host/auth` | Host PIN | Exchange PIN for random bearer token (invalidated on PIN change) |
| `GET` | `/api/host/state` | Host Bearer | Full host playback, queue, volume ceiling, announcement & settings snapshot |
| `POST` | `/api/host/playback` | Host Bearer | `play_pause`, `skip`, `duck`, `volume`, `max_volume` |
| `DELETE` | `/api/host/queue/:entryId` | Host Bearer | Remove entry from queue |
| `POST` | `/api/host/queue/:entryId/move` | Host Bearer | Reorder entry (`up`, `down`, `top`) |
| `POST` | `/api/host/settings` | Host Bearer | Toggle Auto-DJ, uploads, and preferred Auto-DJ genre |
| `POST` | `/api/host/announce` | Host Bearer | Show live banner announcement on `/stage` (optional auto-duck) |
| `DELETE` | `/api/host/announce` | Host Bearer | Clear active `/stage` announcement immediately |

### WebSocket Channels
- **`/ws/guest`:** Emits `state_sync`, `queue_updated`, `track_changed`, `transition_started`, and `upload_indexed`.
- **`/ws/stage`:** Emits `state_sync`, `lyrics_sync` (active/next line + deck clock), `palette_morph`, and `fft_frame` (~25 Hz compact binary/JSON 24-band spectrum + beat pulse).
- **`/ws/remote`:** Full state stream for Flutter Thin Remote tablets (includes library sync notifications, host settings, and playback telemetry).

---

## 10. Proposed Repository Structure & Phased Roadmap

### Planned Directory Layout
```text
guidosJukebox/
├── app/                         # Flutter cross-platform app (Win / macOS / Android)
│   ├── lib/
│   │   ├── core/                # Models, JukeboxSessionPort, config, logging
│   │   ├── audio/               # flutter_soloud adapter, DualDeckBlendover, Analyzer
│   │   ├── domain/              # QueueGovernance, AutoDJ, LyricsResolver, Palette
│   │   ├── data/                # Drift SQLite schema, FTS5 queries, LRCLIB client
│   │   ├── server/              # Dart shelf HTTP/WS server, UploadGuard, mDNS
│   │   └── ui/                  # Split Kiosk, Stage, Shaders (.frag), PIN Admin, Remote
│   ├── shaders/                 # Impeller GLSL fragment shaders
│   └── assets/web/              # Built static Guest UI & Stage TV bundles
├── web/
│   ├── guest/                   # Lightweight Guest Companion web app (TS/HTML/CSS)
│   └── stage/                   # TV/Projector Stage browser display (Canvas/WebGL2)
├── assets/
│   └── branding/                # App icons (dark/light/mono SVGs) + theme-tokens.json
└── docs/
    ├── ARCHITECTURE.md          # This living specification
    ├── architecture-visualizer.html # Interactive architecture explorer
    └── brand-and-themes.html    # App icon & 6-scheme dark/bright theme studio
```

### Phased Implementation Roadmap
- **Milestone 1 — Core Foundation:** Flutter project scaffold (Win/macOS/Android), Drift + FTS5 database, recursive local folder scanner + tag/artwork extractor, and basic `flutter_soloud` playback.
- **Milestone 2 — Dual-Deck Blendover & Lyrics:** Background loudness/outro analyzer, `DualDeckBlendoverEngine` (equal-power + dynamic `fadeOutCueMs` + optional EQ sweep), and the Hybrid Lyrics Resolver (`Embedded -> .lrc -> LRCLIB -> Cache`).
- **Milestone 3 — Visuals & Jukebox UI:** Impeller GLSL shader presets, 256-bin FFT + beat-onset extractor, album-art color morphing, Jukebox Split View, and Fullscreen Stage View.
- **Milestone 4 — Collaborative LAN Mode:** Embedded Dart `shelf` HTTP/WS server, QR Code join overlay, `<100 KB` Guest Companion Web UI, Fair Round-Robin + Upvotes + Auto-DJ, Host PIN admin, and sandboxed Guest Uploads.
- **Milestone 5 — Multi-Device Polish:** mDNS (`bonsoir`) Host/Remote pairing for Android tablets, Android Host Foreground Service + WakeLock, and TV `/stage` WebSocket view.

---

## 11. Maintaining This Living Document

To keep architecture docs trustworthy rather than stale:
1. **Update ADRs on Change:** Any structural decision change (e.g., adding a `BeatMatchedStrategy` in Milestone 6 or adjusting DB tables) gets a new `ADR-0XX` row or an updated status (`Superseded by ADR-0XX`) in Section 2.
2. **Keep Diagrams Coupled to Code:** Whenever API endpoints, database tables, or module boundaries change, update the corresponding Mermaid block in this file AND the matching data model in [docs/architecture-visualizer.html](./architecture-visualizer.html) within the same commit.
3. **Version Header:** Bump the document version note at the top of this file at each completed milestone.
