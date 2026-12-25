# Guido's Jukebox — Security & Vulnerability Audit Report

**Assessment Date:** 2026-12-25  
**Version Audited:** `v0.1.0+35` (`main`) — **Remediated in `v0.1.0+36` (`security/hardening` branch)**  
**Audit Type:** Static source review & architecture threat-model assessment (defensive only)

---

## 1. Scope & Threat Model

### Components Reviewed
- Embedded LAN HTTP & WebSocket server ([lan_server.dart](../app/lib/server/lan_server.dart))
- Embedded Guest (`/`), Stage (`/stage`), and Host (`/host`) web UIs ([embedded_web_pages.dart](../app/lib/server/embedded_web_pages.dart))
- Orchestrator, PIN storage, Wi-Fi QR config & settings ([dual_deck_orchestrator.dart](../app/lib/audio/dual_deck_orchestrator.dart))
- External subprocess integrations: `yt-dlp` ([wishlist_fetcher.dart](../app/lib/domain/wishlist_fetcher.dart)) and `ffmpeg` ([karaoke_processor.dart](../app/lib/audio/karaoke_processor.dart))
- SQLite persistence layer ([jukebox_database.dart](../app/lib/data/jukebox_database.dart))
- Online metadata & artwork downloaders ([artwork_resolver.dart](../app/lib/domain/artwork_resolver.dart), [lyrics_resolver.dart](../app/lib/domain/lyrics_resolver.dart))
- QR & printable poster generator ([qr_svg_builder.dart](../app/lib/core/qr_svg_builder.dart))
- Windows native runner & method channel ([flutter_window.cpp](../app/windows/runner/flutter_window.cpp), [window_controls.dart](../app/lib/ui/core/window_controls.dart))
- Party curation & CSV/M3U export models ([party_curation.dart](../app/lib/core/models/party_curation.dart))

### Trust Boundaries & Assumptions
- **Primary scenario:** Home/birthday party on a private LAN Wi-Fi network (20–60 trusted friends), Kiosk PC running Windows 11 wired to speakers, TV running `/stage`, guests on phones via QR code, host controlling via `/host`.
- **Trust boundaries:**
  1. **Host PC (Trusted):** Local desktop user running the Kiosk app.
  2. **LAN Wi-Fi Guests (Semi-trusted):** Should be able to search, queue, vote, react, and optionally upload audio/photos within crowd-governance limits, without bypassing Host PIN or reading host secrets/paths.
  3. **Untrusted LAN Devices:** Any device on a shared/public Wi-Fi network that can reach TCP port `8765`.
  4. **Third-Party APIs & Subprocesses (Untrusted output):** iTunes, Deezer, TheAudioDB, MusicBrainz, Cover Art Archive, LRCLIB, YouTube/`yt-dlp`.

---

## 2. Executive Summary

| Severity | Count | Key Themes |
| --- | :---: | --- |
| **Critical** | 0 | No SQL injection, shell-injection, or direct RCE paths found. |
| **High** | 2 | Unrate-limited plaintext Host PIN auth; `yt-dlp` arbitrary URL / SSRF & auto-fetch DoS exposure. |
| **Medium** | 4 | Wildcard CORS + cleartext HTTP; unauthenticated Wi-Fi password & local path disclosure; unbounded body/upload/WS DoS; client-spoofable `guestId`. |
| **Low** | 3 | Missing HTTP security headers / inline `onclick` / `localStorage` token; unapproved photo direct URL access; CSV formula injection & online cover magic-byte validation. |
| **Positive Controls** | 5 | Parameterized SQLite queries, strict upload magic-byte checks, shell-free `Process.run` arg arrays, Win32 URL allowlist, HTML/Wi-Fi escaping. |

**Overall Posture:** Solid baseline for a **trusted private home-party LAN**, with two High-severity hardening items recommended before running on larger or untrusted/shared networks.

---

## 3. Detailed Findings

### High Severity

#### H-01 — Host PIN Storage, Comparison, Rate Limiting & Token Expiry
- **Locations:**
  - `app/lib/server/lan_server.dart` lines `49`, `60-79`, `594-608`
  - `app/lib/audio/dual_deck_orchestrator.dart` lines `259-260`, `2237-2262`
