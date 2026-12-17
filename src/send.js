export function transmit(token, change, level, options = {}) {
  let denoiser,
    socket,
    ctx,
    stream,
    heartbeat,
    timeout,
    wake,
    closed = false,
    muted = false;
  function stop(error = "") {
    if (closed) return;
    closed = true;
    clearInterval(heartbeat);
    clearTimeout(timeout);
    stream?.getTracks().forEach((t) => t.stop());
    socket?.close();
    denoiser?.port.postMessage("destroy");
    ctx?.close();
    wake?.release();
    change("idle", error);
  }
  async function start() {
    try {
      if (!navigator.mediaDevices?.getUserMedia || !window.isSecureContext)
        return stop("Open the QR link after trusting your PC certificate.");
      ctx = new AudioContext({ latencyHint: "interactive" });
      await ctx.resume();
      stream = await navigator.mediaDevices.getUserMedia({
        audio: {
          channelCount: 1,
          echoCancellation: !!options.echoCancellation,
          autoGainControl: !!options.autoGainControl,
          noiseSuppression: false,
        },
      });
      if (closed) {
        stream.getTracks().forEach((t) => t.stop());
        return;
      }
      stream.getAudioTracks()[0].onended = () =>
        stop("Microphone disconnected.");
      timeout = setTimeout(
        () => stop("PC not responding. Check your Wi-Fi."),
        8000,
      );
      socket = new WebSocket("wss://" + location.host + "/audio");
      socket.onopen = () => socket.send(token);
      socket.onclose = () =>
        stop("Disconnected. Scan the latest QR code to reconnect.");
      socket.onmessage = async ({ data }) => {
        if (data === "output")
          return stop("Choose an available audio output on your PC.");
        try {
          const rate = Number(data);
          await ctx.audioWorklet.addModule("/capture.js");
          if (closed) return;
          const node = new AudioWorkletNode(ctx, "capture", {
            processorOptions: { rate },
          });
          node.port.onmessage = ({ data }) => {
            if (
              muted ||
              closed ||
              socket.readyState !== 1 ||
              socket.bufferedAmount > rate * 0.08
            )
              return;
            socket.send(data);
            let peak = 0;
            for (const x of new Int16Array(data))
              peak = Math.max(peak, Math.abs(x));
            level(peak / 32768);
          };
          let input = ctx.createMediaStreamSource(stream);
          if (options.noiseSuppression) {
            const [wasmBinary] = await Promise.all([
              fetch("/speex.wasm").then((r) => {
                if (!r.ok) throw Error();
                return r.arrayBuffer();
              }),
              ctx.audioWorklet.addModule("/speex.js"),
            ]);
            if (closed) return;
            denoiser = new AudioWorkletNode(
              ctx,
              "@sapphi-red/web-noise-suppressor/speex",
              {
                channelCount: 1,
                channelCountMode: "explicit",
                outputChannelCount: [1],
                processorOptions: { maxChannels: 1, wasmBinary },
              },
            );
            denoiser.onprocessorerror = () =>
              stop("Noise suppression failed. Turn it off and try again.");
            input = input.connect(denoiser);
          }
          input.connect(node).connect(ctx.destination);
          clearTimeout(timeout);
          heartbeat = setInterval(() => {
            if (socket.readyState === 1) socket.send("ping");
          }, 2000);
          change("live");
          wake = await navigator.wakeLock?.request("screen").catch(() => null);
          if (closed) wake?.release();
        } catch {
          stop("Audio could not start. Try updating your browser.");
        }
      };
    } catch (e) {
      stop(
        e.name === "NotAllowedError"
          ? "Allow microphone access in your browser settings."
          : "No microphone available.",
      );
    }
  }
  start();
  return {
    stop,
    toggle() {
      muted = !muted;
      stream.getAudioTracks()[0].enabled = !muted;
      socket.send(muted ? "mute" : "live");
      change(muted ? "muted" : "live");
    },
  };
}
