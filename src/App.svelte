<script>
  import { onMount } from "svelte";
  import { fade, fly, slide } from "svelte/transition";
  import { invoke, isTauri } from "@tauri-apps/api/core";
  import { getCurrentWindow } from "@tauri-apps/api/window";
  import QR from "qrcode";
  import Icon from "./Icon.svelte";
  import { transmit } from "./send";
  const desktop = isTauri(),
    win = desktop && getCurrentWindow();
  import { version as pageVersion } from "../package.json";
  const handheld = (name) => /iPhone|iPad|Android/.test(name);
  let token = "";
  if (!desktop) {
    try {
      token = localStorage.getItem("micdrop.key") || "";
    } catch {}
    if (!/^[a-f0-9]{64}$/.test(token)) {
      token = Array.from(crypto.getRandomValues(new Uint8Array(32)), (v) =>
        v.toString(16).padStart(2, "0"),
      ).join("");
      try {
        localStorage.setItem("micdrop.key", token);
      } catch {}
    }
    if (location.hash) history.replaceState(null, "", location.pathname);
  }
  let view = "Connection",
    peers = [],
    version = pageVersion,
    latest = "",
    updateState = "",
    checking = false,
    installing = false;
  $: pending = peers.filter((p) => p[2] === "Pending");
  async function loadPeers() {
    peers = await invoke("permissions");
  }
  async function permit(id, blocked) {
    try {
      await invoke("permit", { id, blocked });
      error = "";
      await loadPeers();
    } catch (e) {
      error = String(e);
    }
  }
  async function check() {
    checking = true;
    updateState = "Checking GitHub...";
    try {
      latest = await invoke("check_update");
      updateState = latest ? "Version " + latest + " available" : "Up to date";
    } catch (e) {
      latest = "";
      updateState = String(e);
    } finally {
      checking = false;
    }
  }
  async function install() {
    installing = true;
    updateState = "Downloading and verifying...";
    try {
      await invoke("install_update", { version: latest });
    } catch (e) {
      updateState = String(e);
      installing = false;
    }
  }
  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const move = (y) => (reduce ? { duration: 120 } : { y, duration: 180 });
  const optionList = [
    ["noiseSuppression", "Noise suppression"],
    ["echoCancellation", "Echo cancellation"],
    ["autoGainControl", "Automatic gain"],
  ];
  let panel = "",
    inputs = [],
    busy = false,
    deviceId = "",
    mics = [],
    menuAt = [0, 0];
  // "CABLE Output (VB-Audio Virtual Cable)" -> ["CABLE Output", "VB-Audio Virtual Cable"]
  const split = (name) => {
    const m = /^(.*?)\s*\((.*)\)$/.exec(name);
    return m ? [m[1], m[2]] : [name, ""];
  };
  $: vpair = mics.find((m) => m[0] === selected);
  $: virtual = !!vpair;
  $: target = virtual
    ? split(vpair[1])
    : [selected ? split(selected)[0] : "System default", "Speakers"];
  $: micName =
    inputs.find((d) => d.deviceId === deviceId)?.label || "Default microphone";
  $: count = Object.values(options).filter(Boolean).length;
  async function listInputs(ask = false) {
    let temp;
    try {
      const media = navigator.mediaDevices;
      let list = await media.enumerateDevices();
      if (
        ask &&
        !active &&
        !list.some((d) => d.kind === "audioinput" && d.label)
      ) {
        temp = await media.getUserMedia({ audio: true });
        list = await media.enumerateDevices();
      }
      inputs = list.filter(
        (d) =>
          d.kind === "audioinput" &&
          d.deviceId &&
          d.deviceId !== "default" &&
          d.deviceId !== "communications",
      );
      if (!active && deviceId && !inputs.some((d) => d.deviceId === deviceId))
        deviceId = "";
    } catch {
      if (ask) error = "Allow microphone access to see inputs.";
    } finally {
      temp?.getTracks().forEach((t) => t.stop());
    }
  }
  async function openInputs() {
    panel = panel === "inputs" ? "" : "inputs";
    if (!panel) return;
    busy = true;
    error = "";
    await listInputs(true);
    busy = false;
  }
  async function apply(next, id = deviceId) {
    if (busy) return;
    busy = true;
    error = "";
    try {
      if (active) await sender.update({ ...next, deviceId: id });
      options = next;
      deviceId = id;
      try {
        localStorage.setItem("micdrop.audio", JSON.stringify(options));
      } catch {}
    } catch {
      error = "Could not switch. Try another input or filter.";
    } finally {
      busy = false;
      if (active) sender?.report(options);
    }
  }
  async function setInput(id) {
    await apply(options, id);
    if (!error) panel = "";
  }
  let options = {
    noiseSuppression: false,
    echoCancellation: false,
    autoGainControl: false,
  };
  try {
    const saved = JSON.parse(localStorage.getItem("micdrop.audio") || "{}");
    for (const [key] of optionList) options[key] = saved[key] === true;
  } catch {}
  let phase = "idle",
    error = "",
    sender,
    qr = "",
    url = "",
    rate = 0,
    devices = [],
    selected = "",
    menu = false,
    dialog = "",
    info = "",
    copied = false;
  let bars = Array(41).fill(0),
    peak = 0;
  $: live = phase === "live";
  $: active = live || phase === "muted";
  $: status = live ? "Live" : active ? "Muted" : "Waiting for phone";
  function change(next, message = "") {
    phase = next;
    if (next === "live") listInputs();
    error = message;
  }
  function start() {
    if (active) return sender.toggle();
    if (phase === "starting") return sender.stop();
    if (!token) {
      dialog = "help";
      return;
    }
    panel = "";
    change("starting");
    sender = transmit(
      token,
      change,
      (v) => (peak = Math.max(v, peak)),
      { deviceId, ...options },
      async (b) => {
        await apply({
          noiseSuppression: !!(b & 1),
          echoCancellation: !!(b & 2),
          autoGainControl: !!(b & 4),
        });
        sender?.report(options);
      },
    );
  }
  async function refresh() {
    const [link, connected, muted, value, hz, bits] = await invoke("status");
    if (Date.now() > hold) filters = bits;
    if (url !== link) {
      qr = await QR.toDataURL(link, {
        width: 360,
        margin: 3,
        color: { dark: "#101211" },
      });
      url = link;
    }
    if (connected) menu = false;
    rate = hz;
    phase = connected ? (muted ? "muted" : "live") : "idle";
    peak = value;
  }
  onMount(() => {
    const updated = () => {
      if (panel === "inputs" && !busy) listInputs();
    };
    if (desktop) {
      loadPeers();
      check();
      invoke("virtual_mics").then((list) => {
        mics = list;
        selected = list[0]?.[0] || "";
      });
      invoke("status").then((s) => (gain = Math.round(s[6] * 100)));
      refresh();
    } else navigator.mediaDevices?.addEventListener?.("devicechange", updated);
    const peerTimer = desktop ? setInterval(loadPeers, 650) : 0;
    const timer = setInterval(() => {
      if (desktop) refresh();
      bars = [...bars.slice(1), Math.min(1, Math.sqrt(peak) * 1.5)];
      peak = 0;
    }, 65);
    return () => {
      if (!desktop)
        navigator.mediaDevices?.removeEventListener?.("devicechange", updated);
      clearInterval(peerTimer);
      clearInterval(timer);
      sender?.stop();
    };
  });
  async function choose(name) {
    menu = false;
    try {
      await invoke("choose", { name });
      selected = name;
      error = "";
    } catch (e) {
      error = String(e);
    }
  }
  async function copy() {
    try {
      await navigator.clipboard.writeText(url);
      copied = true;
      setTimeout(() => (copied = false), 2000);
    } catch {
      info = url;
      dialog = "help";
    }
  }
  async function exportCert() {
    try {
      info = "Saved to " + (await invoke("export_cert"));
    } catch (e) {
      info = String(e);
    }
  }
  function openHelp() {
    info = "";
    dialog = "help";
    menu = false;
  }
  // Voice controls on the PC. Bits: 1 noise, 2 echo, 4 gain.
  let filters = null,
    hold = 0,
    gain = 100,
    voice = false,
    collapsed = false;
  try {
    collapsed = localStorage.getItem("micdrop.side") === "1";
  } catch {}
  function toggleSide() {
    collapsed = !collapsed;
    menu = false;
    try {
      localStorage.setItem("micdrop.side", collapsed ? "1" : "0");
    } catch {}
  }
  const labelFade = {
    in: { delay: 120, duration: 150 },
    out: { duration: 90 },
  };
  $: voiceCount = [1, 2, 4].filter((b) => filters & b).length;
  function toggleFilter(bit) {
    filters ^= bit;
    hold = Date.now() + 1500;
    invoke("set_filters", { bits: filters });
  }
