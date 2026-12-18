import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'protocol.dart';
import 'theme.dart';

class QrScannerPage extends StatefulWidget {
  const QrScannerPage({super.key});

  @override
  State<QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<QrScannerPage> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _handled = false;
  bool _torchOn = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw == null) continue;
      final parsed = parseServerUri(raw);
      if (parsed != null) {
        _handled = true;
        Navigator.of(context).pop(parsed.toString());
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MicdropColors.bg,
      appBar: AppBar(
        title: const Text('Scan PC QR code', style: TextStyle(fontSize: 16)),
        actions: [
          IconButton(
            tooltip: 'Toggle flash',
            onPressed: () async {
              await _controller.toggleTorch();
              setState(() => _torchOn = !_torchOn);
            },
            icon: Icon(
              _torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
              color: _torchOn ? MicdropColors.accent : MicdropColors.fg,
            ),
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
          ),
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: MicdropColors.accent.withValues(alpha: 0.9),
                  width: 2.5,
                ),
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 40,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: MicdropColors.bg.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: MicdropColors.line),
              ),
              child: const Text(
                'Point at the QR code shown in Micdrop on your PC.\nBoth devices must be on the same Wi-Fi.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: MicdropColors.fg,
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
