# Guido's Jukebox — Party-Ready Roadmap

> **Target Scenario:** House & birthday parties (20–60 trusted friends)  
> **Primary Room Setup:** Laptop/PC wired to speakers + separate TV/projector showing `/stage`, guests joining on phones via QR code, host mingling with phone.  
> **Architecture Reference:** [docs/ARCHITECTURE.md](./ARCHITECTURE.md)

This roadmap captures all decisions from the `/grill-me` party-readiness review and breaks implementation into 4 focused phases.

---

## Phase 1 — Party Survival, Reliability & `/host` Phone Remote *(Implemented in `v0.1.0+28`)*

Goal: 6+ hours of worry-free party uptime and effortless host control from a phone while mingling.

- **Windows Keep-Awake & Close Guard**
  - Native `SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED)` enabled automatically while music plays and released on pause/exit/destroy.
  - Confirmation dialog when clicking window Close (`X`) while audio is actively playing (defaults to **Keep Playing**).
- **SQLite Queue & Session Persistence**
  - Persist all waiting queue entries (`session_queue` table) and active track/position across app restarts or crashes.
  - Restores safely **paused** at the saved position so audio never blasts unexpectedly on boot; pressing Play resumes seamlessly.
- **Audio Output Device Selector & Reconnect**
  - List available playback devices via `flutter_soloud` (`listPlaybackDevices`) in Host Settings, switch live (`changeDevice`), and offer a 1-tap Refresh / Reconnect button if a USB DAC, Bluetooth speaker, or HDMI output hiccups.
- **Safe Master Volume Ceiling, Smooth Pause & Speech Ducking**
  - Configurable volume ceiling (`30%`–`100%`) so nobody accidentally blows the speakers.
  - Smooth fade-out/in (~200 ms) on Play/Pause instead of hard clicks/cuts.
  - 1-tap **Speech Duck** (`15%` smooth ramp over ~320 ms) available on both Kiosk transport bar and `/host` phone remote.
- **Wi-Fi Join QR Code & LAN Reachability Check**
  - Optional SSID/password/security (`WPA` or open) in Host Settings generates a standard `WIFI:` QR code displayed alongside the Jukebox QR in both the Join Dialog and `/print-qr` poster.
  - Live LAN reachability probe chip inside the Join Dialog with a Windows Defender Firewall tip if unreachable.
- **PIN-Protected `/host` Phone Remote & Live TV `/stage` Announcements**
  - Dedicated `/host` mobile web console gated by the Host PIN (signed random bearer token invalidated immediately if PIN changes; **Show Host QR** in Settings).
  - Controls: Play/Pause, Blend Skip, Speech Duck, Volume + Max Ceiling, Queue Reorder (`↑`, `↓`, `Top`) & Remove, Quick Settings (Auto-DJ, Genre, Guest Uploads).
  - Send live banner announcements (with presets and optional auto-ducking) directly to TV `/stage` screens.

---

## Phase 2 — Library Curation, Auto-DJ Moods & Crowd Governance *(Implemented in `v0.1.0+29` + Wi-Fi QR in Stage View)*

Goal: Keep a 77,639-track library tightly curated for the vibe of the night with fair crowd moderation.

- **Party Mood / Auto-DJ Profiles**
  - Define named profiles (e.g., *Warm-up*, *Dance*, *Late Night*) combining multiple genres, folders, or saved playlists.
  - Switch moods live from Kiosk Settings or `/host` phone remote.
- **"Do Not Play" Exclusion Rules**
  - Exclude specific tracks, genres (e.g., *Christmas*, *Spoken*, *Kids*), or folders from Auto-DJ and/or guest search.
- **Max Track Duration Guard**
  - Configurable duration limit (e.g., block tracks `> 8 min` mixes for guests and Auto-DJ unless the host overrides).
- **Crowd Queue Moderation**
  - Per-guest active queue cap (e.g., max 3–5 queued songs per guest simultaneously).
  - Configurable Crowd **Vote-to-Skip** threshold (N distinct guests to trigger a blend skip).
  - Let guests remove/cancel their own queued songs (except the locked `#1` next song).
  - Optional 1-tap toggle: **Require Host Approval** for guest audio/photo uploads (defaults to auto-approve for trusted friend groups).
- **Party Session History & Export**
  - View the night's played track log with guest requester attribution.
  - Export session playlist to M3U/CSV and show a **Party Recap** summary (top requesters, most-upvoted tracks, genre breakdown).

---

## Phase 3 — Hybrid Song Wish List & Audio Polish *(Implemented in `v0.1.0+30` + Larger Configurable Announcements & 25% Wider Settings)*

Goal: Handle songs missing from the local library natively inside SoLoud and refine club-grade audio consistency.

- **Hybrid Missing-Song Wish List (`yt-dlp` + `ffmpeg`)**
  - When a search yields no local matches, guests submit a request to the Wish List.
  - Host reviews and approves on `/host` (or enables optional auto-fetch with duration cap).
  - Local `yt-dlp` + `ffmpeg` downloads into a temporary session folder so the song runs natively through SoLoud with full dual-deck crossfade, waveform timeline, and synced lyrics.
- **Per-Track EBU R128 Loudness Normalization**
  - Measure integrated loudness (LUFS) during background track analysis and apply ReplayGain-style trim alongside the existing master compressor/limiter.
- **Lightweight Karaoke Vocal Reduction**
  - Deck-level L−R phase-cancellation (center-cut) toggle for spontaneous sing-along moments with zero heavy pre-processing.

---

## Phase 4 — Guest Delight & Stage Entertainment *(Implemented in `v0.1.0+32`)*

Goal: Elevate the guest phone experience and TV Stage View while preserving the clean industrial Hi-Fi aesthetic.

- **Queue Transparency & History**
  - Estimated wait times (`~12 min`) on queued songs in the Guest Web UI.
  - "Recently Played" tab/section for guests to see what just played.
- **Guest Discovery Shortcuts**
  - Quick chips in Guest Web UI: *Surprise Me*, *Recently Added*, and browsing by Artist / Album / Folder.
- **Song Dedications & Live Reactions**
  - Optional short dedication note when queueing a song (displayed cleanly on `/stage` as the track starts).
  - Subtle, rate-limited live emoji reactions floating softly across `/stage`.
- **Party Photo Wall & Soundboard**
  - Guests can upload party photos to display gently between or behind lyrics on `/stage` (auto-approve by default, governed by the host approval toggle).
  - Optional compact soundboard jingles triggered from `/host` for speeches/toasts.
