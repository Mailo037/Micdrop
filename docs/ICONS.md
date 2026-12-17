# Icons

## App icon

One mark everywhere: a lime drop (`#b7fa63`) holding a dark microphone, on a
dark rounded tile. The drop means "drop the mic to your PC".

- `src-tauri/icons/icon.png` (1024 px), `src-tauri/icons/icon.ico` (16–256 px)
  and `public/icon.png` (512 px, favicon, home-screen icon and in-app logo)
  all come from the same drawing. Change them together.

## UI icons (`src/Icon.svelte`)

- 24 × 24 grid, one path each, drawn centred in the box.
- Stroke 1.85, round caps and joins, no fills.
- Small dots are drawn as a zero-length line (`h.01`) so they look solid.
- Default size 18 px. Titlebar 14–16 px, sidebar 16 px, phone mic 44 px.
- Add a new icon only after checking it next to `mic`, `audio` and `help`
  at the same size: same weight, same corner feel.
