import 'dart:math';
import 'dart:typed_data';

/// Filter bitmask matching desktop server (`src-tauri/src/main.rs`) and web (`src/send.js`).
/// Bit 1 = Noise suppression, Bit 2 = Echo cancellation, Bit 4 = Automatic gain.
class MicdropFilters {
  final bool noiseSuppression;
  final bool echoCancellation;
  final bool autoGainControl;

  const MicdropFilters({
    this.noiseSuppression = false,
    this.echoCancellation = false,
    this.autoGainControl = false,
  });

  factory MicdropFilters.fromBits(int bits) => MicdropFilters(
        noiseSuppression: (bits & 1) != 0,
        echoCancellation: (bits & 2) != 0,
        autoGainControl: (bits & 4) != 0,
      );

  int toBits() =>
      (noiseSuppression ? 1 : 0) |
      (echoCancellation ? 2 : 0) |
      (autoGainControl ? 4 : 0);

  int get activeCount =>
      (noiseSuppression ? 1 : 0) +
      (echoCancellation ? 1 : 0) +
      (autoGainControl ? 1 : 0);

  MicdropFilters copyWith({
    bool? noiseSuppression,
    bool? echoCancellation,
    bool? autoGainControl,
  }) {
    return MicdropFilters(
      noiseSuppression: noiseSuppression ?? this.noiseSuppression,
      echoCancellation: echoCancellation ?? this.echoCancellation,
      autoGainControl: autoGainControl ?? this.autoGainControl,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MicdropFilters &&
          noiseSuppression == other.noiseSuppression &&
          echoCancellation == other.echoCancellation &&
          autoGainControl == other.autoGainControl;

  @override
  int get hashCode => toBits();
}

/// Parses a QR code URL or manual IP[:port] entry into a normalized HTTPS server URI.
/// Returns null if the input is invalid.
Uri? parseServerUri(String raw) {
  var value = raw.trim();
  if (value.isEmpty) return null;

  if (!value.contains('://')) {
    value = 'https://$value';
  }

  final uri = Uri.tryParse(value);
  if (uri == null || uri.host.isEmpty) return null;

  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'https' && scheme != 'http' && scheme != 'wss' && scheme != 'ws') {
    return null;
  }

  final port = uri.hasPort ? uri.port : 8443;
  if (port < 1 || port > 65535) return null;

  return Uri(scheme: 'https', host: uri.host, port: port);
}

/// Builds the exact WebSocket URI (`wss://host:port/audio`) and matching Origin header.
(Uri wsUri, String origin) buildWebSocketTarget(Uri serverUri) {
  final origin = 'https://${serverUri.host}:${serverUri.port}';
  final wsUri = Uri(
    scheme: 'wss',
    host: serverUri.host,
    port: serverUri.port,
    path: '/audio',
  );
  return (wsUri, origin);
}

/// Buffers incoming PCM16 mono bytes into fixed ~10 ms packets (matching `public/capture.js`).
/// Keeps every WebSocket frame safely below the server's 8192-byte limit.
class PcmPacketizer {
  final int packetBytes;
  final BytesBuilder _buffer = BytesBuilder(copy: false);

  PcmPacketizer({required int sampleRate})
      : packetBytes = min(
          4096,
          max(160, (sampleRate / 100).round() * 2),
        );

  /// Feeds raw PCM16 little-endian mono bytes and emits fixed-size packets with peak levels [0.0..1.0].
  void add(
    Uint8List chunk,
    void Function(Uint8List packet, double peak) onPacket,
  ) {
    if (chunk.isEmpty) return;
    _buffer.add(chunk);

    if (_buffer.length < packetBytes) return;

    final all = _buffer.takeBytes();
    var offset = 0;
    while (offset + packetBytes <= all.length) {
      final packet = Uint8List.sublistView(all, offset, offset + packetBytes);
      onPacket(Uint8List.fromList(packet), computePcm16Peak(packet));
      offset += packetBytes;
    }
    if (offset < all.length) {
      _buffer.add(Uint8List.sublistView(all, offset));
    }
  }

  void clear() {
    _buffer.clear();
  }
}

/// Computes peak amplitude in [0.0, 1.0] for little-endian signed 16-bit PCM bytes.
double computePcm16Peak(Uint8List bytes) {
  final byteData = ByteData.sublistView(bytes);
  var peak = 0;
  final len = bytes.length & ~1;
  for (var i = 0; i < len; i += 2) {
    final sample = byteData.getInt16(i, Endian.little).abs();
    if (sample > peak) peak = sample;
  }
  return min(1.0, peak / 32768.0);
}
