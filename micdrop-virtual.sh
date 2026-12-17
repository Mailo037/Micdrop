#!/bin/sh
# Run Micdrop with a temporary PulseAudio / PipeWire-Pulse microphone.
set -eu
cd "$(dirname "$0")"
command -v pactl >/dev/null || { echo "Install pulseaudio-utils and enable PulseAudio or PipeWire-Pulse."; exit 1; }
sink="micdrop_$$"
sink_id=$(pactl load-module module-null-sink sink_name="$sink" sink_properties=device.description=Micdrop rate=48000 channels=1 channel_map=mono)
source_id=""
cleanup() {
  if [ -n "$source_id" ]; then pactl unload-module "$source_id" || true; fi
  pactl unload-module "$sink_id" || true
}
trap cleanup EXIT
source_id=$(pactl load-module module-remap-source master="$sink.monitor" source_name="${sink}_mic" source_properties=device.description=Micdrop)
MICDROP_VIRTUAL=1 PULSE_SINK="$sink" ./micdrop-linux-x86_64
