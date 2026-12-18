import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:record/record.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'protocol.dart';
import 'storage.dart';

enum MicdropPhase { idle, connecting, pending, live, muted }

class CertificateChange {
  final String hostPort;
  final String previousFingerprint;
  final String newFingerprint;

  const CertificateChange({
    required this.hostPort,
    required this.previousFingerprint,
    required this.newFingerprint,
  });

  String get shortNewFingerprint => _formatFp(newFingerprint);
  String get shortPreviousFingerprint => _formatFp(previousFingerprint);

  static String _formatFp(String hex) {
    final clean = hex.toUpperCase();
    final parts = <String>[];
    for (var i = 0; i < clean.length && i < 16; i += 2) {
      parts.add(clean.substring(i, i + 2));
    }
    return parts.join(':');
  }
}

class MicdropClient extends ChangeNotifier {
  static const _serviceChannel = MethodChannel('de.micdrop.mobile/service');

  final MicdropStorage storage;
  final AudioRecorder _recorder = AudioRecorder();

  MicdropPhase _phase = MicdropPhase.idle;
  String _error = '';
  String _pairingCode = '';
  String _serverUrl = '';
  int _sampleRate = 0;
  double _peak = 0.0;
  MicdropFilters _filters;
  List<InputDevice> _devices = const [];
  InputDevice? _selectedDevice;
  CertificateChange? _pendingCertChange;

  WebSocket? _socket;
  StreamSubscription<dynamic>? _socketSub;
  StreamSubscription<Uint8List>? _audioSub;
  Timer? _heartbeatTimer;
  Timer? _timeoutTimer;
  PcmPacketizer? _packetizer;
  int _sessionGen = 0;
  bool _reconfiguring = false;

  MicdropClient(this.storage)
      : _serverUrl = storage.lastServerUrl,
        _filters = storage.filters;

  MicdropPhase get phase => _phase;
  bool get isLive => _phase == MicdropPhase.live;
  bool get isMuted => _phase == MicdropPhase.muted;
  bool get isActive => isLive || isMuted;
  bool get isBusy =>
      _phase == MicdropPhase.connecting || _phase == MicdropPhase.pending;

  String get error => _error;
  String get pairingCode => _pairingCode;
  String get serverUrl => _serverUrl;
  int get sampleRate => _sampleRate;
  MicdropFilters get filters => _filters;
  List<InputDevice> get devices => _devices;
  InputDevice? get selectedDevice => _selectedDevice;
  CertificateChange? get pendingCertChange => _pendingCertChange;

  String get hostLabel {
    final uri = parseServerUri(_serverUrl);
    if (uri == null) return 'No PC configured';
    return uri.host;
  }

  /// Reads and resets the latest peak amplitude for the UI waveform timer.
  double takePeak() {
    final v = _peak;
    _peak = 0.0;
    return v;
  }

  Future<void> setServerUrl(String raw) async {
    final parsed = parseServerUri(raw);
    if (parsed == null) return;
    _serverUrl = parsed.toString();
    _error = '';
    await storage.setLastServerUrl(_serverUrl);
    notifyListeners();
  }

  Future<void> refreshDevices() async {
    try {
      final list = await _recorder.listInputDevices();
      _devices = list;
      if (_selectedDevice != null &&
          !list.any((d) => d.id == _selectedDevice!.id)) {
        _selectedDevice = null;
      }
      notifyListeners();
    } catch (_) {
      // Ignore if device enumeration is unavailable on a platform/state.
    }
  }

  Future<void> trustPendingCertificateAndReconnect() async {
    final change = _pendingCertChange;
    if (change == null) return;
    await storage.setPinnedFingerprint(change.hostPort, change.newFingerprint);
    _pendingCertChange = null;
    _error = '';
    notifyListeners();
    await connect();
  }

  void dismissPendingCertificate() {
    _pendingCertChange = null;
    notifyListeners();
  }

