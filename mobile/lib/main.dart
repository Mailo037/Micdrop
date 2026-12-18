import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:record/record.dart';

import 'micdrop_client.dart';
import 'protocol.dart';
import 'qr_scanner_page.dart';
import 'storage.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: MicdropColors.bg,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  final storage = await MicdropStorage.open();
  runApp(MicdropApp(storage: storage));
}

class MicdropApp extends StatelessWidget {
  final MicdropStorage storage;

  const MicdropApp({super.key, required this.storage});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Micdrop',
      debugShowCheckedModeBanner: false,
      theme: buildMicdropTheme(),
      home: MicdropHomePage(storage: storage),
    );
  }
}

class MicdropHomePage extends StatefulWidget {
  final MicdropStorage storage;

  const MicdropHomePage({super.key, required this.storage});

  @override
  State<MicdropHomePage> createState() => _MicdropHomePageState();
}

class _MicdropHomePageState extends State<MicdropHomePage> {
  late final MicdropClient _client;
  final List<double> _bars = List<double>.filled(41, 0.0, growable: true);
  Timer? _waveTimer;
  String _openPanel = ''; // '', 'inputs', 'filters'
  bool _certDialogOpen = false;

  @override
  void initState() {
    super.initState();
    _client = MicdropClient(widget.storage)..addListener(_onClientChanged);
    _waveTimer = Timer.periodic(const Duration(milliseconds: 65), (_) {
      final peak = _client.takePeak();
      final next = math.min(1.0, math.sqrt(peak) * 1.5);
      if (mounted) {
        setState(() {
          _bars.removeAt(0);
          _bars.add(next);
        });
      }
    });
  }

  void _onClientChanged() {
    if (!mounted) return;
    setState(() {});
    if (_client.pendingCertChange != null && !_certDialogOpen) {
      _showCertChangeDialog(_client.pendingCertChange!);
    }
  }

  @override
  void dispose() {
    _waveTimer?.cancel();
    _client.removeListener(_onClientChanged);
    _client.dispose();
    super.dispose();
  }

