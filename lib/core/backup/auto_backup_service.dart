import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/chat/history_store.dart';
import '../security/security_service.dart';
import '../memory/memory_service.dart';

/// Automatic backup of everything Nova knows — every conversation plus
/// remembered facts — to a JSON file in the app's external files folder
/// (visible in the Files app under Android/data, copyable to Drive or a
/// computer). Runs when the app goes to background and at most needs no
/// user action; the file doubles as input to Settings → Import backup.
class AutoBackupService {
  AutoBackupService._();

  static const enabledKey = 'nova_auto_backup';
  static const lastRunKey = 'nova_auto_backup_at';
  static const fileName = 'nova_backup.json';

  static Future<Map<String, dynamic>> buildPayload() async {
    final conversations = await HistoryStore.instance.exportAll();
    final memories = await MemoryService.all();
    return {
      'app': 'Nova',
      'exported_at': DateTime.now().toIso8601String(),
      'memories': memories,
      'conversations': conversations,
    };
  }

  /// Best-effort backup; never throws — a failed backup must not take
  /// the app down with it. Returns the file path on success.
  static Future<String?> backupNow() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!(prefs.getBool(enabledKey) ?? true)) return null;
      final payload = await buildPayload();
      final dir = await backupDir();
      if (dir == null) return null;
      await dir.create(recursive: true);
      final file = File('${dir.path}/$fileName');
      // Encrypted by default with the internal device key — the backup
      // folder is world-browsable shared storage, so plaintext chat
      // history must never sit there. Import decrypts transparently
      // with the same key on this device, or by passphrase elsewhere.
      final key = await SecurityService.backupKey();
      final plain = const JsonEncoder.withIndent('  ').convert(payload);
      await file.writeAsString(SecurityService.encryptExport(plain, key));
      await prefs.setInt(lastRunKey, DateTime.now().millisecondsSinceEpoch);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// Backs up only when the previous one is older than [maxAge] — used
  /// at startup so the file never lags more than a day even if the app
  /// is killed before the pause hook fires.
  static Future<void> backupIfStale({
    Duration maxAge = const Duration(hours: 24),
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getInt(lastRunKey) ?? 0;
      final age = DateTime.now().millisecondsSinceEpoch - last;
      if (age > maxAge.inMilliseconds) await backupNow();
    } catch (_) {}
  }

  /// The user-visible backup folder. On Android this is the app's
  /// external files dir (no permission needed, reachable in Files);
  /// elsewhere falls back to documents.
  static Future<Directory?> backupDir() async {
    try {
      if (Platform.isAndroid) {
        final ext = await getExternalStorageDirectory();
        if (ext != null) return Directory('${ext.path}/backups');
      }
      final docs = await getApplicationDocumentsDirectory();
      return Directory('${docs.path}/backups');
    } catch (_) {
      return null;
    }
  }
}
