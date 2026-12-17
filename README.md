# Micdrop

Send a phone microphone to Windows or Linux over a private home network. The desktop app serves the entire website locally over HTTPS. No account, Vercel deployment or external signalling server is required.

## First connection

1. Run Micdrop on your PC. Allow inbound connections only on your private network. The PC may use Ethernet if both devices can reach each other. Avoid guest Wi-Fi with client isolation.
2. Open **Setup guide → Export certificate**. Transfer the exported .cer from Downloads securely to your phone. Never install a certificate from someone else or share the private key in the app data directory.
3. On iPhone, open the file, install the downloaded profile in Settings, then enable trust under **General → About → Certificate Trust Settings**. This grants root trust. Only trust your own file and remove it when finished under **General → VPN & Device Management**. Android users can install it as a CA certificate in security settings on devices that allow this.
4. Scan the live QR code with your camera, open Safari or Chrome, choose optional filters, tap **Start microphone** and allow access. Leave the page in the foreground with the screen unlocked. Tap the microphone to mute or unmute. Disconnect before switching outputs.
5. The QR link is a secret valid until you quit the desktop app. Restart to invalidate it. If the PC address changes or the certificate is renewed after 350 days, remove the old profile and repeat setup. A DHCP reservation keeps the address stable.

## Use in Discord, OBS or calls

Headphones prevent feedback. System default plays audio on the default output. For a virtual microphone choose a virtual cable as the output.

- Windows with VB-CABLE installed — select **CABLE Input** in Micdrop, then **CABLE Output** as the microphone in the other app. No driver is installed by Micdrop.
- Linux — extract the archive and run ./micdrop-linux-x86_64 for playback. For an optional virtual input run ./micdrop-virtual.sh with pactl, PulseAudio or PipeWire-Pulse and ALSA Pulse support. Choose the pulse output and select Micdrop as the microphone in the other app. If your system overrides the sink, route the playback stream to Micdrop in pavucontrol. The helper unloads its temporary modules on exit.

## Audio and security

Mono PCM16 travels in approximately 10 ms chunks over a TLS WebSocket. The receiver requests a 10 ms device buffer and drops stale samples after stalls. Total delay depends on hardware, Wi-Fi and browser. Speex runs in a local AudioWorklet for noise suppression. Echo cancellation and automatic gain use browser constraints and depend on device support. All are optional. No recordings are saved.

The server binds to one private IPv4 address, normally port 8443, with a fallback port if occupied. Check the QR address if a VPN or virtual network interferes. The server verifies a random 128-bit session token and accepts one sender at a time. The CA signing key is discarded after issuing the server certificate. The leaf key remains in local app data. Do not expose the port to the internet.

## Build from source

Use Node 22.12+ or 24, stable Rust and the Tauri 2 system prerequisites. Windows needs MSVC Build Tools and WebView2. Linux needs WebKitGTK 4.1, GTK 3 and ALSA development packages. The included Linux binary targets x86-64 and requires compatible system libraries.

Run npm ci, then npm run desktop. Use npm run package to bundle the app. npm test checks packet sizing and resampling. The optional Windows integration test uses MICDROP_TEST_CDP for a local test WebView2 debugging endpoint and CHROME_BIN for a Chromium executable. It uses a synthetic microphone and skips browser certificate validation for the test only. The Vite development page alone has no receiver.

Noise filtering uses @sapphi-red/web-noise-suppressor and Speex. See the included notices.
