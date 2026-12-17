<script>
  export let name;
  export let size = 18;
  const icons = {
    mic: "M9 5a3 3 0 0 1 6 0v7a3 3 0 0 1-6 0zM5 10v2a7 7 0 0 0 14 0v-2M12 19v3",
    muted:
      "M3 3l18 18M9 6V5a3 3 0 0 1 6 0v7M9 9v3a3 3 0 0 0 4 2.8M5 10v2a7 7 0 0 0 11 5.7M19 10v2l-.4 2M12 19v3",
    wifi: "M2 8a16 16 0 0 1 20 0M5 12a11 11 0 0 1 14 0M8.5 16a5.5 5.5 0 0 1 7 0M12 20h.01",
    close: "M6 6l12 12M18 6 6 18",
    min: "M5 12h14",
    max: "M5 5h14v14H5z",
    download: "M12 3v12M7 10l5 5 5-5M4 16v4h16v-4",
    down: "M6 9l6 6 6-6",
    pc: "M3 4h18v13H3zM12 17v3M8 20h8",
    lock: "M6 10h12v11H6zM8 10V7a4 4 0 1 1 8 0v3M12 15v1",
    audio: "M3 10v4h4l5 4V6l-5 4zM16 9q3 3 0 6M19 6q6 6 0 12",
    help: "M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M9 9a3 3 0 1 1 5 2.2q-2 1.3-2 2.8M12 17h.01",
    info: "M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M12 11v6M12 7.5h.01",
    sidebar: "M3 4h18v16H3zM9 4v16",
    phone: "M7 2h10v20H7zM11 18.5h2",
    copy: "M9 9h11v12H9zM5 15H4V3h11v2",
    check: "M5 12.5l4.5 4.5L19 7",
    qr: "M4 4h6v6H4zM14 4h6v6h-6zM4 14h6v6H4zM14 14h2v2h-2zM18 18h2v2h-2zM14 20h2M20 14v2",
    book: "M4 5a2 2 0 0 1 2-2h14v15H6a2 2 0 0 0-2 2zM4 20a2 2 0 0 0 2 2h14v-4",
    sliders: "M4 7h10M18 7h2M4 17h4M12 17h8M16 5v4M10 15v4",
  };
</script>

<svg
  width={size}
  height={size}
  viewBox="0 0 24 24"
  fill="none"
  stroke="currentColor"
  stroke-width="1.85"
  stroke-linecap="round"
  stroke-linejoin="round"
  aria-hidden="true"
>
  <path d={icons[name]} />
</svg>
