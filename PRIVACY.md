# Privacy Policy — Guido's Jukebox

**Last updated:** December 26, 2026

Guido's Jukebox is a **local-first** desktop music jukebox designed for privacy. The developer does **not** operate any cloud backend, does **not** require user accounts, and does **not** collect telemetry, analytics, crash reports, advertising identifiers, or personal data.

## Data Processed Locally on Your Device

- **Local Music Library & App Data:** The app reads audio files and embedded metadata strictly from folders you explicitly select. Your library index, cached waveforms, cached lyrics, play history, queue state, and preferences are stored locally in an SQLite database on your device.
- **Local Network (LAN) Server:** While running, Guido's Jukebox starts an embedded HTTP/WebSocket server on your local network (default port `8765`) so guests can open the Guest Remote (`/`), TV Stage View (`/stage`), and PIN-protected Host Console (`/host`) in a browser. Guest display names, votes, reactions, song dedications, and optional guest audio/photo uploads stay strictly on your host PC.
- **Host PIN & Optional Wi-Fi QR Settings:** The Host PIN is stored locally as a salted SHA-256 hash. If you choose to configure an optional guest Wi-Fi QR code, that configuration is stored locally on your device so it can be displayed or printed for your guests.

## Optional External Requests

You can run Guido's Jukebox entirely offline. When optional online features are enabled and triggered:

- **Cover Art & Synchronized Lyrics Lookups:** Track metadata (artist, title, album) is sent directly from your device to public music metadata services — **Apple iTunes Search API**, **Deezer API**, **TheAudioDB**, **MusicBrainz / Cover Art Archive**, and **LRCLIB** — solely to retrieve album artwork and `.lrc` synchronized lyrics.
- **Optional Wish List (`yt-dlp`):** Only if the host explicitly installs `yt-dlp` and invokes a Wish List search or download request, that request goes directly from the host PC to YouTube.

Each third-party service handles requests according to its own privacy policy.

## Data Sharing & Retention

Because Guido's Jukebox stores all data locally on your device, you remain in full control of your data. You can inspect, purge, or remove folders and cached data inside the app's **Database Maintenance** screen or by deleting the app's local data directory.

## Contact

For questions or privacy concerns, please open an issue at:
https://github.com/guidooswald/guidosJukebox/issues
