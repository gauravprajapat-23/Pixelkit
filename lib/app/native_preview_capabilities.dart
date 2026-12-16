import 'package:flutter/services.dart';

/// Availability reports module registration only, not device codec/inference
/// acceptance. Missing/malformed or unavailable channels fail closed.
final class NativePreviewCapabilities {
  const NativePreviewCapabilities({
    this.video = false,
    this.ocr = false,
    this.pdfPages = false,
  });

  final bool video;
  final bool ocr;
  final bool pdfPages;

  static Future<NativePreviewCapabilities> read({
    MethodChannel channel = const MethodChannel('pixelkit/native_preview'),
  }) async {
    try {
      final reply = await channel.invokeMethod<Object?>('capabilities');
      if (reply is! Map<Object?, Object?>) {
        return const NativePreviewCapabilities();
      }
      final video = reply['video'];
      final ocr = reply['ocr'];
      return NativePreviewCapabilities(
        video: video is bool && video,
        ocr: ocr is bool && ocr,
      );
    } on MissingPluginException {
      return const NativePreviewCapabilities();
    } on PlatformException {
      return const NativePreviewCapabilities();
    }
  }
}
