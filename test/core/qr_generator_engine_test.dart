import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pixelkit/features/qr_generator/qr_generator_engine.dart';

Matcher failure(QrGeneratorError code) =>
    throwsA(isA<QrGeneratorException>().having((e) => e.code, 'code', code));

void main() {
  test(
    'exports a real square PNG with integer modules and clear quiet edges',
    () {
      final made = generateQrPng('PixelKit', sizePx: 301);
      expect((made.width, made.height, made.sizePx), (301, 301, 301));
      expect(made.mimeType, 'image/png');
      expect(made.extension, 'png');
      expect(made.moduleCount, 4 * made.version + 17);
      expect(made.modulePixels, greaterThanOrEqualTo(qrMinModulePx));
      expect(made.quietZonePixels, greaterThanOrEqualTo(4 * made.modulePixels));
      expect(made.outputBytes, made.bytes.lengthInBytes);
      final opened = img.decodePng(made.bytes)!;
      expect((opened.width, opened.height), (301, 301));
      expect(opened.numChannels, 1);
      final q = made.quietZonePixels;
      final s = made.modulePixels;
      expect(opened.getPixel(q - 1, q + s).r, 255);
      expect(opened.getPixel(q, q).r, 0);
      expect(opened.getPixel(q + s, q + s).r, 255);
      expect(opened.getPixel(q + s * 2, q + s * 2).r, 0);
      expect(opened.getPixel(300, 300).r, 255);
      expect(opened.toUint8List().every((b) => b == 0 || b == 255), isTrue);
    },
  );

  test('preserves exact nonempty Unicode and surrounding spaces as UTF-8', () {
    const payload = ' नमस्ते ☕ café こんにちは 👋\n';
    final made = generateQrCode(payload, const QrGeneratorOptions());
    expect(made.payloadBytes, utf8.encode(payload).length);
    expect((made.width, made.height), (512, 512));
    // Exactly one character removal changes encoded output.
    expect(
      made.bytes,
      isNot(orderedEquals(generateQrPng(payload.trim(), sizePx: 512).bytes)),
    );
  });

  test('encodes URL and plain text without rewriting or classifying it', () {
    const url = 'https://example.com/a%20b?text=Hi%20Gaurav#part';
    final made = generateQrPng(url, sizePx: 512);
    expect(made.payloadBytes, url.length);
    expect(made.bytes, orderedEquals(generateQrPng(url, sizePx: 512).bytes));
    expect(
      made.bytes,
      isNot(orderedEquals(generateQrPng(url.toLowerCase(), sizePx: 512).bytes)),
    );
  });

  test('specified sizes are exact including the lower and upper caps', () {
    for (final size in [qrMinSizePx, qrMaxSizePx]) {
      final made = generateQrPng('check', sizePx: size);
      expect((made.width, made.height), (size, size));
      expect(
        made.quietZonePixels >= qrQuietZoneModules * made.modulePixels,
        isTrue,
      );
    }
    expect(
      () => generateQrPng('q', sizePx: qrMaxSizePx + 1),
      failure(QrGeneratorError.invalidSize),
    );
    expect(
      () => generateQrPng('q', sizePx: qrMinSizePx - 1),
      failure(QrGeneratorError.invalidSize),
    );
  });

  test('the same payload can require a larger render canvas', () {
    final long = 'a' * qrMaxPayloadBytes;
    expect(
      () => generateQrPng(long, sizePx: qrMinSizePx),
      throwsA(
        isA<QrGeneratorException>()
            .having((e) => e.code, 'code', QrGeneratorError.invalidSize)
            .having((e) => e.minimumSizePx, 'minimum px', greaterThan(128)),
      ),
    );
    final made = generateQrPng(long, sizePx: 512);
    expect(made.payloadBytes, qrMaxPayloadBytes);
    expect(made.modulePixels, greaterThanOrEqualTo(qrMinModulePx));
  });

  test(
    'rejects blank, unsupported or byte-overflowing text without replacement',
    () {
      for (final empty in ['', ' \n\t']) {
        expect(
          () => generateQrPng(empty, sizePx: 512),
          failure(QrGeneratorError.blank),
        );
      }
      for (final invalid in [String.fromCharCode(0xd800), 'test\u0000abc']) {
        expect(
          () => generateQrPng(invalid, sizePx: 512),
          failure(QrGeneratorError.unsupportedText),
        );
      }
      expect(
        () => generateQrPng('ह' * 342, sizePx: 512),
        failure(QrGeneratorError.tooLong),
      );
      expect(
        () => generateQrPng('a' * 1025, sizePx: 512),
        failure(QrGeneratorError.tooLong),
      );
    },
  );
}
