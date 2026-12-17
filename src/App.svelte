<script>
  import { onMount } from "svelte";
  import { fade, fly } from "svelte/transition";
  import { invoke, isTauri } from "@tauri-apps/api/core";
  import { getCurrentWindow } from "@tauri-apps/api/window";
  import QR from "qrcode";
  import Icon from "./Icon.svelte";
  import { transmit } from "./send";
  const desktop = isTauri(),
    win = desktop && getCurrentWindow();
  const token = location.hash.slice(1);
  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const move = (y) => (reduce ? { duration: 120 } : { y, duration: 180 });
  const optionList = [
    [
      "noiseSuppression",
      "Noise suppression",
      "Filters steady background noise",
    ],
    ["echoCancellation", "Echo cancellation", "Removes sound from speakers"],
    ["autoGainControl", "Automatic gain", "Evens out loud and quiet voices"],
  ];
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
    help = false,
    info = "",
    copied = false;
  let bars = Array(41).fill(0),
    peak = 0;
  $: live = phase === "live";
  $: active = live || phase === "muted";
  $: status = live ? "Receiving" : active ? "Paused" : "Waiting for phone";
  function change(next, message = "") {
    phase = next;
    error = message;
  }
  function setOption(key) {
    options = { ...options, [key]: !options[key] };
    try {
      localStorage.setItem("micdrop.audio", JSON.stringify(options));
    } catch {}
  }
  function start() {
    if (active) return sender.toggle();
    if (phase === "starting") return sender.stop();
    if (!token) {
      help = true;
      return;
    }
    change("starting");
    sender = transmit(token, change, (v) => (peak = Math.max(v, peak)), {
      noiseSuppression: options.noiseSuppression,
      echoCancellation: options.echoCancellation,
      autoGainControl: options.autoGainControl,
    });
  }
  async function refresh() {
    const [link, connected, muted, value, hz] = await invoke("status");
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
    if (desktop) refresh();
    const timer = setInterval(() => {
      if (desktop) refresh();
      bars = [...bars.slice(1), Math.min(1, Math.sqrt(peak) * 1.5)];
      peak = 0;
    }, 65);
    return () => {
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
      help = true;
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
    help = true;
    menu = false;
  }
</script>

<svelte:window
  on:pointerdown={(e) => {
    if (!e.target.closest(".picker")) menu = false;
  }}
  on:keydown={(e) => {
    if (e.key === "Escape") {
      help = false;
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
  <strong><img src="/icon.png" alt="" width="20" />Micdrop</strong>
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
  <div class="shell">
    <aside>
      <nav aria-label="Main">
        <button
          class="nav current"
          aria-current="page"
          on:click={() => (menu = false)}
        >
          <Icon name={active ? "wifi" : "qr"} size={16} />Connection
        </button>
        <button class="nav" on:click={openHelp}>
          <Icon name="book" size={16} />Setup guide
        </button>
        <button class="nav" disabled={!url} on:click={copy}>
          <Icon name={copied ? "check" : "copy"} size={16} />{copied
            ? "Copied"
            : "Copy phone link"}
        </button>
      </nav>
      <div class="group">
        <small>Audio output</small>
        <div class="picker">
          <button
            class="output"
            disabled={active}
            title={selected || "System default"}
            on:click={async () => {
              devices = await invoke("devices");
              menu = !menu;
            }}
          >
            <Icon name="audio" size={16} /><span>
              {selected || "System default"}
            </span>
            {#if !active}<Icon name="down" size={14} />{/if}
          </button>
          {#if menu}<div class="menu" transition:fly={move(-4)}>
              {#each ["", ...devices] as device}
                <button
                  title={device || "System default"}
                  class:chosen={selected === device}
                  on:click={() => choose(device)}
                >
                  <span>{device || "System default"}</span>
                  {#if selected === device}<Icon name="check" size={14} />{/if}
                </button>
              {/each}
            </div>{/if}
        </div>
      </div>
      <div class="state" class:on={live}>
        <span class="dot"></span>
        <span>
          {status}{#if active && rate}<small>
              Mono · {rate / 1000} kHz
            </small>{/if}
        </span>
      </div>
      <p class="secure"><Icon name="lock" size={13} /> Local and encrypted</p>
    </aside>
    <main class="receiver">
      {#if active}
        <section in:fade={{ duration: 200 }}>
          <div class="badge"><Icon name="wifi" size={14} /> Connected</div>
          <h1>{live ? "Microphone live" : "Muted"}</h1>
          {@render wave(48)}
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
                : "Join the same Wi-Fi as your PC, then scan the code with your phone camera."}
            </p>
            <button class="text" on:click={openHelp}>
              First time? Set up your certificate
            </button>
            <button class="copy" on:click={copy}>
              <Icon name={copied ? "check" : "copy"} size={15} />{copied
                ? "Link copied"
                : "Copy link"}
            </button>
          </div>
        </div>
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
          ? "Microphone live"
          : active
            ? "Muted"
            : phase === "starting"
              ? "Connecting…"
              : token
                ? "Start microphone"
                : "Connect to your PC"}
      </h1>
      <p aria-live="polite" class:error>
        {error ||
          (active
            ? live
              ? "Tap the microphone to mute."
              : "Tap the microphone to unmute."
            : phase === "starting"
              ? "Tap to cancel."
              : token
                ? "Tap the microphone and allow access to start streaming."
                : "Scan the QR code in the desktop app.")}
      </p>
      {@render wave(40)}
      {#if active}<button
          class="action"
          transition:fade={{ duration: 150 }}
          on:click={() => sender.stop()}
        >
          Disconnect
        </button>{:else if token && phase === "idle"}
        <div
          class="opts"
          role="group"
          aria-label="Audio processing"
          transition:fade={{ duration: 150 }}
        >
          {#each optionList as [key, label, hint]}
            <button
              class="switch"
              class:on={options[key]}
              role="switch"
              aria-checked={options[key]}
              on:click={() => setOption(key)}
            >
              <span><b>{label}</b><small>{hint}</small></span>
              <i aria-hidden="true"></i>
            </button>
          {/each}
        </div>{/if}
    </section>
    <footer><Icon name="lock" size={13} /> Local and encrypted</footer>
  </main>
{/if}
{#if help}
  <div
    class="overlay"
    transition:fade={{ duration: 160 }}
    on:click|self={() => (help = false)}
    role="presentation"
  >
    <div
      class="dialog"
      role="dialog"
      aria-modal="true"
      aria-label="Setup"
      transition:fly={move(8)}
    >
      <button class="x" aria-label="Back" on:click={() => (help = false)}>
        <Icon name="close" size={16} />
      </button>
      <h2>First-time setup</h2>
      <ol>
        <li>
          Connect both devices to your home network. Export the certificate on
          your PC and transfer it securely to your phone.
        </li>
        <li>
          On iPhone, open the file and install the downloaded profile in
          Settings. Go to General → About → Certificate Trust Settings and trust
          only your own Micdrop certificate.
        </li>
        <li>
          Scan the QR code, allow microphone access and keep the page open. Use
          headphones to prevent feedback.
        </li>
      </ol>
      {#if desktop}<button class="action" on:click={exportCert}>
          Export certificate
        </button>{/if}
      {#if info}<p class="info" transition:fade={{ duration: 150 }}>
          {info}
        </p>{/if}
    </div>
  </div>
{/if}