- **Issue:**
  - `POST /api/host/auth` has **no brute-force rate limiting or lockout**, allowing a LAN attacker to exhaust a typical 4–6 digit PIN in seconds.
  - `host_pin` is stored in **plaintext** in SQLite (`app_settings` table) and compared using standard string equality (`candidate == _hostPinCode`), which is not constant-time.
  - Issued 256-bit Bearer tokens (`_hostTokens`) **never expire** until the app restarts or the PIN is changed, and are never explicitly revoked on Lock.
- **Impact:** Unauthorized takeover of host playback, volume ceiling, queue, moderation, announcements, soundboard, and session exports on the LAN.
- **Recommended Remediation:**
  1. Hash `host_pin` with a salted PBKDF2/Argon2/scrypt digest (or salted SHA-256 minimum for low-entropy PINs with strong throttling) before persisting to `app_settings`.
  2. Use a constant-time byte comparison helper for PIN verification.
  3. Add per-IP exponential backoff / lockout on `POST /api/host/auth` (e.g., max 5 failed attempts per minute, temporary 60s lockout).
  4. Add TTL expiry (e.g., 12 hours) to `_hostTokens` and expose `POST /api/host/logout` to revoke the token immediately when clicking **Lock**.

#### H-02 — `yt-dlp` Arbitrary URL / SSRF Exposure & Unthrottled Auto-Fetch
- **Locations:**
  - `app/lib/domain/wishlist_fetcher.dart` lines `111-121`, `206-226`
  - `app/lib/server/lan_server.dart` lines `494-510`, `790-835`
- **Issue:**
  - Both `searchCandidates()` and `fetchAudio()` accept any string starting with `http://` or `https://` directly as the target URL passed to `yt-dlp`, without restricting to expected music/video hosts or blocking loopback/RFC1918/link-local addresses.
  - Neither call includes a `--` option-terminator immediately before `target`, so a query beginning with `-` (e.g., crafted guest request) could be interpreted as a `yt-dlp` CLI flag.
  - When `wishlistAutoFetch` is enabled, guest `POST /api/wishlist` requests immediately spawn `yt-dlp` subprocesses with no global concurrency cap or per-guest rate limit.
- **Impact:** Potential SSRF / local-network probing via `yt-dlp`, unexpected `yt-dlp` CLI option injection from leading-dash queries, or CPU/disk/bandwidth exhaustion on the host PC.
- **Recommended Remediation:**
  1. Always insert `'--'` before `target` in both `searchCandidates()` and `fetchAudio()`.
  2. Restrict `isUrl` handling strictly to `https://` URLs on explicit allowlisted hosts (e.g., `youtube.com`, `www.youtube.com`, `youtu.be`, `music.youtube.com`), and disable direct URL pass-through from unauthenticated guest `POST /api/wishlist` requests (search terms only).
  3. Add a bounded download queue (max 1–2 concurrent `yt-dlp` jobs), per-guest cooldown, and explicit `--max-filesize` cap.

---

### Medium Severity

#### M-01 — Wildcard CORS & Cleartext HTTP on LAN
- **Locations:**
  - `app/lib/server/lan_server.dart` lines `97-105`, `1335-1344`
- **Issue:**
  - `_corsMiddleware()` sends `Access-Control-Allow-Origin: *` on **every** response, including `/api/host/*`, `/api/wifi-qr.svg`, and `/print-qr`.
  - All LAN HTTP and WebSocket traffic (`/` , `/host`, `/stage`, Bearer tokens, PIN submissions) runs over **cleartext HTTP** on `0.0.0.0:8765`.
- **Impact:** Any website visited by a guest or host browser on the same LAN can make cross-origin requests to `http://<lan-ip>:8765/...` (and passive Wi-Fi observers on open/shared networks can sniff host PINs or Bearer tokens).
- **Recommended Remediation:**
  1. Remove `Access-Control-Allow-Origin: *` (the embedded web UIs are served same-origin and do not need cross-origin access), or restrict CORS strictly to the server's own origin.
  2. Document clearly in the Host UI that `/host` should only be used on password-protected WPA2/WPA3 home networks (never open guest Wi-Fi), and optionally support self-signed HTTPS for future remote deployments.

