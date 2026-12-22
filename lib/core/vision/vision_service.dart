import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:google_mlkit_commons/google_mlkit_commons.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

/// On-device vision pipelines: OCR text extraction and barcode decoding
/// from a captured photo file. ML Kit models are bundled/downloaded by
/// the plugin itself — no network round-trip, no API key.
class VisionService {
  VisionService._();

  /// Extract all readable text from the photo at [path]. Returns null
  /// when nothing readable is found or recognition fails.
  static Future<String?> extractText(String path) async {
    try {
      final recognizer = TextRecognizer();
      final result = await recognizer.processImage(
        InputImage.fromFilePath(path),
      );
      await recognizer.close();
      final text = result.text.trim();
      return text.isEmpty ? null : text;
    } catch (_) {
      return null;
    }
  }

  /// Decode barcodes/QR codes in the photo. Returns one line per code.
  static Future<List<String>> scanBarcodes(String path) async {
    try {
      final scanner = BarcodeScanner();
      final results = await scanner.processImage(
        InputImage.fromFilePath(path),
      );
      await scanner.close();
      return results
          .map((b) {
            final value = b.displayValue ?? b.rawValue ?? '';
            if (value.isEmpty) return '';
            final type = b.type.name;
            return type == 'text' ? value : type + ': ' + value;
          })
          .where((v) => v.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }
}
