import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

final class WatermarkTextException implements Exception {
  const WatermarkTextException();
}

/// Renders only the user's text, with transparent surroundings. Uses the
/// device's default fonts rather than bundling third-party font files.
Future<Uint8List> renderWatermarkText(
  String input, {
  required TextDirection direction,
}) async {
  final text = input.trim();
  if (text.isEmpty || text.runes.length > 120) {
    throw const WatermarkTextException();
  }
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: const TextStyle(
        color: Color(0xffffffff),
        fontSize: 52,
        fontWeight: FontWeight.w700,
        shadows: [
          Shadow(color: Color(0xdd000000), offset: Offset(1, 2), blurRadius: 4),
        ],
      ),
    ),
    textDirection: direction,
    textWidthBasis: TextWidthBasis.longestLine,
    maxLines: 2,
  );
  try {
    painter.layout(maxWidth: 920);
    if (painter.didExceedMaxLines) throw const WatermarkTextException();
    final recorder = ui.PictureRecorder();
    const inset = 10.0;
    final canvas = Canvas(recorder);
    painter.paint(canvas, const Offset(inset, inset));
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(
        (painter.width + 2 * inset).ceil(),
        (painter.height + 2 * inset).ceil(),
      );
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) throw const WatermarkTextException();
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  } finally {
    painter.dispose();
  }
}
