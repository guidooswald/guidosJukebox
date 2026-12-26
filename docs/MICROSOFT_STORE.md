# Microsoft Store Packaging (MSIX)

Guido's Jukebox ships to the Microsoft Store as an **unsigned x64 MSIX** package built with the Windows 10/11 SDK (`makepri.exe` + `makeappx.exe`). Microsoft Partner Center signs the package automatically during ingestion.

## Partner Center Product Identity

| Field | Value |
| --- | --- |
| **Display Name** | `Guido's Jukebox` |
| **Identity Name** | `guidooswald.GuidosJukebox` |
| **Publisher** | `CN=4B938E11-DD71-4D17-BB73-B7B777963388` |
| **Publisher Display Name** | `guidooswald` |
| **Package Family Name (PFN)** | `guidooswald.GuidosJukebox_dn6k6q18p8x6c` |
| **Store ID** | `9NXKLCZSTP4L` |

## Build the Store `.msix`

From the repository root (PowerShell):

```powershell
# Full build (parallel Flutter Windows Release + resources.pri + unsigned .msix)
.\scripts\build-msix.ps1

# Reuse an existing Release build in app\build\windows\x64\runner\Release
.\scripts\build-msix.ps1 -SkipFlutterBuild

# Override MSIX version explicitly (4th segment must be 0)
.\scripts\build-msix.ps1 -MsixVersion 0.2.0.0
```

Output path:

```text
app\build\msix\GuidosJukebox_<version>_x64_store.msix
```

The script automatically maps `app/pubspec.yaml` (`version: A.B.C+D`) to a Store-valid 4-part version ending in `.0` (`0.1.0+38` → `0.1.38.0`), updates `app/windows/msix/Package.appxmanifest`, builds `resources.pri`, and packs the unsigned `.msix`.

### Regenerating Visual Assets

All Store logo/tile/splash PNGs in `app/windows/msix/Assets/` are generated from `assets/branding/app-icon-dark.svg`:

```powershell
python .\scripts\generate-msix-assets.py
```

## Uploading to Microsoft Partner Center

1. Open your app (`Guido's Jukebox`, Store ID `9NXKLCZSTP4L`) in **Microsoft Partner Center**.
2. Start or open a submission → **Packages**.
3. Upload `app\build\msix\GuidosJukebox_<version>_x64_store.msix`.
4. Confirm Partner Center detects **x64** and **Unsigned Store ingestion** (Partner Center signs it with Microsoft's Store certificate).
5. In **Submission options → Notes for certification**, include the capability justification below.

### Capability Justification (for Certification Notes)

- **`runFullTrust`:** *Guido's Jukebox is a local-first Win32 desktop application built with Flutter and C++ (`flutter_soloud`, `sqlite3`). It reads the user's chosen local music folders for playback, persists its SQLite library database, optionally invokes user-installed `yt-dlp`/`ffmpeg` for Wish List requests, and runs an embedded local HTTP/WebSocket server on the LAN so guests can join via QR code.*
- **`internetClientServer` / `privateNetworkClientServer`:** *Used for the embedded local LAN web server serving the Guest Remote (`/`), TV Stage View (`/stage`), and PIN-protected Host Console (`/host`), as well as optional online cover art (iTunes/Deezer/TheAudioDB/MusicBrainz) and synced lyrics (LRCLIB) lookups.*

## Optional Local Validation (WACK)

If the Windows App Certification Kit is installed, you can verify the manifest and package locally before submitting (testing a **self-signed** copy is required for local sideload/WACK install tests).