  Future<void> _scanQr() async {
    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const QrScannerPage()),
    );
    if (scanned != null && scanned.isNotEmpty) {
      await _client.setServerUrl(scanned);
      if (!_client.isActive) {
        await _client.connect();
      }
    }
  }

  Future<void> _showAddressDialog() async {
    final controller = TextEditingController(text: _client.serverUrl);
    String? validationError;

    final result = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('PC Address', style: TextStyle(fontSize: 17)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Enter the address shown in Micdrop on your PC, or scan the QR code.',
                style: TextStyle(color: MicdropColors.sub, fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: InputDecoration(
                  hintText: 'https://192.168.1.10:8443',
                  errorText: validationError,
                ),
                onSubmitted: (value) {
                  final parsed = parseServerUri(value);
                  if (parsed == null) {
                    setDialogState(
                      () => validationError = 'Enter a valid IP or URL.',
                    );
                  } else {
                    Navigator.of(context).pop(parsed.toString());
                  }
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel', style: TextStyle(color: MicdropColors.sub)),
            ),
            FilledButton(
              onPressed: () {
                final parsed = parseServerUri(controller.text);
                if (parsed == null) {
                  setDialogState(
                    () => validationError = 'Enter a valid IP or URL.',
                  );
                } else {
                  Navigator.of(context).pop(parsed.toString());
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (result != null) {
      await _client.setServerUrl(result);
    }
  }

  Future<void> _showCertChangeDialog(CertificateChange change) async {
    _certDialogOpen = true;
    final trust = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('PC Certificate Changed', style: TextStyle(fontSize: 17)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'The certificate for ${change.hostPort} has changed. This happens if Micdrop on your PC was reinstalled or renewed its certificate.',
              style: const TextStyle(color: MicdropColors.sub, fontSize: 13),
            ),
            const SizedBox(height: 12),
            Text(
              'New fingerprint:\n${change.shortNewFingerprint}',
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                color: MicdropColors.fg,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel', style: TextStyle(color: MicdropColors.sub)),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Trust & Connect'),
          ),
        ],
      ),
    );
    _certDialogOpen = false;
    if (trust == true) {
      await _client.trustPendingCertificateAndReconnect();
    } else {
      _client.dismissPendingCertificate();
    }
  }

  void _showAboutDialog() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.asset('assets/icon.png', width: 38, height: 38),
            ),
            const SizedBox(width: 12),
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Micdrop', style: TextStyle(fontSize: 17)),
                Text(
                  'Version 0.2.1',
                  style: TextStyle(fontSize: 12, color: MicdropColors.sub),
                ),
              ],
            ),
          ],
        ),
        content: const Text(
          'Micdrop sends this phone\'s microphone to your PC over your private home network using encrypted local WebSockets. Nothing goes to the internet and nothing is recorded.\n\nNo root certificate installation is required in the native app.',
          style: TextStyle(color: MicdropColors.sub, fontSize: 13, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _onMicButtonPressed() async {
    if (_client.isActive) {
      await _client.toggleMute();
    } else if (_client.isBusy) {
      await _client.disconnect();
    } else if (_client.serverUrl.isEmpty) {
      await _scanQr();
    } else {
      setState(() => _openPanel = '');
      await _client.connect();
    }
  }

  String _headline() {
    switch (_client.phase) {
      case MicdropPhase.live:
        return 'Live';
      case MicdropPhase.muted:
        return 'Muted';
      case MicdropPhase.connecting:
        return 'Connecting…';
      case MicdropPhase.pending:
        return 'Approve on PC';
      case MicdropPhase.idle:
        return _client.serverUrl.isEmpty ? 'Scan the PC code' : 'Start microphone';
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasServer = _client.serverUrl.isNotEmpty;
    final selectedMicLabel =
        _client.selectedDevice?.label ?? 'Default microphone';
    final filterCount = _client.filters.activeCount;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // Top bar
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 0),
              child: Row(
                children: [
                  InkWell(
                    onTap: _client.isActive ? null : _showAddressDialog,
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: _client.isLive
                            ? MicdropColors.tint
                            : MicdropColors.panel,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: _client.isLive
                              ? MicdropColors.accent.withValues(alpha: 0.45)
                              : MicdropColors.line,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.computer_rounded,
                            size: 15,
                            color: _client.isLive
                                ? MicdropColors.accent
                                : MicdropColors.sub,
                          ),
                          const SizedBox(width: 7),
                          Text(
                            _client.hostLabel,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: _client.isLive
                                  ? MicdropColors.accent
                                  : MicdropColors.fg,
                            ),
                          ),
                          if (!_client.isActive) ...[
                            const SizedBox(width: 4),
                            const Icon(
                              Icons.edit_rounded,
                              size: 13,
                              color: MicdropColors.sub,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (!_client.isActive)
                    IconButton(
                      tooltip: 'Scan QR code',
                      onPressed: _scanQr,
                      icon: const Icon(
                        Icons.qr_code_scanner_rounded,
                        color: MicdropColors.fg,
                      ),
                    ),
                  IconButton(
                    tooltip: 'About Micdrop',
                    onPressed: _showAboutDialog,
                    icon: const Icon(
                      Icons.info_outline_rounded,
                      color: MicdropColors.sub,
                    ),
                  ),
                ],
              ),
            ),

            // Main scrollable body
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                child: Column(
                  children: [
                    const SizedBox(height: 24),

                    // Big circular microphone button
                    GestureDetector(
                      onTap: _onMicButtonPressed,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        width: 112,
                        height: 112,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _client.isLive
                              ? MicdropColors.accent
                              : MicdropColors.panel,
                          border: Border.all(
                            color: _client.isLive
                                ? MicdropColors.accent
                                : _client.isMuted
                                    ? MicdropColors.danger
                                    : MicdropColors.line,
                            width: 1.5,
                          ),
                          boxShadow: _client.isLive
                              ? [
                                  BoxShadow(
                                    color: MicdropColors.accent
                                        .withValues(alpha: 0.25),
                                    blurRadius: 28,
                                    spreadRadius: 4,
                                  ),
                                ]
                              : null,
                        ),
                        child: Center(
                          child: _client.isBusy
                              ? const SizedBox(
                                  width: 34,
                                  height: 34,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    color: MicdropColors.accent,
                                  ),
                                )
                              : Icon(
                                  _client.isMuted
                                      ? Icons.mic_off_rounded
                                      : Icons.mic_rounded,
                                  size: 46,
                                  color: _client.isLive
                                      ? MicdropColors.ink
                                      : _client.isMuted
                                          ? MicdropColors.danger
                                          : MicdropColors.fg,
                                ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 18),

                    // Status headline
                    Text(
                      _headline(),
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                        color: MicdropColors.fg,
                      ),
                    ),

                    // Pairing code or error
                    if (_client.phase == MicdropPhase.pending &&
                        _client.pairingCode.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: MicdropColors.tint,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: MicdropColors.accent.withValues(alpha: 0.5),
                          ),
                        ),
                        child: Text(
                          'Confirm ${_client.pairingCode} on your PC',
                          style: const TextStyle(
                            color: MicdropColors.accent,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ),
                    ] else if (_client.error.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: MicdropColors.dangerTint,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          _client.error,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: MicdropColors.danger,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],

                    const SizedBox(height: 22),

                    // Live waveform
                    SizedBox(
                      height: 44,
                      width: double.infinity,
                      child: CustomPaint(
                        painter: _WaveformPainter(
                          bars: _bars,
                          active: _client.isLive,
                        ),
                      ),
                    ),

                    if (_client.isActive && _client.sampleRate > 0) ...[
                      const SizedBox(height: 6),
                      Text(
                        '${(_client.sampleRate / 1000).toStringAsFixed(1)} kHz • PCM16 Mono',
                        style: const TextStyle(
                          color: MicdropColors.sub,
                          fontSize: 12,
                        ),
                      ),
                    ],

                    const SizedBox(height: 26),

                    // Settings container (Input & Audio Filters)
                    Container(
                      decoration: BoxDecoration(
                        color: MicdropColors.panel,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: MicdropColors.line),
                      ),
                      child: Column(
                        children: [
                          // Microphone input row
                          _SettingsRow(
                            icon: Icons.mic_none_rounded,
                            title: selectedMicLabel,
                            expanded: _openPanel == 'inputs',
                            onTap: _client.isBusy
                                ? null
                                : () async {
                                    final opening = _openPanel != 'inputs';
                                    setState(
                                      () => _openPanel = opening ? 'inputs' : '',
                                    );
                                    if (opening) {
                                      await _client.refreshDevices();
                                    }
                                  },
                          ),
                          if (_openPanel == 'inputs') _buildInputsList(),
                          const Divider(height: 1, color: MicdropColors.line),
                          // Audio filters row
                          _SettingsRow(
                            icon: Icons.tune_rounded,
                            title: 'Audio filters',
                            trailing: filterCount > 0 ? '$filterCount on' : 'Off',
                            expanded: _openPanel == 'filters',
                            onTap: () => setState(
                              () => _openPanel =
                                  _openPanel == 'filters' ? '' : 'filters',
                            ),
                          ),
                          if (_openPanel == 'filters') _buildFiltersList(),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),

                    // Disconnect or Scan QR action button
                    if (_client.isActive)
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: MicdropColors.danger,
                            side: const BorderSide(color: MicdropColors.line),
                            backgroundColor: MicdropColors.panel,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: () => _client.disconnect(),
                          child: const Text(
                            'Disconnect',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      )
                    else if (!hasServer)
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: MicdropColors.accent,
                            foregroundColor: MicdropColors.ink,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: _scanQr,
                          icon: const Icon(Icons.qr_code_scanner_rounded),
                          label: const Text(
                            'Scan PC QR code',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),

            // Footer
            const Padding(
              padding: EdgeInsets.only(bottom: 14, top: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.lock_outline_rounded, size: 13, color: MicdropColors.sub),
                  SizedBox(width: 6),
                  Text(
                    'Local and encrypted',
                    style: TextStyle(color: MicdropColors.sub, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInputsList() {
    final choices = <InputDevice?>[null, ..._client.devices];
    return Container(
      color: MicdropColors.side,
      child: Column(
        children: [
          for (final device in choices)
            InkWell(
              onTap: () async {
                await _client.selectDevice(device);
                setState(() => _openPanel = '');
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        device?.label ?? 'Default microphone',
                        style: TextStyle(
                          fontSize: 13.5,
                          color: _client.selectedDevice?.id == device?.id
                              ? MicdropColors.accent
                              : MicdropColors.fg,
                        ),
                      ),
                    ),
                    if (_client.selectedDevice?.id == device?.id)
                      const Icon(
                        Icons.check_rounded,
                        size: 18,
                        color: MicdropColors.accent,
                      ),
                  ],
                ),
              ),
            ),
          if (_client.devices.length < 2)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Only default input available.',
                  style: TextStyle(fontSize: 12, color: MicdropColors.sub),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFiltersList() {
    final f = _client.filters;
    return Container(
      color: MicdropColors.side,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Column(
        children: [
          _FilterSwitch(
            label: 'Noise suppression',
            value: f.noiseSuppression,
            enabled: !_client.isBusy,
            onChanged: (v) =>
                _client.updateFilters(f.copyWith(noiseSuppression: v)),
          ),
          _FilterSwitch(
            label: 'Echo cancellation',
            value: f.echoCancellation,
            enabled: !_client.isBusy,
            onChanged: (v) =>
                _client.updateFilters(f.copyWith(echoCancellation: v)),
          ),
          _FilterSwitch(
            label: 'Automatic gain',
            value: f.autoGainControl,
            enabled: !_client.isBusy,
            onChanged: (v) =>
                _client.updateFilters(f.copyWith(autoGainControl: v)),
          ),
        ],
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? trailing;
  final bool expanded;
  final VoidCallback? onTap;

  const _SettingsRow({
    required this.icon,
    required this.title,
    this.trailing,
    required this.expanded,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Icon(icon, size: 18, color: MicdropColors.sub),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, color: MicdropColors.fg),
              ),
            ),
            if (trailing != null) ...[
              Text(
                trailing!,
                style: const TextStyle(fontSize: 12.5, color: MicdropColors.sub),
              ),
              const SizedBox(width: 6),
            ],
            AnimatedRotation(
              turns: expanded ? 0.5 : 0.0,
              duration: const Duration(milliseconds: 160),
              child: const Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 20,
                color: MicdropColors.sub,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterSwitch extends StatelessWidget {
  final String label;
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  const _FilterSwitch({
    required this.label,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(fontSize: 13.5, color: MicdropColors.fg),
          ),
        ),
        Switch(
          value: value,
          onChanged: enabled ? onChanged : null,
          activeThumbColor: MicdropColors.ink,
          activeTrackColor: MicdropColors.accent,
          inactiveThumbColor: MicdropColors.sub,
          inactiveTrackColor: MicdropColors.panel,
        ),
      ],
    );
  }
}

class _WaveformPainter extends CustomPainter {
  final List<double> bars;
  final bool active;

  _WaveformPainter({required this.bars, required this.active});

  @override
  void paint(Canvas canvas, Size size) {
    final count = bars.length;
    if (count == 0) return;

    final gap = 3.0;
    final barWidth = math.max(2.0, (size.width - gap * (count - 1)) / count);
    final paint = Paint()
      ..color = active ? MicdropColors.accent : MicdropColors.line
      ..style = PaintingStyle.fill;

    for (var i = 0; i < count; i++) {
      final v = bars[i].clamp(0.0, 1.0);
      final h = math.max(4.0, v * size.height);
      final x = i * (barWidth + gap);
      final y = (size.height - h) / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, barWidth, h),
          Radius.circular(barWidth / 2),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) => true;
}
