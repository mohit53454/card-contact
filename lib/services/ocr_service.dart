import 'package:flutter/services.dart';

import 'card_parser.dart';

/// Thrown when a photo could not be read.
class OcrScanException implements Exception {
  OcrScanException(this.message);

  final String message;

  @override
  String toString() => 'OcrScanException: $message';
}

/// Reads text and QR codes from a photo with the phone's own OCR engine:
/// Google ML Kit (bundled, offline) on Android and Apple Vision on iOS.
class CardScanner {
  static const MethodChannel _channel = MethodChannel('card_contacts/ocr');

  /// Loads the OCR models ahead of the first scan. Safe to ignore failures.
  Future<void> warmUp() async {
    try {
      await _channel.invokeMethod<void>('warmUp');
    } on PlatformException {
      // The scan itself will report the problem.
    } on MissingPluginException {
      // iOS reads with Apple Vision, which needs no warm-up.
    }
  }

  Future<OcrPage> scan(String path, {required bool isFront}) async {
    final Map<String, dynamic>? payload;
    try {
      payload = await _channel.invokeMapMethod<String, dynamic>('scanImage', {
        'path': path,
      });
    } on PlatformException catch (error) {
      throw OcrScanException(error.message ?? 'The photo could not be read.');
    } on MissingPluginException {
      throw OcrScanException('Scanning is not available on this device.');
    }
    if (payload == null) {
      throw OcrScanException('The scanner returned no result.');
    }
    final lines = <OcrLine>[];
    final rawLines = payload['lines'];
    if (rawLines is List) {
      for (final item in rawLines) {
        if (item is! Map) continue;
        final text = item['text']?.toString().trim() ?? '';
        if (text.isEmpty) continue;
        lines.add(
          OcrLine(
            text: text,
            left: _toDouble(item['left']),
            top: _toDouble(item['top']),
            right: _toDouble(item['right']),
            bottom: _toDouble(item['bottom']),
            confidence: item['confidence'] == null
                ? null
                : _toDouble(item['confidence']),
          ),
        );
      }
    }
    final rawBarcodes = payload['barcodes'];
    final barcodes = <String>[
      if (rawBarcodes is List)
        for (final code in rawBarcodes)
          if (code is String && code.trim().isNotEmpty) code,
    ];
    return OcrPage(isFront: isFront, lines: lines, barcodes: barcodes);
  }

  static double _toDouble(Object? value) {
    if (value is num) return value.toDouble();
    return 0;
  }
}
