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

## Updates

Open **Updates** to check GitHub for a newer release. **Install and restart** downloads it, checks its SHA-256 against the release and replaces the app. Disconnect the phone first.

## Use in Discord, OBS or calls

Micdrop sends your phone to a **Virtual mic** by default. The sidebar shows the exact input name to pick in Discord or a game.

- Windows — install [VB-CABLE](https://vb-audio.com/Cable/) once. Micdrop picks **CABLE Input** by itself. In the other app choose **CABLE Output** as the microphone. Micdrop installs no driver.
- Linux — extract the archive and run ./micdrop-linux-x86_64. With PulseAudio or PipeWire-Pulse and pactl, it creates a **Micdrop** input while running and removes it on exit. The system default is not changed. ./micdrop-virtual.sh still works as a manual fallback.

## Audio and security

Mono PCM16 travels in approximately 10 ms chunks over a TLS WebSocket. The receiver requests a 10 ms device buffer and drops stale samples after stalls. Total delay depends on hardware, Wi-Fi and browser. Speex runs in a local AudioWorklet for noise suppression. Echo cancellation and automatic gain use browser constraints and depend on device support. All are optional. No recordings are saved.

The server binds to one private IPv4 address, normally port 8443, with a fallback port if occupied. Check the QR address if a VPN or virtual network interferes. Each browser makes its own random 256-bit key and stores only that in local storage. The PC keeps a hash of each key and your allow or block choice. The server only accepts WebSockets from its own page and one sender at a time. The CA signing key is discarded after issuing the server certificate. The leaf key remains in local app data. Do not expose the port to the internet.

## Build from source

Use Node 22.12+ or 24, stable Rust and the Tauri 2 system prerequisites. Windows needs MSVC Build Tools and WebView2. Linux needs WebKitGTK 4.1, GTK 3 and ALSA development packages. The included Linux binary targets x86-64 and requires compatible system libraries.

Run npm ci, then npm run desktop. Use npm run package to bundle the app. npm test checks packet sizing and resampling. The optional Windows integration test uses MICDROP_TEST_CDP for a local test WebView2 debugging endpoint and CHROME_BIN for a Chromium executable. It uses a synthetic microphone and skips browser certificate validation for the test only. The Vite development page alone has no receiver.

Noise filtering uses @sapphi-red/web-noise-suppressor and Speex. See the included notices.
