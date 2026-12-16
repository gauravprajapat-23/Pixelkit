import 'package:flutter/services.dart';

import '../files/file_input.dart';

const maxRecognizedTextUnits = 128 * 1024;

enum TextRecognitionError {
  unavailable,
  busy,
  denied,
  inputTooLarge,
  unsupportedImage,
  corruptInput,
  resultTooLong,
  recognitionFailed,
}

final class TextRecognitionException implements Exception {
  const TextRecognitionException(this.code);

  final TextRecognitionError code;

  @override
  String toString() => 'TextRecognitionException(${code.name})';
}

/// Port for the bundled Android Latin recognizer. The caller owns and
/// releases the temporary import; this service persists neither input nor OCR
/// text. A missing Android channel is an explicit unavailable state.
final class TextRecognitionService {
  const TextRecognitionService({
    this._channel = const MethodChannel('pixelkit/text_recognition'),
  });

  final MethodChannel _channel;

  /// Returns null only for a cancelled request, and an empty String when the
  /// initialized recognizer did not detect any text. Unicode and whitespace in
  /// recognized output are not stripped.
  Future<String?> recognize(ImportedImage image) async {
    final result = await _invoke<Object?>('recognize', {'token': image.token});
    if (result == null) return null;
    if (result is! String) {
      throw const TextRecognitionException(
        TextRecognitionError.recognitionFailed,
      );
    }
    if (result.length > maxRecognizedTextUnits) {
      throw const TextRecognitionException(TextRecognitionError.resultTooLong);
    }
    return result;
  }

  /// Marks the current request canceled. An already-running SDK operation may
  /// still have to finish before memory can be safely released. Its result is
  /// discarded and the service does not allow parallel requests.
  Future<void> cancel() => _invoke<void>('cancel');

  Future<T?> _invoke<T>(String method, [Map<String, Object>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      throw const TextRecognitionException(TextRecognitionError.unavailable);
    } on PlatformException catch (error) {
      final code = switch (error.code) {
        'unavailable' => TextRecognitionError.unavailable,
        'busy' => TextRecognitionError.busy,
        'denied' => TextRecognitionError.denied,
        'inputTooLarge' => TextRecognitionError.inputTooLarge,
        'unsupportedImage' => TextRecognitionError.unsupportedImage,
        'corruptInput' => TextRecognitionError.corruptInput,
        'resultTooLong' => TextRecognitionError.resultTooLong,
        _ => TextRecognitionError.recognitionFailed,
      };
      // Do not retain provider paths, text, or native diagnostic messages.
      throw TextRecognitionException(code);
    }
  }
}
