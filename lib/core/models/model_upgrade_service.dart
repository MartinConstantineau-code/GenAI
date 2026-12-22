import 'dart:convert';

import 'package:http/http.dart' as http;

/// Model upgrade path: the repo carries a small JSON manifest of known
/// good models. Nova checks it online and offers any entries the user
/// doesn't have — new releases (e.g. a future Gemma 3n LiteRT-LM build)
/// appear there without an app update.
class ModelUpgradeService {
  ModelUpgradeService._();

  static const manifestUrl =
      'https://raw.githubusercontent.com/MartinConstantineau-code/'
      'genai-assistant/main/docs/models.json';

  /// Full catalog from the manifest, or null when the check itself
  /// failed (offline) — callers distinguish "no upgrades" from
  /// "couldn't check".
  static Future<List<Map<String, dynamic>>?> fetchCatalog() async {
    try {
      final res = await http
          .get(Uri.parse(manifestUrl))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final j = jsonDecode(res.body) as Map<String, dynamic>;
      final models = j['models'];
      if (models is! List) return null;
      return models
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
    } catch (_) {
      return null;
    }
  }

  /// Entries in the catalog whose URL differs from [currentUrl] —
  /// i.e. upgrade/side-grade candidates.
  static Future<List<Map<String, dynamic>>?> upgradesFor(
    String currentUrl,
  ) async {
    final catalog = await fetchCatalog();
    if (catalog == null) return null;
    return catalog.where((m) => m['url'] != currentUrl).toList();
  }
}
