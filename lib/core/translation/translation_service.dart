import 'package:google_mlkit_language_id/google_mlkit_language_id.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';

/// Offline translation packs: ML Kit downloads compact per-language-pair
/// models (~30MB) on first use of a pair, then translation runs entirely
/// on-device — real translation quality instead of asking the small chat
/// model to improvise. Falls back gracefully: any failure returns null
/// and the caller uses the LLM path.
class TranslationService {
  TranslationService._();

  static final instance = TranslationService._();

  static const _supported = {
    'en': TranslateLanguage.english,
    'fr': TranslateLanguage.french,
    'es': TranslateLanguage.spanish,
    'de': TranslateLanguage.german,
    'it': TranslateLanguage.italian,
    'pt': TranslateLanguage.portuguese,
    'zh': TranslateLanguage.chinese,
    'ja': TranslateLanguage.japanese,
    'ko': TranslateLanguage.korean,
    'ar': TranslateLanguage.arabic,
    'hi': TranslateLanguage.hindi,
    'ru': TranslateLanguage.russian,
    'nl': TranslateLanguage.dutch,
    'pl': TranslateLanguage.polish,
    'uk': TranslateLanguage.ukrainian,
  };

  /// Identify the text's language as a BCP-47-ish short code, null when
  /// undetermined or unsupported by the translator.
  Future<String?> identify(String text) async {
    try {
      final identifier = LanguageIdentifier(confidenceThreshold: 0.5);
      final code = await identifier.identifyLanguage(
        text.length > 500 ? text.substring(0, 500) : text,
      );
      identifier.close();
      if (code == 'und' || !_supported.containsKey(code)) return null;
      return code;
    } catch (_) {
      return null;
    }
  }

  /// Translate [text] into [targetCode] (default English) using the
  /// on-device pack. The first use of a language pair downloads its
  /// model silently — ML Kit handles that itself. Returns null on any
  /// failure so the caller can fall back to the chat model.
  Future<String?> translate(
    String text, {
    String targetCode = 'en',
    String? sourceCode,
  }) async {
    try {
      final src = sourceCode ?? await identify(text);
      if (src == null || src == targetCode) return null;
      final source = _supported[src];
      final target = _supported[targetCode];
      if (source == null || target == null) return null;
      final translator = OnDeviceTranslator(
        sourceLanguage: source,
        targetLanguage: target,
      );
      final out = await translator.translateText(
        text.length > 4000 ? text.substring(0, 4000) : text,
      );
      translator.close();
      return out.isEmpty ? null : out;
    } catch (_) {
      return null;
    }
  }
}