#### M-02 — Unauthenticated Disclosure of Wi-Fi Password & Host Filesystem Paths
- **Locations:**
  - `app/lib/server/lan_server.dart` lines `204-232`, `258-274`, `341-345`
  - `app/lib/core/models/party_curation.dart` line `183`
  - `app/lib/audio/dual_deck_orchestrator.dart` lines `268`, `1106`
- **Issue:**
  - `GET /api/wifi-qr.svg` and `GET /print-qr` return the configured Wi-Fi SSID and plaintext password inside the SVG/HTML with no authentication (intentional for easy printing/TV display, but readable by anyone who can reach port `8765`).
  - `wifi_password` is persisted in **plaintext** in SQLite (`app_settings`).
  - `GET /api/history` serializes `SessionHistoryEntry.toJson()`, which includes the host PC's full `filePath` (e.g., `C:\Users\<username>\Music\...`).
  - `GET /api/library/browse?by=folder` exposes absolute host directory paths to guests.
- **Impact:** Information disclosure of Windows usernames, local directory layout, and home Wi-Fi credentials.
- **Recommended Remediation:**
  1. Omit `filePath` from the public `GET /api/history` payload (keep it only in host-authenticated `/api/host/history` and exports).
  2. Map browseable folders in `GET /api/library/browse?by=folder` to opaque IDs or relative folder display names rather than exposing raw absolute paths.
  3. Warn hosts to use a separate **Guest Wi-Fi network** (or keep Wi-Fi QR blank) if they do not want the main Wi-Fi password exposed over the LAN, and protect `/print-qr` with Host PIN auth if desired.

#### M-03 — Resource Exhaustion (Unbounded JSON Bodies, RAM Uploads, WebSockets & In-Memory Maps)
- **Locations:**
  - `app/lib/server/lan_server.dart` lines `42-48`, `352`, `470`, `495`, `523`, `556`, `572`, `601`, `621`, `682`, `691`, `752`, `791`, `895`, `945-1095`
- **Issue:**
  - Multiple `POST` handlers call `jsonDecode(await req.readAsString())` without a request body size limit or malformed-JSON `try/catch` (returning unhandled 500s or allocating excessive RAM on huge payloads).
  - `_handleUpload` (50 MB) and `_handlePhotoUpload` (10 MB) buffer the entire upload in memory (`BytesBuilder`) with no global disk quota, concurrent upload cap, or per-IP rate limit.
  - `_guestSockets` and `_stageSockets` accept unlimited concurrent WebSocket connections.
  - `_lastReactionByGuestMs` grows monotonically for every distinct `guestId` sent to `POST /api/reactions`.
- **Impact:** A malicious or buggy LAN client can degrade playback audio, exhaust disk space or RAM, or crash request handlers with malformed JSON.
- **Recommended Remediation:**
  1. Add a shared `_readJsonObject(Request req, {int maxBytes = 64 * 1024})` helper that enforces a body limit and returns HTTP `400` / `413` on invalid or oversized payloads.
  2. Stream uploads directly to temp files on disk, enforce a session disk quota (e.g., max 1 GB audio / 250 MB photos), and rate-limit uploads per remote IP.
  3. Cap `_guestSockets` (e.g., 150) and `_stageSockets` (e.g., 20), and prune expired entries from `_lastReactionByGuestMs` periodically.

#### M-04 — Client-Controlled `guestId` Allows Crowd-Governance Bypass
- **Locations:**
  - `app/lib/server/lan_server.dart` lines `354`, `471`, `497`, `525`, `557`, `573`
- **Issue:**
  - Every guest endpoint trusts client-supplied `guestId` (stored in browser `localStorage`) with no server-issued session binding.