</script>

<svelte:window
  on:pointerdown={(e) => {
    if (!e.target.closest(".picker")) menu = false;
  }}
  on:keydown={(e) => {
    if (e.key === "Escape") {
      dialog = "";
      panel = "";
      menu = false;
    }
  }}
  on:pagehide={() => sender?.stop()}
/>
{#snippet wave(height)}
  <div class="wave" class:live aria-hidden="true">
    {#each bars as v, i}<i
        style:height={(live
          ? 3 + v * (height - 4)
          : 3 +
            Math.pow(Math.sin(i * 0.62), 2) *
              Math.pow(Math.sin((i * Math.PI) / 40), 3) *
              height *
              0.45) + "px"}
      ></i>{/each}
  </div>
{/snippet}
<header data-tauri-drag-region class:bare={!desktop}>
  {#if desktop}<button
      class="side-toggle"
      aria-label={collapsed ? "Expand sidebar" : "Collapse sidebar"}
      title={collapsed ? "Expand sidebar" : "Collapse sidebar"}
      aria-expanded={!collapsed}
      on:click={toggleSide}
    >
      <Icon name="sidebar" size={16} />
    </button>{/if}
  <strong><img src="/icon.png" alt="" width="20" />Micdrop</strong>
  {#if !desktop}<button
      aria-label="About Micdrop"
      on:click={() => (dialog = "about")}
    >
      <Icon name="info" size={16} />
    </button>{/if}
  <button aria-label="Help" on:click={openHelp}>
    <Icon name="help" size={16} />
  </button>
  {#if desktop}
    <button aria-label="Minimize" on:click={() => win.minimize()}>
      <Icon name="min" size={14} />
    </button>
    <button aria-label="Maximize" on:click={() => win.toggleMaximize()}>
      <Icon name="max" size={14} />
    </button>
    <button class="quit" aria-label="Close" on:click={() => win.close()}>
      <Icon name="close" size={15} />
    </button>
  {/if}
</header>
{#if desktop}
  <div class="shell" class:collapsed>
    <aside>
      <nav aria-label="Main">
        {#each [["Connection", "qr"], ["Devices", "pc"]] as [name, icon]}
          <button
            class="nav"
            class:current={view === name}
            aria-current={view === name ? "page" : undefined}
            aria-label={name}
            title={collapsed ? name : undefined}
            on:click={() => {
              view = name;
              menu = false;
              error = "";
            }}
          >
            <Icon name={icon} size={16} />
            {#if !collapsed}<span
                class="label"
                in:fade={labelFade.in}
                out:fade={labelFade.out}
              >
                {name}
              </span>{/if}
            {#if name === "Devices" && pending.length}
              {#if collapsed}<span
                  class="dot pin"
                  transition:fade={{ duration: 150 }}
                ></span>
              {:else}<b in:fade={labelFade.in}>{pending.length}</b>{/if}
            {/if}
          </button>
        {/each}
        <button
          class="nav"
          aria-label="Setup guide"
          title={collapsed ? "Setup guide" : undefined}
          on:click={openHelp}
        >
          <Icon name="book" size={16} />
          {#if !collapsed}<span
              class="label"
              in:fade={labelFade.in}
              out:fade={labelFade.out}
            >
              Setup guide
            </span>{/if}
        </button>
      </nav>
      {#if !collapsed}
        <div class="side-extra" in:fade={labelFade.in} out:fade={labelFade.out}>
          <div class="group">
            <small>Phone audio goes into</small>
            <div class="picker">
              <button
                class="output"
                disabled={active}
                title={virtual ? vpair[1] : selected || "System default"}
                on:click={async (e) => {
                  if (!menu) {
                    const box = e.currentTarget.getBoundingClientRect();
                    menuAt = [box.left, box.bottom + 4];
                    [devices, mics] = await Promise.all([
                      invoke("devices"),
                      invoke("virtual_mics"),
                    ]);
                  }
                  menu = !menu;
                }}
              >
                <Icon name={virtual ? "mic" : "audio"} size={16} /><span>
                  {target[0]}
                </span>
                {#if !active}<Icon name="down" size={14} />{/if}
              </button>
              {#if menu}<div
                  class="menu"
                  style:left={menuAt[0] + "px"}
                  style:top={menuAt[1] + "px"}
                  transition:fly={move(-4)}
                >
                  <small class="menu-title">
                    Microphone for Discord and games
                  </small>
                  {#each mics as [out, mic]}
                    <button
                      title={"Plays into " + out}
                      class:chosen={selected === out}
                      on:click={() => choose(out)}
                    >
                      <Icon name="mic" size={15} /><span class="pick">
                        <b>{split(mic)[0]}</b><small>
                          {split(mic)[1] || "Virtual mic"}
                        </small>
                      </span>
                      {#if selected === out}<Icon name="check" size={14} />{/if}
                    </button>
                  {:else}
                    <button class="get" on:click={openHelp}>
                      <Icon name="help" size={15} /><span>
                        No virtual mic found. How to add one
                      </span>
                    </button>
                  {/each}
                  <small class="menu-title">Speakers, just to listen</small>
                  {#each ["", ...devices.filter((d) => !mics.some((m) => m[0] === d))] as device}
                    <button
                      title={device || "System default"}
                      class:chosen={selected === device}
                      on:click={() => choose(device)}
                    >
                      <Icon name="audio" size={15} /><span>
                        {device || "System default"}
                      </span>
                      {#if selected === device}<Icon
                          name="check"
                          size={14}
                        />{/if}
                    </button>
                  {/each}
                </div>{/if}
            </div>
          </div>
          <p class="hint">
            {#if virtual}In Discord or a game, pick <b>{target[0]}</b> as your microphone.
            {:else}Only you hear it. Pick a microphone above to talk in Discord
              or games.{/if}
          </p>
        </div>
      {/if}
      <div
        class="state"
        class:on={live}
        class:muted={phase === "muted"}
        title={collapsed ? status : undefined}
      >
        <span class="dot"></span>
        {#if !collapsed}<span
            class="label"
            in:fade={labelFade.in}
            out:fade={labelFade.out}
          >
            {status}{#if active && rate}<small>
                Mono · {rate / 1000} kHz
              </small>{/if}
          </span>{/if}
      </div>
      <div class="secure">
        {#if !collapsed}<span
            class="label"
            in:fade={labelFade.in}
            out:fade={labelFade.out}
          >
            <Icon name="lock" size={13} /> Local and encrypted
          </span>{/if}
        <button
          class="about"
          aria-label="About Micdrop"
          title="About Micdrop"
          on:click={() => {
            dialog = "about";
            menu = false;
          }}
        >
          <Icon name="info" size={16} />{#if latest}<span
              class="dot"
              transition:fade={{ duration: 150 }}
            ></span>{/if}
        </button>
      </div>
    </aside>
    <main class="receiver">
      {#if view === "Devices"}
        <div class="manage">
          <h1>Devices</h1>
          {#each peers as [id, name, state]}
            <div class="peer">
              <Icon name={handheld(name) ? "phone" : "pc"} />
              <div>
                <b>{name} · {id.slice(0, 6).toUpperCase()}</b><small>
                  {state}
                </small>
              </div>
              {#if state === "Connected"}<button
                  on:click={() => invoke("disconnect")}
                >
                  Disconnect
                </button>{/if}
              {#if state !== "Allowed" && state !== "Connected"}
                <button class="allow" on:click={() => permit(id, false)}>
                  {state === "Pending" ? "Allow" : "Unblock"}
                </button>
              {/if}
              {#if state !== "Blocked"}<button
                  class="block"
                  on:click={() => permit(id, true)}
                >
                  Block
                </button>{/if}
            </div>
          {:else}<p>No devices yet.</p>{/each}
        </div>
      {:else}
        {#if pending.length}
          {@const request = pending[0]}
          <div class="peer request">
            <div>
              <b>
                {request[1]} · {request[0].slice(0, 6).toUpperCase()}
              </b><small>Check the phone code</small>
            </div>
            <button class="allow" on:click={() => permit(request[0], false)}>
              Allow
            </button>
            <button class="block" on:click={() => permit(request[0], true)}>
              Block
            </button>
          </div>
        {/if}
        {#if active}
          <section in:fade={{ duration: 200 }}>
            <div class="badge"><Icon name="wifi" size={14} /> Connected</div>
            <h1>{live ? "Microphone live" : "Muted"}</h1>
            <p class="into">
              <Icon name={virtual ? "mic" : "audio"} size={14} />{virtual
                ? "Into " + target[0]
                : "On " + target[0]}
            </p>
            {@render wave(48)}
            <div class="settings voice">
              <button
                class="row"
                aria-expanded={voice}
                on:click={() => (voice = !voice)}
              >
                <Icon name="sliders" size={16} /><span>Voice</span><small>
                  {filters === null
                    ? "Phone"
                    : voiceCount
                      ? voiceCount + " on"
                      : "Off"} · {gain}%
                </small><Icon name="down" size={16} />
              </button>
              {#if voice}
                <div
                  class="opts"
                  role="group"
                  aria-label="Voice"
                  transition:slide={{ duration: reduce ? 0 : 180 }}
                >
                  {#each optionList as [key, label], i}
                    <button
                      class="switch"
                      class:on={filters & (1 << i)}
                      role="switch"
                      aria-checked={!!(filters & (1 << i))}
                      disabled={filters === null}
                      on:click={() => toggleFilter(1 << i)}
                    >
                      <b>{label}</b><i aria-hidden="true"></i>
                    </button>
                  {/each}
                  <label class="volume">
                    <b>Volume</b>
                    <input
                      type="range"
                      min="0"
                      max="200"
                      step="5"
                      style:--fill={gain / 2 + "%"}
                      bind:value={gain}
                      on:input={() => invoke("set_gain", { value: gain / 100 })}
                    />
                    <span>{gain}%</span>
                  </label>
                </div>
              {/if}
            </div>
            <button class="action" on:click={() => invoke("disconnect")}>
              Disconnect
            </button>
          </section>
        {:else}
          <div class="pair" in:fade={{ duration: 200 }}>
            <div class="code">
              {#if qr}<img src={qr} alt="Scan to connect" in:fade />{/if}
            </div>
            <div class="steps">
              <h1>Connect your phone</h1>
              <p>
                {url.includes("127.0.0.1")
                  ? "No local network found. Connect your PC and restart Micdrop."
                  : "Same Wi-Fi. Scan to connect."}
              </p>
              <small class="address">{url}</small><button
                class="text"
                on:click={openHelp}
              >
                Certificate setup
              </button>
              <button class="copy" on:click={copy}>
                <Icon name={copied ? "check" : "copy"} size={15} />{copied
                  ? "Link copied"
                  : "Copy link"}
              </button>
            </div>
          </div>
        {/if}
      {/if}
      {#if error}<p class="error" transition:fade={{ duration: 150 }}>
          {error}
        </p>{/if}
    </main>
  </div>
{:else}
  <main class="phone">
    <section>
      <div class="badge" class:live>
        <Icon name="pc" size={14} />{location.hostname}
      </div>
      <button
        class="mic"
        disabled={busy && !active}
        class:live
        aria-label={live
          ? "Mute"
          : active
            ? "Unmute"
            : phase === "starting"
              ? "Cancel"
              : "Start microphone"}
        on:click={start}
      >
        <Icon name={phase === "muted" ? "muted" : "mic"} size={42} />
      </button>
      <h1>
        {live
          ? "Live"
          : active
            ? "Muted"
            : phase === "starting"
              ? "Connecting…"
              : token
                ? "Start microphone"
                : "Scan the PC code"}
      </h1>
      {#if error}<p
          class={phase === "starting" ? "pair-code" : "error"}
          role="alert"
        >
          {error}
        </p>{/if}
      {@render wave(40)}
      <div class="settings">
        <button
          class="row inputs"
          aria-expanded={panel === "inputs"}
          disabled={busy || phase === "starting"}
          on:click={openInputs}
        >
          <Icon name="mic" size={16} /><span>{micName}</span><Icon
            name="down"
            size={16}
          />
        </button>
        {#if panel === "inputs"}
          <div
            class="choices"
            transition:slide={{ duration: reduce ? 0 : 180 }}
          >
            {#each [{ deviceId: "", label: "Default microphone" }, ...inputs] as d, i}
              <button
                class="row"
                class:chosen={deviceId === d.deviceId}
                aria-pressed={deviceId === d.deviceId}
                disabled={busy}
                on:click={() => setInput(d.deviceId)}
              >
                <span>{d.label || "Microphone " + i}</span>
                {#if deviceId === d.deviceId}<Icon
                    name="check"
                    size={16}
                  />{/if}
              </button>
            {/each}
            {#if !busy && inputs.length < 2}<small>
                Only one input available.
              </small>{/if}
          </div>
        {/if}
        <button
          class="row filters"
          aria-expanded={panel === "filters"}
          on:click={() => (panel = panel === "filters" ? "" : "filters")}
        >
          <Icon name="sliders" size={16} /><span>Audio filters</span><small>
            {count ? count + " on" : "Off"}
          </small><Icon name="down" size={16} />
        </button>
        {#if panel === "filters"}
          <div
            class="opts"
            role="group"
            aria-label="Audio filters"
            transition:slide={{ duration: reduce ? 0 : 180 }}
          >
            {#each optionList as [key, label]}
              <button
                class="switch"
                class:on={options[key]}
                role="switch"
                aria-checked={options[key]}
                disabled={busy || phase === "starting"}
                on:click={() => apply({ ...options, [key]: !options[key] })}
              >
                <b>{label}</b><i aria-hidden="true"></i>
              </button>
            {/each}
          </div>
        {/if}
      </div>
      {#if active}<button class="action" on:click={() => sender.stop()}>
          Disconnect
        </button>{/if}
    </section>
    <footer><Icon name="lock" size={13} /> Local and encrypted</footer>
  </main>
{/if}
{#if dialog}
  <div
    class="overlay"
    transition:fade={{ duration: 160 }}
    on:click|self={() => (dialog = "")}
    role="presentation"
  >
    <div
      class="dialog"
      role="dialog"
      aria-modal="true"
      aria-label={dialog === "about" ? "About" : "Setup"}
      transition:fly={move(8)}
    >
      <button class="x" aria-label="Back" on:click={() => (dialog = "")}>
        <Icon name="close" size={16} />
      </button>
      {#if dialog === "about"}
        <div class="about-head">
          <img src="/icon.png" alt="" width="48" />
          <div>
            <h2>Micdrop</h2>
            <small>Version {version}</small>
          </div>
        </div>
        <p class="info">
          {desktop
            ? "Use your phone as a microphone for this PC. The phone opens a web page served by this app on your home network. The sound plays into a virtual mic, so Discord and games can use it."
            : "Micdrop sends this phone's microphone to your PC over your home network. Nothing goes to the internet and nothing is recorded."}
        </p>
        {#if desktop}
          <p class="update" aria-live="polite">{updateState}</p>
          {#if latest}
            <button
              class="action"
              disabled={active || installing || checking}
              on:click={install}
            >
              <Icon name="download" size={16} />{active
                ? "Disconnect to install"
                : "Install " + latest + " and restart"}
            </button>
          {/if}
          <div class="links">
            <button
              class="text"
              disabled={checking || installing}
              on:click={check}
            >
              Check for updates
            </button>
            <button class="text" on:click={() => invoke("open_releases")}>
              Downloads
            </button>
          </div>
        {/if}
      {:else}
        <h2>Setup</h2>
        {#if desktop}<p class="info">
            {virtual
              ? "Microphone for Discord and games: " + target[0]
              : navigator.userAgent.includes("Windows")
                ? "Install VB-CABLE and restart Micdrop."
                : "Enable PulseAudio or PipeWire-Pulse, pactl and the ALSA pulse plugin. Restart Micdrop."}
          </p>{/if}
        <ol>
          <li>
            Connect both devices to your home network. Export the certificate on
            your PC and transfer it securely to your phone.
          </li>
          <li>
            On iPhone, open the file and install the downloaded profile in
            Settings. Go to General → About → Certificate Trust Settings and
            trust only your own Micdrop certificate.
          </li>
          <li>
            Scan the code, allow microphone access and confirm the matching code
            on your PC. Bookmark the page.
          </li>
        </ol>
        {#if desktop}<button class="action" on:click={exportCert}>
            Export certificate
          </button>{/if}
        {#if info}<p class="info" transition:fade={{ duration: 150 }}>
            {info}
          </p>{/if}
      {/if}
    </div>
  </div>
{/if}
