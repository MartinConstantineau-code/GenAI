import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:local_auth/local_auth.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App-lock and encrypted-export helpers. Everything is on-device;
/// the PIN is stored salted+hashed, never in plain text.
class SecurityService {
  static const enabledKey = 'nova_lock_enabled';
  static const pinHashKey = 'nova_lock_pin_hash';
  static const pinSaltKey = 'nova_lock_pin_salt';
  static const biometricKey = 'nova_lock_biometric';

  static Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getBool(enabledKey) ?? false) &&
        (prefs.getString(pinHashKey) ?? '').isNotEmpty;
  }

  static Future<bool> biometricEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(biometricKey) ?? true;
  }

  static String _hash(String pin, String salt) =>
      sha256.convert(utf8.encode('$salt:$pin')).toString();

  static Future<void> setPin(String pin) async {
    final prefs = await SharedPreferences.getInstance();
    final salt = Random.secure().nextInt(1 << 31).toRadixString(16);
    await prefs.setString(pinSaltKey, salt);
    await prefs.setString(pinHashKey, _hash(pin, salt));
    await prefs.setBool(enabledKey, true);
  }

  static Future<bool> checkPin(String pin) async {
    final prefs = await SharedPreferences.getInstance();
    final salt = prefs.getString(pinSaltKey) ?? '';
    final hash = prefs.getString(pinHashKey) ?? '';
    return hash.isNotEmpty && _hash(pin, salt) == hash;
  }

  static Future<void> disable() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(enabledKey, false);
  }

  /// Biometric prompt — returns false when unavailable or cancelled.
  /// Never throws: a broken biometric stack must not lock the user out
  /// of the PIN fallback.
  static Future<bool> tryBiometric() async {
    try {
      final auth = LocalAuthentication();
      if (!await auth.isDeviceSupported()) return false;
      return await auth.authenticate(
        localizedReason: 'Unlock Nova',
        biometricOnly: true,
        persistAcrossBackgrounding: true,
      );
    } catch (_) {
      return false;
    }
  }

  /// Encrypt export JSON with a passphrase. Format: a JSON envelope with
  /// salt + iv + ciphertext, so import can detect it unambiguously.
  static String encryptExport(String plaintext, String passphrase) {
    final salt = List<int>.generate(
      16,
      (_) => Random.secure().nextInt(256),
    );
    final key = enc.Key.fromBase64(
      base64Encode(
        sha256.convert([...salt, ...utf8.encode(passphrase)]).bytes,
      ),
    );
    final iv = enc.IV.fromSecureRandom(16);
    final encrypter = enc.Encrypter(
      enc.AES(key, mode: enc.AESMode.cbc),
    );
    final cipher = encrypter.encrypt(plaintext, iv: iv);
    return jsonEncode({
      'nova_encrypted': true,
      'salt': base64Encode(salt),
      'iv': base64Encode(iv.bytes),
      'data': cipher.base64,
    });
  }

  static bool isEncryptedExport(String content) {
    try {
      final j = jsonDecode(content);
      return j is Map && j['nova_encrypted'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Throws when the passphrase is wrong (ciphertext won't authenticate
  /// as valid UTF-8 JSON — CBC padding failure surfaces as an exception).
  static String decryptExport(String content, String passphrase) {
    final j = jsonDecode(content) as Map<String, dynamic>;
    final salt = base64Decode(j['salt'] as String);
    final key = enc.Key.fromBase64(
      base64Encode(
        sha256.convert([...salt, ...utf8.encode(passphrase)]).bytes,
      ),
    );
    final iv = enc.IV.fromBase64(j['iv'] as String);
    final encrypter = enc.Encrypter(
      enc.AES(key, mode: enc.AESMode.cbc),
    );
    return encrypter.decrypt64(j['data'] as String, iv: iv);
  }

  /// Internal key for encrypted auto-backups: a random passphrase generated
  /// once and kept in app-private preferences. Protects the backup file
  /// against anyone browsing the shared storage folder — the key never
  /// leaves the app's private sandbox.
  static Future<String> backupKey() async {
    final prefs = await SharedPreferences.getInstance();
    var key = prefs.getString('nova_backup_key');
    if (key == null || key.isEmpty) {
      final r = Random.secure();
      key = base64Encode(List<int>.generate(32, (_) => r.nextInt(256)));
      await prefs.setString('nova_backup_key', key);
    }
    return key;
  }

  /// Panic-clear: every trace of user data — database, preferences,
  /// attachments, models stay (they're re-downloadable and huge).
  static Future<void> wipeAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    try {
      final dir = await getApplicationDocumentsDirectory();
      for (final entity in dir.listSync()) {
        final name = entity.path.split('/').last;
        // Keep the models directory — gigabytes of re-download for no
        // privacy gain (model files contain no user data).
        if (name == 'models') continue;
        try {
          if (entity is Directory) {
            entity.deleteSync(recursive: true);
          } else {
            entity.deleteSync();
          }
        } catch (_) {}
      }
    } catch (_) {}
    try {
      final dbDir = await getDatabasesPathSafe();
      if (dbDir != null) {
        for (final f in Directory(dbDir).listSync()) {
          try {
            f.deleteSync(recursive: true);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  static Future<String?> getDatabasesPathSafe() async {
    try {
      // sqflite's path on Android is <app>/databases.
      final dir = await getApplicationDocumentsDirectory();
      final dbDir = Directory('${dir.parent.path}/databases');
      return dbDir.existsSync() ? dbDir.path : null;
    } catch (_) {
      return null;
    }
  }
}
