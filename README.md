# Micdrop

Send a phone microphone to Windows or Linux over a private home network. The desktop app serves the entire website locally over HTTPS. No account, Vercel deployment or external signalling server is required.

## First connection

1. Run Micdrop on your PC. Allow inbound connections only on your private network. The PC may use Ethernet if both devices can reach each other. Avoid guest Wi-Fi with client isolation.
2. Open **Setup guide → Export certificate**. Transfer the exported .cer from Downloads securely to your phone. Never install a certificate from someone else or share the private key in the app data directory.
3. On iPhone, open the file, install the downloaded profile in Settings, then enable trust under **General → About → Certificate Trust Settings**. This grants root trust. Only trust your own file and remove it when finished under **General → VPN & Device Management**. Android users can install it as a CA certificate in security settings on devices that allow this.
4. Scan the QR code, open Safari or Chrome and tap **Start microphone**. Pick the phone microphone and filters from the menus below the button, also while live. Keep the page open with the screen unlocked. Tap the microphone to mute.
5. The first time, the phone shows a short code. Check it matches and press **Allow** on the PC. The browser remembers it, so bookmark the page and use it again. Clearing browser data means you must allow it again.
6. The address stays the same while the PC keeps its IP. A DHCP reservation keeps it stable. If the certificate is renewed after 350 days, remove the old profile and repeat setup.

## Devices

Open **Devices** on the PC. **Disconnect** ends the current session. **Block** stops a phone from connecting again, also after a restart. **Unblock** lets it back in.

## Voice and sidebar

While a phone is connected, open **Voice** on the PC. You can switch the phone's noise suppression, echo cancellation and automatic gain on or off there and set the volume (0-200 %). The sidebar button at the top left folds the sidebar down to icons.

## About and updates

Click the **i** button at the bottom of the sidebar. It shows what Micdrop is and its version. It checks GitHub for a newer release by itself, and a dot appears when one is ready. **Install and restart** downloads it, checks its SHA-256 against the release and replaces the app. Disconnect the phone first. **Downloads** opens the GitHub releases page.

## Use in Discord, OBS or calls

Under **Phone audio goes into** in the sidebar, pick the microphone the phone should play into. The list shows every virtual mic Micdrop finds (VB-CABLE, VB-CABLE A/B, VoiceMeeter, Virtual Audio Cable) by the name Discord and games show. Pick the same name as your microphone there. Speakers are listed too, but only you hear those. A real microphone cannot be used, because Windows has no way to add sound to it without a driver.

- Windows — install [VB-CABLE](https://vb-audio.com/Cable/) once. Micdrop picks it by itself. In the other app choose **CABLE Output** as the microphone. Micdrop installs no driver.
- Linux — extract the archive and run ./micdrop-linux-x86_64. With PulseAudio or PipeWire-Pulse and pactl, it creates a **Micdrop** input while running and removes it on exit. The system default is not changed. ./micdrop-virtual.sh still works as a manual fallback.

## Audio and security

Mono PCM16 travels in approximately 10 ms chunks over a TLS WebSocket. The receiver requests a 10 ms device buffer and drops stale samples after stalls. Total delay depends on hardware, Wi-Fi and browser. Speex runs in a local AudioWorklet for noise suppression. Echo cancellation and automatic gain use browser constraints and depend on device support. All are optional. No recordings are saved.

The server binds to one private IPv4 address, normally port 8443, with a fallback port if occupied. Check the QR address if a VPN or virtual network interferes. Each browser makes its own random 256-bit key and stores only that in local storage. The PC keeps a hash of each key and your allow or block choice. The server only accepts WebSockets from its own page and one sender at a time. The CA signing key is discarded after issuing the server certificate. The leaf key remains in local app data. Do not expose the port to the internet.

## Mobile apps (Android & iOS)

Native Android (`.apk`) and iOS (`.ipa`) companion apps live in `mobile/`. Compared to the browser page, the native apps do not require installing a root CA certificate (they pin the PC's TLS certificate on first connection) and keep streaming while the screen is locked or in the background.

- **Android** — install `Micdrop.apk` (enable "Install unknown apps" if prompted), scan the QR code shown on your PC, and approve the pairing code on the PC.
- **iOS** — sideload `Micdrop.ipa` using AltStore, SideStore, Sideloadly, or TrollStore (or build & sign directly with Xcode from `mobile/ios`), scan the QR code on your PC, and approve the pairing code.

### Building mobile apps

From `mobile/`:

- Android APK: `flutter build apk --release`
- iOS IPA (requires macOS / Xcode, or use the GitHub Actions workflow `.github/workflows/build-mobile.yml`): `flutter build ios --release --no-codesign`

## Build from source

Use Node 22.12+ or 24, stable Rust and the Tauri 2 system prerequisites. Windows needs MSVC Build Tools and WebView2. Linux needs WebKitGTK 4.1, GTK 3 and ALSA development packages. The included Linux binary targets x86-64 and requires compatible system libraries.

Run npm ci, then npm run desktop. Use npm run package to bundle the app. npm test checks packet sizing and resampling. The optional Windows integration test uses MICDROP_TEST_CDP for a local test WebView2 debugging endpoint and CHROME_BIN for a Chromium executable. It uses a synthetic microphone and skips browser certificate validation for the test only. The Vite development page alone has no receiver.

Noise filtering uses @sapphi-red/web-noise-suppressor and Speex. See the included notices.
