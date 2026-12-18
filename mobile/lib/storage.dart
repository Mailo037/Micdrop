import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import 'protocol.dart';

class MicdropStorage {
  static const _keyToken = 'micdrop.key';
  static const _keyServerUrl = 'micdrop.serverUrl';
  static const _keyFilters = 'micdrop.filters';
  static const _keyCertPrefix = 'micdrop.cert.';

  final SharedPreferences _prefs;

  MicdropStorage(this._prefs);

  static Future<MicdropStorage> open() async {
    final prefs = await SharedPreferences.getInstance();
    return MicdropStorage(prefs);
  }

  /// Returns a persistent 64-hex-char (256-bit) random identity key matching `src/App.svelte`.
  Future<String> getOrCreateToken() async {
    final existing = _prefs.getString(_keyToken);
    if (existing != null && RegExp(r'^[a-f0-9]{64}$').hasMatch(existing)) {
      return existing;
    }
    final rng = Random.secure();
    final token = List.generate(
      32,
      (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await _prefs.setString(_keyToken, token);
    return token;
  }

  String get lastServerUrl => _prefs.getString(_keyServerUrl) ?? '';

  Future<void> setLastServerUrl(String url) =>
      _prefs.setString(_keyServerUrl, url);

  MicdropFilters get filters =>
      MicdropFilters.fromBits(_prefs.getInt(_keyFilters) ?? 0);

  Future<void> setFilters(MicdropFilters filters) =>
      _prefs.setInt(_keyFilters, filters.toBits());

  String? getPinnedFingerprint(String hostPort) =>
      _prefs.getString('$_keyCertPrefix$hostPort');

  Future<void> setPinnedFingerprint(String hostPort, String fingerprint) =>
      _prefs.setString('$_keyCertPrefix$hostPort', fingerprint);
}
