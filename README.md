# Guido's Jukebox

A cross-platform, local-first collaborative jukebox that plays music from a dynamic shared playlist, featuring a walk-up & QR-code guest UI where anyone can queue or upload tracks, an audio-reactive GPU visualizer, synchronized song lyrics, and smart dynamic blendovers between songs.

**Target platforms:** Windows, macOS, and Android tablets (Host or Thin Remote), plus zero-install browser views for guest phones and TV `/stage` displays.

> **Status:** Specification & Architecture Design Baseline Complete (ready for Milestone 1 implementation).

---

## Architecture Overview

- **Native App & UI:** **Flutter (Dart)** with Impeller GPU (`FragmentProgram` GLSL shaders) across Windows, macOS, and Android tablets.
- **Audio Engine & DSP:** **`flutter_soloud`** (C++ SoLoud FFI) providing dual-deck (`Deck A` / `Deck B`) equal-power crossfades, ReplayGain/LUFS loudness normalization, dynamic RMS outro detection, optional subtle EQ sweeps, and real-time 256-bin FFT + waveform analysis.
- **Embedded LAN Server & Discovery:** Dart **`shelf`** HTTP/WebSocket server + **`bonsoir`** mDNS auto-discovery + QR code join links serving a lightweight (`<100 KB`) Guest Companion web app and a `/stage` TV visualizer view.
- **Playlist Governance:** Fair Round-Robin per guest, upvote priority, duplicate cooldowns, Auto-DJ fallback, sandboxed guest audio uploads, and Host PIN controls.
- **Persistence & Lyrics:** Local **SQLite (`Drift` + `FTS5`)** for instant library search, audio cues, and cached lyrics (`Embedded tags -> local .lrc -> LRCLIB API fallback`).

## Living Architecture Documentation

- **[Architecture & Technical Specification (`docs/ARCHITECTURE.md`)](./docs/ARCHITECTURE.md)** — Full design baseline, ADRs (`ADR-001` – `ADR-012`), Mermaid diagrams, SQLite schema, LAN API contract, and phased roadmap.
- **[Interactive Architecture Explorer (`docs/architecture-visualizer.html`)](./docs/architecture-visualizer.html)** — Self-contained offline HTML visualizer with interactive system topology modes, live dual-deck blendover/FFT simulator, fair-queue simulator, and filterable ADR cards.
- **[Brand Identity & Theme Studio (`docs/brand-and-themes.html`)](./docs/brand-and-themes.html)** — Precision turntable app icon suite (`assets/branding/app-icon-*.svg`) and 6 interactive Dark & Bright color schemes ([`assets/branding/theme-tokens.json`](./assets/branding/theme-tokens.json)).

> **Living-Doc Convention:** Whenever architectural decisions, APIs, schemas, or subsystem boundaries evolve, update `docs/ARCHITECTURE.md` and `docs/architecture-visualizer.html` in the same commit.