- **Impact:** A mischievous guest can spoof random `guestId` values to bypass per-guest queue caps, upvote their own tracks, cast multiple Vote-to-Skip votes, bypass the 2-second reaction cooldown, or remove/rename another guest's queued songs.
- **Recommended Remediation:**
  - For trusted friend parties this is low practical risk; for stricter environments, issue an `HttpOnly; SameSite=Strict` signed session cookie per device on first visit (optionally supplemented by per-IP soft limits for Vote-to-Skip and reactions).

---

### Low Severity

#### L-01 — Missing Browser Security Headers, Inline `onclick` Interpolation & `localStorage` Token
- **Locations:**
  - `app/lib/server/embedded_web_pages.dart` lines `741`, `1063`, `2415`
  - `app/lib/server/lan_server.dart` lines `161-185`, `1335-1344`
- **Issue:**
  - Responses omit `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`, and `Content-Security-Policy`.
  - `guestHtml` interpolates IDs inside inline `onclick="vote('${e.id}')"` and `onclick="enqueue('${t.id}')"` attributes (currently safe only for alphanumeric/UUID IDs, brittle if IDs ever contain quotes).
  - `hostHtml` persists the Host Bearer token in `localStorage` instead of an `HttpOnly; SameSite=Strict` cookie.
- **Recommended Remediation:**
  - Add standard security headers (`nosniff`, `DENY`, `no-referrer`, restrictive CSP) in `_corsMiddleware()` / response middleware.
  - Replace remaining inline `onclick` attributes with `data-*` delegated event listeners (matching the existing `hostHtml` pattern).
  - Consider migrating `/host` auth tokens to `HttpOnly; SameSite=Strict` cookies.

#### L-02 — Unauthenticated Read Access to Unapproved Photos
- **Locations:**
  - `app/lib/server/lan_server.dart` lines `396-412`
- **Issue:**
  - `GET /api/photos/:id/image` serves any photo ID from SQLite without checking `photo.approved` or Host authorization (so `hostHtml` can preview pending photos using `<img>` tags without headers).
- **Impact:** Low — photo IDs are generated with timestamp + random suffix, so guessing is unlikely, but unapproved images are technically readable if their ID is known/leaked.
- **Recommended Remediation:**
  - Require host authentication for unapproved photos (e.g., via `/api/host/photos/:id/image` with `HttpOnly` cookie or `fetch` blob URLs).

#### L-03 — CSV Formula Injection & Online Cover Art Magic-Byte Validation
- **Locations:**
  - `app/lib/core/models/party_curation.dart` lines `293-325`
  - `app/lib/domain/artwork_resolver.dart` lines `1185-1204`
- **Issue:**
  - `PartyRecapStats.toCsv()` escapes RFC-4180 quotes/commas/newlines, but does not neutralize spreadsheet formula prefixes (`=`, `+`, `-`, `@`, `\t`, `\r`) in untrusted track metadata or guest names.
  - `_downloadAndSave()` checks response status and minimum length (`>= 500` bytes) and trusts `content-type` for `.jpg`/`.png`, without verifying image magic bytes before writing to cache.
- **Recommended Remediation:**
  - Prefix CSV cells starting with `=`, `+`, `-`, `@`, `\t`, or `\r` with a leading single quote (`'`) in `_csvCell()`.
  - Validate JPEG/PNG magic bytes in `_downloadAndSave()` before persisting downloaded covers.

---

## 4. Verified Positive Controls

