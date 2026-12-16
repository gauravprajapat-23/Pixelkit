import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as im;
import 'package:qr/qr.dart';

void check(bool value, String label) {
  if (!value) throw StateError('FAIL $label');
  stdout.writeln('PASS $label');
}

List<int> rgba(im.Pixel p) => [
  p.r.toInt(),
  p.g.toInt(),
  p.b.toInt(),
  p.a.toInt(),
];

bool same(im.Image a, im.Image b) =>
    a.width == b.width &&
    a.height == b.height &&
    a.every((p) => rgba(p).join(',') == rgba(b.getPixel(p.x, p.y)).join(','));

void main(List<String> args) {
  final out = Directory(args.single)..createSync(recursive: true);
  final source = im.Image(width: 17, height: 13, numChannels: 4);
  for (final p in source) {
    p.setRgba(
      p.x * 11,
      p.y * 13,
      (p.x + p.y) * 7,
      1 + (p.x * 9 + p.y * 7) % 255,
    );
  }
  check(same(source, im.decodePng(im.encodePng(source))!), 'RGBA PNG pixels');
  check(
    same(source, im.decodeWebP(im.encodeWebP(source))!),
    'RGBA lossless WebP pixels',
  );
  final flat = im.Image(width: 160, height: 120, numChannels: 3);
  final painted = im.copyResize(source, width: 160, height: 120);
  for (final p in painted) {
    int matte(num c) => ((c * p.a + 255 * (255 - p.a)) / 255).round();
    flat.setPixelRgb(p.x, p.y, matte(p.r), matte(p.g), matte(p.b));
  }
  check(
    im.decodeJpg(im.encodeJpg(flat, quality: 75))!.width == 160,
    'white-matte JPEG reopens',
  );
  check(
    im.decodeWebP(im.encodeWebP(flat, lossless: false, quality: 75))!.height ==
        120,
    'lossy WebP reopens',
  );
  final crop = im.copyCrop(source, x: 2, y: 3, width: 7, height: 5);
  check(
    crop.width == 7 &&
        crop.height == 5 &&
        rgba(crop.getPixel(0, 0)).join(',') ==
            rgba(source.getPixel(2, 3)).join(','),
    'crop dimensions and origin',
  );
  final turn = im.copyRotate(crop, angle: 90);
  check(turn.width == 5 && turn.height == 7, '90-degree dimensions');
  check(
    im.decodeImage(Uint8List.fromList([1, 2, 3])) == null,
    'unrecognized bytes',
  );
  final fixtures = {
    'text': 'Hello PixelKit',
    'url': 'https://example.com/p?q=1',
    'unicode': 'नमस्ते 🎨',
  };
  for (final entry in fixtures.entries) {
    final payload = QrPayload()
      ..addECI(const QrEciValue(26))
      ..addTypedData(Uint8List.fromList(utf8.encode(entry.value)));
    final matrix = QrImage(QrCode(payload: payload));
    const quiet = 4, scale = 8;
    final side = (matrix.moduleCount + 2 * quiet) * scale;
    final bitmap = im.Image(width: side, height: side, numChannels: 3);
    for (final p in bitmap) {
      final row = p.y ~/ scale - quiet, col = p.x ~/ scale - quiet;
      final inside =
          row >= 0 &&
          col >= 0 &&
          row < matrix.moduleCount &&
          col < matrix.moduleCount;
      final v = inside && matrix.isDark(row, col) ? 0 : 255;
      p.setRgb(v, v, v);
    }
    File('${out.path}/${entry.key}.png').writeAsBytesSync(im.encodePng(bitmap));
  }
  File('${out.path}/qr-expected.json').writeAsStringSync(jsonEncode(fixtures));
  stdout.writeln('Generated three QR fixtures for independent decoding.');
}
