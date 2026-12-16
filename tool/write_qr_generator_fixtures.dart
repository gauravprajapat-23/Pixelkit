// Smoke-test actual app QR PNG bytes with an independent host scanner:
//
//   dart run tool/write_qr_generator_fixtures.dart "$OUT"
//   python3 tool/photo_qr/verify_qr.py "$OUT"
//
// Requires Pillow and libzbar only for the independent host check. They are
// not dependencies of the application.
import 'dart:convert';
import 'dart:io';

import 'package:pixelkit/features/qr_generator/qr_generator_engine.dart';

void main(List<String> args) {
  if (args.length != 1 || args.single.isEmpty) {
    stderr.writeln('Usage: dart run tool/write_qr_generator_fixtures.dart DIR');
    exitCode = 64;
    return;
  }
  final dir = Directory(args.single)..createSync(recursive: true);
  const texts = <String, String>{
    'plain': 'PixelKit keeps QR creation offline.',
    'url': 'https://example.com/QR?a=one%20two&b=3#mark',
    'unicode': 'नमस्ते गौरव ☕ café こんにちは 👋',
    'whitespace': '  PixelKit: line 1\nline 2  ',
  };
  for (final entry in texts.entries) {
    // Use an odd output size to exercise uneven spare border space.
    final code = generateQrPng(entry.value, sizePx: 513);
    File('${dir.path}/${entry.key}.png').writeAsBytesSync(code.bytes);
  }
  File('${dir.path}/qr-expected.json').writeAsStringSync(jsonEncode(texts));
}
