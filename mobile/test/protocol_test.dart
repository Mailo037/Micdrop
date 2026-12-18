import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:micdrop_mobile/protocol.dart';

void main() {
  group('parseServerUri', () {
    test('parses full https URL from desktop QR code', () {
      final uri = parseServerUri('https://192.168.1.42:8443/');
      expect(uri, isNotNull);
      expect(uri!.scheme, 'https');
      expect(uri.host, '192.168.1.42');
      expect(uri.port, 8443);
    });

    test('adds default https scheme and 8443 port for bare IP', () {
      final uri = parseServerUri('192.168.0.15');
      expect(uri, isNotNull);
      expect(uri.toString(), 'https://192.168.0.15:8443');
    });

    test('preserves fallback port 8444', () {
      final uri = parseServerUri('10.0.0.5:8444');
      expect(uri, isNotNull);
      expect(uri!.port, 8444);
    });

    test('rejects empty or invalid input', () {
      expect(parseServerUri(''), isNull);
      expect(parseServerUri('   '), isNull);
      expect(parseServerUri('ftp://192.168.1.1:8443'), isNull);
    });
  });

  group('buildWebSocketTarget', () {
    test('builds wss /audio URI and exact Origin without trailing slash', () {
      final server = parseServerUri('https://192.168.1.42:8443/')!;
      final (wsUri, origin) = buildWebSocketTarget(server);
      expect(wsUri.toString(), 'wss://192.168.1.42:8443/audio');
      expect(origin, 'https://192.168.1.42:8443');
    });
  });

  group('MicdropFilters', () {
    test('bitmask matches desktop server and web client', () {
      const f = MicdropFilters(
        noiseSuppression: true,
        echoCancellation: false,
        autoGainControl: true,
      );
      expect(f.toBits(), 5);
      expect(MicdropFilters.fromBits(5), f);
      expect(f.activeCount, 2);
    });
  });

  group('PcmPacketizer', () {
    test('chunks 48kHz PCM16 into 960-byte (10ms) frames with peak', () {
      final packetizer = PcmPacketizer(sampleRate: 48000);
      expect(packetizer.packetBytes, 960);

      // Build 2400 bytes = 2.5 packets (should emit 2 packets, buffer 480 bytes).
      final input = Uint8List(2400);
      final bd = ByteData.sublistView(input);
      bd.setInt16(0, 16384, Endian.little); // 0.5 peak in first packet
      bd.setInt16(960, -32768, Endian.little); // 1.0 peak in second packet

      final packets = <(Uint8List, double)>[];
      packetizer.add(input, (p, peak) => packets.add((p, peak)));

      expect(packets.length, 2);
      expect(packets[0].$1.length, 960);
      expect(packets[0].$2, closeTo(0.5, 0.001));
      expect(packets[1].$1.length, 960);
      expect(packets[1].$2, closeTo(1.0, 0.001));
    });
  });
}
