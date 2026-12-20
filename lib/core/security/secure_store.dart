import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../config/telegram_config.dart';
import '../platform/platform_bridge.dart';

/// Abstracts OS-backed secure storage (Apple Keychain, Android Keystore,
/// Windows Credential Manager, Linux libsecret) with an in-memory fallback
/// for headless unit tests.
abstract class KeyValueSecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterKeyValueSecretStore implements KeyValueSecretStore {
  FlutterKeyValueSecretStore([
    FlutterSecureStorage? storage,
    KeyValueSecretStore? fallback,
  ])  : _storage = storage ??
            const FlutterSecureStorage(
              // Use legacy login keychain on macOS so ad-hoc signed builds
              // (without an Apple Developer Team ID / keychain-access-groups)
              // do not fail with OSStatus -34018.
              mOptions: MacOsOptions(usesDataProtectionKeychain: false),
            ),
        _fallback = fallback;

  final FlutterSecureStorage _storage;
  KeyValueSecretStore? _fallback;

  KeyValueSecretStore get _fallbackStore =>
      _fallback ??= createPlatformFallbackSecretStore();

  @override
  Future<String?> read(String key) async {
    try {
      final value = await _storage.read(key: key);
      if (value != null) return value;
    } catch (e) {
      debugPrint('SecureStorage read fallback ($key): $e');
    }
    return _fallbackStore.read(key);
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
      await _fallbackStore.delete(key);
      return;
    } catch (e) {
      debugPrint('SecureStorage write fallback ($key): $e');
    }
    await _fallbackStore.write(key, value);
  }

  @override
  Future<void> delete(String key) async {
    try {
      await _storage.delete(key: key);
    } catch (e) {
      debugPrint('SecureStorage delete fallback ($key): $e');
    }
    await _fallbackStore.delete(key);
  }
}

class MemorySecretStore implements KeyValueSecretStore {
  final Map<String, String> _map = {};

  @override
  Future<String?> read(String key) async => _map[key];

  @override
  Future<void> write(String key, String value) async => _map[key] = value;

  @override
  Future<void> delete(String key) async => _map.remove(key);
}

class SecureAccountRecord {
  const SecureAccountRecord({
    required this.userId,
    required this.displayName,
    required this.phoneNumber,
    required this.isPremium,
    required this.dcId,
    this.isDemo = false,
  });

  final int userId;
  final String displayName;
  final String phoneNumber;
  final bool isPremium;
  final int dcId;
  final bool isDemo;

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'displayName': displayName,
        'phoneNumber': phoneNumber,
        'isPremium': isPremium,
        'dcId': dcId,
        'isDemo': isDemo,
      };

  factory SecureAccountRecord.fromJson(Map<String, dynamic> json) {
    return SecureAccountRecord(
      userId: (json['userId'] as num).toInt(),
      displayName: json['displayName'] as String? ?? 'Telegram User',
      phoneNumber: json['phoneNumber'] as String? ?? '',
      isPremium: json['isPremium'] as bool? ?? false,
      dcId: (json['dcId'] as num?)?.toInt() ?? 2,
      isDemo: json['isDemo'] as bool? ?? false,
    );
  }
}

/// Manages per-account isolated credentials and app-wide preferences in OS secure storage.
class SecureStore {
  SecureStore(this._backend);

  final KeyValueSecretStore _backend;

  static const _kActiveUserId = 'tgramdrive.active_user_id';
  static const _kKnownAccounts = 'tgramdrive.known_accounts';
  static const _kApiId = 'tgramdrive.api_id';
  static const _kApiHash = 'tgramdrive.api_hash';
  static const _kThemePreset = 'tgramdrive.theme_preset';
  static const _kBiometricLock = 'tgramdrive.biometric_lock';
  static const _kCacheLimitMb = 'tgramdrive.cache_limit_mb';
  static const _kWifiOnlyUploads = 'tgramdrive.wifi_only_uploads';
  static const _kParallelWorkers = 'tgramdrive.parallel_workers';

  String _accountKey(int userId, String suffix) =>
      'tgramdrive.account.$userId.$suffix';

  Future<TelegramConfig> loadTelegramConfig() async {
    final idStr = await _backend.read(_kApiId);
    final hash = await _backend.read(_kApiHash);
    final parsedId = int.tryParse(idStr ?? '');
    if (parsedId != null && parsedId > 0 && hash != null && hash.isNotEmpty) {
      return TelegramConfig(apiId: parsedId, apiHash: hash);
    }
    return TelegramConfig.defaults;
  }

  Future<void> saveTelegramConfig(TelegramConfig config) async {
    await _backend.write(_kApiId, config.apiId.toString());
    await _backend.write(_kApiHash, config.apiHash.trim());
  }

  Future<int?> getActiveUserId() async {
    final raw = await _backend.read(_kActiveUserId);
    return raw == null ? null : int.tryParse(raw);
  }

  Future<void> setActiveUserId(int? userId) async {
    if (userId == null) {
      await _backend.delete(_kActiveUserId);
    } else {
      await _backend.write(_kActiveUserId, userId.toString());
    }
  }

  Future<List<SecureAccountRecord>> loadAccounts() async {
    final raw = await _backend.read(_kKnownAccounts);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list
        .map((e) => SecureAccountRecord.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> upsertAccount(SecureAccountRecord account) async {
    final existing = await loadAccounts();
    final filtered = existing.where((a) => a.userId != account.userId).toList();
    filtered.add(account);
    await _backend.write(
      _kKnownAccounts,
      jsonEncode(filtered.map((a) => a.toJson()).toList()),
    );
    await setActiveUserId(account.userId);
  }

  Future<void> removeAccount(int userId) async {
    final existing = await loadAccounts();
    final remaining = existing.where((a) => a.userId != userId).toList();
    await _backend.write(
      _kKnownAccounts,
      jsonEncode(remaining.map((a) => a.toJson()).toList()),
    );
    await _backend.delete(_accountKey(userId, 'session_token'));
    final active = await getActiveUserId();
    if (active == userId) {
      await setActiveUserId(remaining.isNotEmpty ? remaining.first.userId : null);
    }
  }

  Future<void> saveSessionSecret(int userId, String secret) =>
      _backend.write(_accountKey(userId, 'session_token'), secret);

  Future<String?> readSessionSecret(int userId) =>
      _backend.read(_accountKey(userId, 'session_token'));

  Future<String?> readThemePreset() => _backend.read(_kThemePreset);
  Future<void> writeThemePreset(String preset) =>
      _backend.write(_kThemePreset, preset);

  Future<bool> readBiometricLock() async =>
      (await _backend.read(_kBiometricLock)) == 'true';
  Future<void> writeBiometricLock(bool enabled) =>
      _backend.write(_kBiometricLock, enabled.toString());

  Future<int> readCacheLimitMb() async =>
      int.tryParse(await _backend.read(_kCacheLimitMb) ?? '') ?? 2048;
  Future<void> writeCacheLimitMb(int mb) =>
      _backend.write(_kCacheLimitMb, mb.toString());

  Future<bool> readWifiOnlyUploads() async =>
      (await _backend.read(_kWifiOnlyUploads)) != 'false';
  Future<void> writeWifiOnlyUploads(bool val) =>
      _backend.write(_kWifiOnlyUploads, val.toString());

  Future<bool> readParallelWorkers() async =>
      (await _backend.read(_kParallelWorkers)) != 'false';
  Future<void> writeParallelWorkers(bool val) =>
      _backend.write(_kParallelWorkers, val.toString());
}