  Future<void> connect() async {
    final serverUri = parseServerUri(_serverUrl);
    if (serverUri == null) {
      _error = 'Scan the QR code on your PC or enter its address.';
      notifyListeners();
      return;
    }

    // Request microphone permission via the audio recorder plugin (works cleanly on Android & iOS).
    final hasMic = await _recorder.hasPermission();
    if (!hasMic) {
      _error = 'Allow microphone access in your phone settings.';
      notifyListeners();
      return;
    }

    await disconnect(silent: true);
    final gen = ++_sessionGen;
    _phase = MicdropPhase.connecting;
    _error = '';
    _pairingCode = '';
    _pendingCertChange = null;
    notifyListeners();

    final token = await storage.getOrCreateToken();
    final (wsUri, origin) = buildWebSocketTarget(serverUri);
    final hostPort = '${serverUri.host}:${serverUri.port}';

    CertificateChange? detectedMismatch;
    String? newlySeenFingerprint;

    final httpClient = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..badCertificateCallback = (X509Certificate cert, String host, int port) {
        final fp = sha256.convert(cert.der).toString();
        final pinned = storage.getPinnedFingerprint(hostPort);
        if (pinned == null) {
          newlySeenFingerprint = fp;
          return true; // Trust on first use for local self-signed PC cert.
        }
        if (pinned == fp) {
          return true;
        }
        detectedMismatch = CertificateChange(
          hostPort: hostPort,
          previousFingerprint: pinned,
          newFingerprint: fp,
        );
        return false;
      };

    _timeoutTimer = Timer(const Duration(seconds: 8), () {
      if (gen == _sessionGen && !isActive) {
        _fail('PC not responding. Check your Wi-Fi.');
      }
    });

    try {
      final ws = await WebSocket.connect(
        wsUri.toString(),
        headers: {'Origin': origin},
        customClient: httpClient,
      );

      if (gen != _sessionGen) {
        await ws.close();
        httpClient.close(force: true);
        return;
      }

      if (newlySeenFingerprint != null) {
        await storage.setPinnedFingerprint(hostPort, newlySeenFingerprint!);
      }

      _socket = ws;
      final deviceLabel = _platformDeviceLabel();
      ws.add('$token|$deviceLabel');

      _socketSub = ws.listen(
        (dynamic message) => _handleMessage(gen, message),
        onDone: () {
          if (gen == _sessionGen && _phase != MicdropPhase.idle) {
            _fail(_error.isEmpty ? 'Disconnected.' : _error);
          }
        },
        onError: (_) {
          if (gen == _sessionGen && _phase != MicdropPhase.idle) {
            _fail('Connection lost.');
          }
        },
        cancelOnError: true,
      );
    } catch (e) {
      httpClient.close(force: true);
      if (gen != _sessionGen) return;
      if (detectedMismatch != null) {
        _pendingCertChange = detectedMismatch;
        _fail('PC certificate changed. Confirm to trust the new certificate.');
      } else {
        _fail('Could not reach PC. Check Wi-Fi and address.');
      }
    }
  }

  Future<void> _handleMessage(int gen, dynamic data) async {
    if (gen != _sessionGen || data is! String) return;

    if (data.startsWith('pending:')) {
      _timeoutTimer?.cancel();
      _pairingCode = data.substring(8).toUpperCase();
      _phase = MicdropPhase.pending;
      _error = '';
      notifyListeners();
      _timeoutTimer = Timer(const Duration(seconds: 61), () {
        if (gen == _sessionGen && _phase == MicdropPhase.pending) {
          _fail('Approval expired.');
        }
      });
      return;
    }

    if (data.startsWith('filters:')) {
      final bits = int.tryParse(data.substring(8));
      if (bits != null) {
        await updateFilters(MicdropFilters.fromBits(bits), fromRemote: true);
      }
      return;
    }

    if (data == 'denied') {
      _fail('Access denied. Check Devices on your PC.');
      return;
    }
    if (data == 'busy') {
      _fail('PC busy. Disconnect the other device.');
      return;
    }
    if (data == 'output') {
      _fail('Choose an available audio output on your PC.');
      return;
    }

    final rate = int.tryParse(data);
    if (rate != null && rate > 0) {
      _sampleRate = rate;
      _timeoutTimer?.cancel();
      _pairingCode = '';
      await _startAudioCapture(gen, rate);
    }
  }