1. **Parameterized SQLite Queries:** User-controlled values in `jukebox_database.dart` (search text, guest names, track IDs, exclusion rules, wish list items, photos) use bound `?` parameters, preventing classic SQL injection.
2. **Audio & Photo Upload Validation:** Uploads validate allowlisted file extensions, sanitize filenames with `RegExp(r'[^a-zA-Z0-9._ -]')`, enforce byte limits (50 MB audio / 10 MB photo), and verify real file **magic bytes** (`AudioFileValidator.hasValidAudioBytes` and `_hasValidImageMagicBytes`).
3. **Shell-Free Subprocess Invocation:** Both `WishListFetcher` and `KaraokeProcessor` invoke `Process.run(exe, argsList)` using explicit argument arrays (no `cmd.exe` / shell interpolation).
4. **Windows Native Method Channel Safety:** `flutter_window.cpp` restricts `openUrl` strictly to `http://` and `https://` prefixes, validates buffer dimensions (`width * height * 4 == rgba.size()`) in `copyImageToClipboard`, and uses `ILCreateFromPathW` + `SHOpenFolderAndSelectItems` for `revealInExplorer`.
5. **Output Escaping & Metadata Hygiene:** All guest/host dynamic text uses `esc(...)` in web UIs, `buildPrintableQrHtml()` escapes HTML fields, `buildWifiQrPayload()` escapes `\`, `;`, `,`, and `:`, and `Track.toJson()` intentionally omits `filePath`.

---

## 5. Prioritized Remediation Checklist (`v0.1.0+36` Status)

- [x] **H-01 (Remediated in `v0.1.0+36`):** Salted iterated SHA-256 PIN hashing (`v1:<salt>:<digest>`) with transparent legacy plaintext migration, constant-time compare, per-IP brute-force lockout (5 failures/min → 60s `429` + `Retry-After`), 12-hour Bearer token TTL (capped at 64), and `POST /api/host/logout` revocation wired to **Lock**.
- [x] **H-02 (Remediated in `v0.1.0+36`):** Strict `https://` YouTube host allowlist in `WishListFetcher`, `--` option delimiter before target, `--max-filesize 50M`, guest URL rejection in `submitWishListRequest()`, per-guest active cap (5) & 15s cooldown, and max 2 concurrent `yt-dlp` fetches.
- [x] **M-01 (Remediated for CORS in `v0.1.0+36`):** Removed wildcard `Access-Control-Allow-Origin: *`; origins are echoed only when strictly matching the server's own LAN/localhost origin. *(Cleartext HTTP remains intentional for zero-cert LAN QR access; operate on WPA2/WPA3 Wi-Fi.)*
- [x] **M-02 (Remediated for Path Leaks in `v0.1.0+36`):** Removed `filePath` from public `GET /api/history` and replaced raw absolute folder paths in `GET /api/library/browse?by=folder` with opaque `f_<12hex>` tokens resolved server-side. *(Wi-Fi QR endpoints remain readable on LAN by design for guest joining/printing — use a guest Wi-Fi SSID if needed.)*
- [x] **M-03 (Remediated in `v0.1.0+36`):** Added bounded `_readJsonObject` (64 KB max, clean `400`/`413`), streaming disk-backed uploads with per-IP rate limits (5/min), concurrency cap (3), and storage quotas (1 GB audio / 250 MB photos), WebSocket caps (150 guest / 20 stage), and per-IP + pruned reaction rate limiting.
- [~] **M-04 (Partially mitigated by design):** Client-supplied `guestId` remains for zero-friction QR joining on trusted friend LANs, supplemented by server-side per-IP reaction/upload/auth rate limiting.
- [x] **L-01 (Remediated in `v0.1.0+36`):** Added `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`, and HTML `Content-Security-Policy`; replaced all inline `onclick=` attributes in `guestHtml` with delegated event listeners.
- [x] **L-02 (Remediated in `v0.1.0+36`):** Public `GET /api/photos/:id/image` now returns `403` for unapproved photos; `hostHtml` fetches pending previews via authenticated `GET /api/host/photos/:id/image` blob URLs.
- [x] **L-03 (Remediated in `v0.1.0+36`):** Neutralized CSV formula injection prefixes (`=`, `+`, `-`, `@`, `\t`, `\r`) in `PartyRecapStats.toCsv()` and added JPEG/PNG/WebP magic-byte verification to online cover downloads.

### Party Host Operational Checklist
- Run on a **WPA2/WPA3 password-protected Wi-Fi** network (never open public Wi-Fi).
- Enable a **6-digit Host PIN** if using `/host` remote control.
- Leave **Require Host Approval for Guest Uploads** ON for larger gatherings.
- Leave **Auto-Fetch Wish List (`yt-dlp`)** OFF unless you specifically want automatic downloads.
- Keep **Safe Master Volume Ceiling** set appropriately for your speakers.
