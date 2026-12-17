const bits = (o) =>
  (o.noiseSuppression ? 1 : 0) |
  (o.echoCancellation ? 2 : 0) |
  (o.autoGainControl ? 4 : 0);
export function transmit(token, change, level, options = {}, remote) {
  let input,
    node,
    denoiser,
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
  function constraints(settings) {
    return {
      channelCount: 1,
      echoCancellation: !!settings.echoCancellation,
      autoGainControl: !!settings.autoGainControl,
      noiseSuppression: false,
      ...(settings.deviceId ? { deviceId: { exact: settings.deviceId } } : {}),
    };
  }
  async function replaceInput(settings) {
    const next = await navigator.mediaDevices.getUserMedia({
      audio: constraints(settings),
    });
    if (closed) {
      next.getTracks().forEach((t) => t.stop());
      return;
    }
    const track = next.getAudioTracks()[0];
    track.enabled = !muted;
    let source;
    try {
      source = ctx.createMediaStreamSource(next);
    } catch (e) {
      track.stop();
      throw e;
    }
    input?.disconnect();
    stream?.getTracks().forEach((t) => t.stop());
    stream = next;
    input = source;
    track.onended = () => {
      if (stream === next) stop("Microphone disconnected.");
    };
  }
  async function routeAudio(enabled) {
    if (enabled && !denoiser) {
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
    }
    if (closed) return;
    input.disconnect();
    denoiser?.disconnect();
    if (enabled) input.connect(denoiser).connect(node);
    else input.connect(node);
  }
  async function update(next) {
    if (closed) return;
    if (next.deviceId !== options.deviceId) {
      await replaceInput(next);
    } else if (
      next.echoCancellation !== options.echoCancellation ||
      next.autoGainControl !== options.autoGainControl
    ) {
      await stream.getAudioTracks()[0].applyConstraints(constraints(next));
    }
    if (closed) return;
    await routeAudio(next.noiseSuppression);
    options = next;
  }
  async function start() {
    try {
      if (!navigator.mediaDevices?.getUserMedia || !window.isSecureContext)
        return stop("Open the QR link after trusting your PC certificate.");
      ctx = new AudioContext({ latencyHint: "interactive" });
      await ctx.resume();
      await replaceInput(options);
      if (closed) return;
      timeout = setTimeout(
        () => stop("PC not responding. Check your Wi-Fi."),
        8000,
      );
      socket = new WebSocket("wss://" + location.host + "/audio");
      socket.onopen = () => {
        // Android browsers also say "Linux", so check the specific names first.
        const ua = navigator.userAgent;
        const name =
          ["iPhone", "iPad", "Android", "Windows", "Mac", "Linux"].find((n) =>
            ua.includes(n),
          ) || "Browser";
        socket.send(token + "|" + name);
      };
      socket.onclose = () => stop("Disconnected.");
      socket.onmessage = async ({ data }) => {
        if (data.startsWith("pending:")) {
          clearTimeout(timeout);
          change(
            "starting",
            "Confirm " + data.slice(8).toUpperCase() + " on your PC",
          );
          timeout = setTimeout(() => stop("Approval expired."), 61000);
          return;
        }
        if (data.startsWith("filters:")) return remote?.(Number(data.slice(8)));
        if (data === "denied")
          return stop("Access denied. Check Devices on your PC.");
        if (data === "busy")
          return stop("PC busy. Disconnect the other device.");
        if (data === "output")
          return stop("Choose an available audio output on your PC.");
        try {
          const rate = Number(data);
          await ctx.audioWorklet.addModule("/capture.js");
          if (closed) return;
          node = new AudioWorkletNode(ctx, "capture", {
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
          await routeAudio(options.noiseSuppression);
          if (closed) return;
          node.connect(ctx.destination);
          clearTimeout(timeout);
          heartbeat = setInterval(() => {
            if (socket.readyState === 1) socket.send("ping");
          }, 2000);
          change("live");
          report(options);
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
          : "Choose an available microphone.",
      );
    }
  }
  function report(o) {
    if (socket?.readyState === 1) socket.send("filters:" + bits(o));
  }
  start();
  return {
    stop,
    update,
    report,
    toggle() {
      muted = !muted;
      stream.getAudioTracks()[0].enabled = !muted;
      socket.send(muted ? "mute" : "live");
      change(muted ? "muted" : "live");
    },
  };
}
