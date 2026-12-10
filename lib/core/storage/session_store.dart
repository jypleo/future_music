import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Credentials stay in the platform keychain; fake stores are used by tests.
abstract interface class SessionStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

class SecureSessionStore implements SessionStore {
  const SecureSessionStore({this.key = 'netease.session'});
  // Separate app credentials need no shared keychain group or distribution profile.
  static const _storage = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );
  final String key;
  @override
  Future<String?> read() => _storage.read(key: key);
  @override
  Future<void> write(String value) => _storage.write(key: key, value: value);
  @override
  Future<void> clear() => _storage.delete(key: key);
}
