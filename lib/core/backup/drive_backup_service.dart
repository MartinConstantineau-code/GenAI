import 'dart:convert';

import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:shared_preferences/shared_preferences.dart';

import 'auto_backup_service.dart';
import '../../features/chat/history_store.dart';
import '../memory/memory_service.dart';

/// Backup sync to the user's own Google Drive, in the hidden
/// appDataFolder — invisible in their Drive UI, exactly right for
/// machine-managed backups, and the most permissive scope we can ask
/// for (Drive API verification is brutal for wider scopes).
///
/// Requires one-time Google Cloud setup by the user (OAuth consent +
/// Android client with the signing SHA-1) — documented in README.
/// Everything fails silent; cloud backup is strictly additive to the
/// local file backup.
class DriveBackupService {
  DriveBackupService._();

  static final instance = DriveBackupService._();

  static const _scopes = ['https://www.googleapis.com/auth/drive.appdata'];
  static const signedInKey = 'nova_drive_signed_in';
  static const lastSyncKey = 'nova_drive_sync_at';

  bool _initialized = false;
  GoogleSignInAccount? _account;

  Future<void> _init() async {
    if (_initialized) return;
    await GoogleSignIn.instance.initialize();
    _initialized = true;
  }

  Future<bool> get isSignedIn async {
    try {
      await _init();
      if (_account != null) return true;
      final attempt =
          GoogleSignIn.instance.attemptLightweightAuthentication();
      if (attempt != null) _account ??= await attempt;
      return _account != null;
    } catch (_) {
      return false;
    }
  }

  /// Interactive sign-in from the Settings tile. Returns null on
  /// success or an error string for the snackbar.
  Future<String?> signIn() async {
    try {
      await _init();
      _account = await GoogleSignIn.instance.authenticate(
        scopeHint: _scopes,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(signedInKey, true);
      return null;
    } on GoogleSignInException catch (e) {
      return 'Google sign-in failed: ${e.code.name} — check the Cloud '
          'project setup in the README';
    } catch (e) {
      return 'Google sign-in unavailable on this device';
    }
  }

  Future<void> signOut() async {
    try {
      await GoogleSignIn.instance.signOut();
    } catch (_) {}
    _account = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(signedInKey, false);
  }

  Future<drive.DriveApi?> _api() async {
    if (!await isSignedIn) return null;
    final authz = await GoogleSignIn.instance.authorizationClient
        .authorizationForScopes(_scopes);
    if (authz == null) return null;
    return drive.DriveApi(authz.authClient(scopes: _scopes));
  }

  /// Upload the full backup payload into appDataFolder, replacing any
  /// previous copy. Returns null on success or an error string.
  Future<String?> backupNow() async {
    try {
      final api = await _api();
      if (api == null) return 'not signed in';
      final payload = await AutoBackupService.buildPayload();
      final bytes = utf8.encode(jsonEncode(payload));
      final existing = await api.files.list(
        q: "name = 'nova_backup.json'",
        spaces: 'appDataFolder',
      );
      final media = drive.Media(Stream.value(bytes), bytes.length);
      if (existing.files != null && existing.files!.isNotEmpty) {
        await api.files.update(
          drive.File(),
          existing.files!.first.id!,
          uploadMedia: media,
        );
      } else {
        await api.files.create(
          drive.File()
            ..name = 'nova_backup.json'
            ..parents = ['appDataFolder'],
          uploadMedia: media,
        );
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(lastSyncKey, DateTime.now().millisecondsSinceEpoch);
      return null;
    } catch (e) {
      return 'Drive backup failed';
    }
  }

  /// Multi-device sync: download the cloud copy, merge its conversations
  /// and memories into local storage (imports are idempotent — union
  /// semantics, nothing ever deleted), then upload the merged result so
  /// every device converges on the same superset. Returns a summary or
  /// null when sync didn't run.
  static const syncEnabledKey = 'nova_drive_sync_enabled';

  Future<String?> syncNow() async {
    try {
      final remote = await download();
      var mergedConversations = 0;
      var mergedMemories = 0;
      if (remote != null) {
        if (remote['conversations'] is List) {
          mergedConversations = await HistoryStore.instance
              .importAll(remote['conversations'] as List);
        }
        if (remote['memories'] is List) {
          mergedMemories =
              await MemoryService.mergeAll(remote['memories'] as List);
        }
      }
      // Upload back the union — this device may have conversations the
      // cloud copy didn't. Upload failures are non-fatal: the merge is
      // already the valuable half.
      await backupNow();
      return remote == null
          ? 'uploaded'
          : 'merged ' +
              mergedConversations.toString() +
              ' conversations, ' +
              mergedMemories.toString() +
              ' memories';
    } catch (_) {
      return null;
    }
  }

  /// Download the cloud backup. Returns the decoded payload or null.
  static Future<Map<String, dynamic>?> downloadStatic() =>
      instance.download();

  Future<Map<String, dynamic>?> download() async {
    try {
      final api = await _api();
      if (api == null) return null;
      final existing = await api.files.list(
        q: "name = 'nova_backup.json'",
        spaces: 'appDataFolder',
      );
      if (existing.files == null || existing.files!.isEmpty) return null;
      final media = await api.files.get(
        existing.files!.first.id!,
        downloadOptions: drive.DownloadOptions.fullMedia,
      );
      if (media is! drive.Media) return null;
      final chunks = await media.stream.fold<List<int>>(
        [],
        (acc, chunk) => acc..addAll(chunk),
      );
      return jsonDecode(utf8.decode(chunks)) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }
}
