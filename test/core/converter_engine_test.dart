import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pixelkit/features/compressor/compressor_engine.dart';
import 'package:pixelkit/features/converter/converter_engine.dart';

img.Image opaque() {
  final image = img.Image(width: 48, height: 24, numChannels: 3);
  for (final p in image) {
    p.setRgb(p.x < 24 ? 240 : 15, 30, p.x < 24 ? 15 : 240);
  }
  return image;
}

img.Image withAlpha() {
  final image = img.Image(width: 72, height: 24, numChannels: 4);
  for (final p in image) {
    p.setRgba(
      230,
      5,
      10,
      p.x < 24
          ? 0
          : p.x < 48
          ? 120
          : 255,
    );
  }
  return image;
}

Matcher failure(ConversionError code) =>
    throwsA(isA<ConversionException>().having((e) => e.code, 'code', code));

void main() {
  test('JPEG EXIF orientation is applied once, then removed in PNG export', () {
    final source = img.encodeJpg(opaque()..exif.imageIfd.orientation = 6);
    final copy = Uint8List.fromList(source);
    final made = convertImage(
      source,
      const ConversionOptions(format: CompressionFormat.png),
    );
    expect(made.sourceFormat, CompressionFormat.jpeg);
    expect(made.format, CompressionFormat.png);
    expect(made.mimeType, 'image/png');
    expect(made.extension, 'png');
    expect(made.qualityUsed, isNull);
    expect(made.lossless, isTrue);
    expect(made.originalBytes, source.length);
    expect(made.outputBytes, made.bytes.length);
    final reopened = img.decodePng(made.bytes)!;
    expect((made.width, made.height), (24, 48));
    expect((reopened.width, reopened.height), (24, 48));
    expect(reopened.getPixel(10, 4).r, greaterThan(180));
    expect(reopened.getPixel(10, 43).b, greaterThan(180));
    expect(reopened.exif.imageIfd.orientation, isNull);
    expect(source, orderedEquals(copy));
  });

  test(
    'PNG to JPEG requires explicit matte only when there is transparency',
    () {
      final png = img.encodePng(withAlpha());
      expect(
        () => convertImage(
          png,
          const ConversionOptions(format: CompressionFormat.jpeg),
        ),
        failure(ConversionError.matteRequired),
      );
      final opaqueRgba = withAlpha();
      for (final p in opaqueRgba) {
        p.a = 255;
      }
      final opaqueMade = convertImage(
        img.encodePng(opaqueRgba),
        const ConversionOptions(format: CompressionFormat.jpeg),
      );
      expect(opaqueMade.transparencyFlattened, isFalse);
    },
  );

  test(
    'white matte composites both transparent and partially transparent pixels',
    () {
      final source = img.encodePng(withAlpha());
      final made = convertImage(
        source,
        const ConversionOptions(
          format: CompressionFormat.jpeg,
          quality: 97,
          jpegMatte: ConversionMatte.white,
        ),
      );
      expect(made.mimeType, 'image/jpeg');
      expect(made.extension, 'jpg');
      expect(made.transparencyFlattened, isTrue);
      expect(made.qualityUsed, 97);
      expect(made.lossless, isFalse);
      final reopened = img.decodeJpg(made.bytes)!;
      expect((reopened.width, reopened.height), (72, 24));
      for (final value in [
        reopened.getPixel(10, 12).r,
        reopened.getPixel(10, 12).g,
        reopened.getPixel(10, 12).b,
      ]) {
        expect(value, greaterThan(249));
      }
      expect(reopened.getPixel(36, 12).r, closeTo(243, 8));
      expect(reopened.getPixel(36, 12).g, closeTo(137, 8));
      expect(reopened.getPixel(36, 12).b, closeTo(140, 8));
      expect(reopened.getPixel(62, 12).g, lessThan(20));
    },
  );

  test('PNG and WebP round-trip all alpha levels without user metadata', () {
    final input = img.encodePng(
      withAlpha()..textData = {'test-private': 'fixture'},
    );
    final webp = convertImage(
      input,
      const ConversionOptions(format: CompressionFormat.webp, quality: 65),
    );
    expect(webp.mimeType, 'image/webp');
    expect(webp.extension, 'webp');
    expect(webp.qualityUsed, 65);
    expect(webp.transparencyFlattened, isFalse);
    final decodedWebP = img.decodeWebP(webp.bytes)!;
    expect((decodedWebP.width, decodedWebP.height), (72, 24));
    final png = convertImage(
      webp.bytes,
      const ConversionOptions(format: CompressionFormat.png),
    );
    expect(png.sourceFormat, CompressionFormat.webp);
    final decodedPng = img.decodePng(png.bytes)!;
    for (final dest in [decodedWebP, decodedPng]) {
      expect(dest.getPixel(8, 12).a, 0);
      expect(dest.getPixel(36, 12).a, 120);
      expect(dest.getPixel(61, 12).a, 255);
      expect(dest.textData, anyOf(isNull, isEmpty));
    }
  });

  test('grayscale PNG remains neutral when encoded as JPEG or WebP', () {
    final gray = img.Image(width: 20, height: 20, numChannels: 1);
    for (final pixel in gray) {
      pixel.r = 140;
    }
    final input = img.encodePng(gray);
    for (final format in [CompressionFormat.jpeg, CompressionFormat.webp]) {
      final converted = convertImage(input, ConversionOptions(format: format));
      final actual = img.decodeImage(converted.bytes)!.getPixel(5, 5);
      expect(actual.r, closeTo(140, 8));
      expect(actual.g, closeTo(140, 8));
      expect(actual.b, closeTo(140, 8));
    }
  });

  test('PNG text and known color metadata are reported and stripped', () {
    final image = opaque()..textData = {'private': 'example'};
    final png = img.encodePng(image);
    final encoded = img.encodePng(
      image
        ..iccProfile = img.IccProfile(
          'fixture',
          img.IccProfileCompression.none,
          Uint8List.fromList([1, 2, 3]),
        ),
    );
    expect(png.length, lessThan(encoded.length));
    final out = convertImage(
      encoded,
      const ConversionOptions(format: CompressionFormat.png),
    );
    expect(out.colorProfileRemoved, isTrue);
    final reopened = img.decodePng(out.bytes)!;
    expect(reopened.textData, anyOf(isNull, isEmpty));
    expect(reopened.iccProfile, isNull);
  });

  test('fails safely on unsupported, truncated, huge and invalid settings', () {
    final source = img.encodePng(opaque());
    const choice = ConversionOptions(format: CompressionFormat.webp);
    final huge = Uint8List.fromList(source);
    ByteData.sublistView(huge).setUint32(16, 8193);
    expect(
      () => convertImage(huge, choice),
      failure(ConversionError.tooManyPixels),
    );
    expect(
      () => convertImage(Uint8List(32 * 1024 * 1024 + 1), choice),
      failure(ConversionError.inputTooLarge),
    );
    expect(
      () => convertImage(Uint8List.fromList([0, 1, 2]), choice),
      failure(ConversionError.unsupportedFormat),
    );
    expect(
      () => convertImage(
        Uint8List.sublistView(source, 0, source.length - 4),
        choice,
      ),
      failure(ConversionError.corruptInput),
    );
    expect(
      () => convertImage(
        source,
        const ConversionOptions(format: CompressionFormat.jpeg, quality: 0),
      ),
      failure(ConversionError.invalidOptions),
    );
  });

  test('does not silently flatten animation or high-bit-depth input', () {
    final source = img.encodePng(opaque());
    const choice = ConversionOptions(format: CompressionFormat.jpeg);
    final animated = Uint8List.fromList(source)
      ..setRange(37, 41, 'acTL'.codeUnits);
    final highBitDepth = Uint8List.fromList(source)..[24] = 16;
    expect(
      () => convertImage(animated, choice),
      failure(ConversionError.unsupportedImage),
    );
    expect(
      () => convertImage(highBitDepth, choice),
      failure(ConversionError.unsupportedImage),
    );
  });
}