  Future<void> _startAudioCapture(int gen, int rate) async {
    try {
      await _stopAudioOnly();
      if (gen != _sessionGen) return;

      final packetizer = PcmPacketizer(sampleRate: rate);
      _packetizer = packetizer;

      final config = RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: rate,
        numChannels: 1,
        device: _selectedDevice,
        echoCancel: _filters.echoCancellation,
        noiseSuppress: _filters.noiseSuppression,
        autoGain: _filters.autoGainControl,
        streamBufferSize: packetizer.packetBytes,
        audioInterruption: AudioInterruptionMode.none,
        androidConfig: AndroidRecordConfig(
          audioSource: _filters.activeCount > 0
              ? AndroidAudioSource.voiceCommunication
              : AndroidAudioSource.mic,
          audioManagerMode: _filters.activeCount > 0
              ? AudioManagerMode.modeInCommunication
              : AudioManagerMode.modeNormal,
        ),
      );

      final stream = await _recorder.startStream(config);
      if (gen != _sessionGen) {
        await _recorder.stop();
        return;
      }

      _audioSub = stream.listen(
        (Uint8List chunk) {
          if (gen != _sessionGen || _socket == null) return;
          packetizer.add(chunk, (packet, peak) {
            if (_phase == MicdropPhase.live && _socket?.readyState == WebSocket.open) {
              _socket!.add(packet);
              if (peak > _peak) _peak = peak;
            }
          });
        },
        onError: (_) {
          if (gen == _sessionGen) {
            _fail('Microphone stream interrupted.');
          }
        },
      );

      if (_phase != MicdropPhase.muted) {
        _phase = MicdropPhase.live;
      }
      _error = '';

      _heartbeatTimer?.cancel();
      _heartbeatTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        if (_socket?.readyState == WebSocket.open) {
          _socket!.add('ping');
        }
      });

      _reportFilters();
      await _startBackgroundSupport();
      await refreshDevices();
      notifyListeners();
    } catch (e) {
      if (gen == _sessionGen) {
        _fail('Microphone could not start. Try another input or filter.');
      }
    }
  }

  Future<void> toggleMute() async {
    if (!isActive || _socket?.readyState != WebSocket.open) return;
    if (_phase == MicdropPhase.live) {
      _phase = MicdropPhase.muted;
      _peak = 0.0;
      _socket!.add('mute');
    } else {
      _phase = MicdropPhase.live;
      _socket!.add('live');
    }
    notifyListeners();
  }

  Future<void> updateFilters(
    MicdropFilters next, {
    bool fromRemote = false,
  }) async {
    if (_reconfiguring) return;
    if (next == _filters && !fromRemote) return;
    _filters = next;
    await storage.setFilters(next);
    notifyListeners();

    if (isActive && _sampleRate > 0) {
      _reconfiguring = true;
      try {
        await _startAudioCapture(_sessionGen, _sampleRate);
      } finally {
        _reconfiguring = false;
      }
    }
    _reportFilters();
  }

  Future<void> selectDevice(InputDevice? device) async {
    if (_reconfiguring) return;
    _selectedDevice = device;
    notifyListeners();

    if (isActive && _sampleRate > 0) {
      _reconfiguring = true;
      try {
        await _startAudioCapture(_sessionGen, _sampleRate);
      } finally {
        _reconfiguring = false;
      }
    }
  }

  void _reportFilters() {
    if (_socket?.readyState == WebSocket.open) {
      _socket!.add('filters:${_filters.toBits()}');
    }
  }

  Future<void> disconnect({bool silent = false}) async {
    _sessionGen++;
    _timeoutTimer?.cancel();
    _timeoutTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;

    await _stopAudioOnly();

    await _socketSub?.cancel();
    _socketSub = null;
    try {
      await _socket?.close();
    } catch (_) {}
    _socket = null;

    await _stopBackgroundSupport();

    _phase = MicdropPhase.idle;
    _pairingCode = '';
    _sampleRate = 0;
    _peak = 0.0;
    if (!silent) {
      _error = '';
    }
    notifyListeners();
  }

  void _fail(String message) {
    _error = message;
    disconnect(silent: true);
  }

  Future<void> _stopAudioOnly() async {
    await _audioSub?.cancel();
    _audioSub = null;
    _packetizer?.clear();
    _packetizer = null;
    try {
      if (await _recorder.isRecording()) {
        await _recorder.stop();
      }
    } catch (_) {}
  }

  Future<void> _startBackgroundSupport() async {
    try {
      await WakelockPlus.enable();
    } catch (_) {}
    if (Platform.isAndroid) {
      try {
        await _serviceChannel.invokeMethod('start', {
          'status': 'Live to $hostLabel',
        });
      } catch (_) {}
    }
  }

  Future<void> _stopBackgroundSupport() async {
    try {
      await WakelockPlus.disable();
    } catch (_) {}
    if (Platform.isAndroid) {
      try {
        await _serviceChannel.invokeMethod('stop');
      } catch (_) {}
    }
  }

  String _platformDeviceLabel() {
    if (Platform.isAndroid) return 'Android';
    if (Platform.isIOS) return 'iPhone';
    return 'Browser';
  }

  @override
  void dispose() {
    disconnect(silent: true);
    _recorder.dispose();
    super.dispose();
  }
}
