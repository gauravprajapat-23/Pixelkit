import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pixelkit/features/compressor/compressor_engine.dart';

img.Image raster({bool alpha = false}) {
  final image = img.Image(width: 64, height: 32, numChannels: alpha ? 4 : 3);
  for (final p in image) {
    p.setRgba(p.x < 32 ? 240 : 15, p.y, p.x < 32 ? 15 : 240, alpha ? 120 : 255);
  }
  return image;
}

Matcher failure(CompressionError code) =>
    throwsA(isA<CompressionException>().having((e) => e.code, 'code', code));

void main() {
  test(
    'PNG stays lossless; actual sizes, alpha, metadata and source verified',
    () {
      final source = img.encodePng(
        raster(alpha: true)..textData = {'private': 'test'},
      );
      final original = Uint8List.fromList(source);
      final out = compressImage(
        source,
        const CompressionOptions(targetBytes: 1),
      );
      final reopened = img.decodePng(out.bytes)!;
      expect(out.format, CompressionFormat.png);
      expect(out.originalBytes, source.length);
      expect(out.outputBytes, out.bytes.length);
      expect(out.qualityUsed, isNull);
      expect(out.targetMet, isFalse);
      expect(reopened.getPixel(2, 2).a, 120);
      expect(reopened.textData, anyOf(isNull, isEmpty));
      expect(source, orderedEquals(original));
    },
  );

  test('JPEG orientation applied once and EXIF removed', () {
    final portrait = raster()..exif.imageIfd.orientation = 6;
    final input = img.encodeJpg(portrait, quality: 95);
    final out = compressImage(input, const CompressionOptions(quality: 90));
    final reopened = img.decodeJpg(out.bytes)!;
    expect((out.width, out.height), (32, 64));
    expect((reopened.width, reopened.height), (32, 64));
    expect(reopened.getPixel(12, 10).r, greaterThan(180));
    expect(reopened.getPixel(12, 54).b, greaterThan(180));
    expect(reopened.exif.imageIfd.orientation, isNull);
    expect(out.qualityUsed, 90);
  });

  test('WebP preserves alpha and applies requested quality', () {
    final source = img.encodeWebP(raster(alpha: true));
    final out = compressImage(source, const CompressionOptions(quality: 44));
    expect(out.mimeType, 'image/webp');
    expect(out.qualityUsed, 44);
    expect((out.width, out.height), (64, 32));
    expect(img.decodeWebP(out.bytes)!.getPixel(2, 2).a, 120);
  });

  test('target outcome reports the actual output not a promised estimate', () {
    final source = img.encodeJpg(raster());
    final standard = compressImage(
      source,
      const CompressionOptions(quality: 82),
    );
    final fitting = compressImage(
      source,
      CompressionOptions(quality: 82, targetBytes: standard.outputBytes),
    );
    final missed = compressImage(
      source,
      const CompressionOptions(quality: 82, targetBytes: 1),
    );
    expect(fitting.qualityUsed, 82);
    expect(fitting.targetMet, isTrue);
    expect(missed.targetMet, isFalse);
    expect(missed.qualityUsed, inInclusiveRange(1, 82));
    expect(missed.outputBytes, lessThanOrEqualTo(standard.outputBytes));
  });

  test('rejects huge dimensions, unsupported contents and truncation', () {
    final input = img.encodePng(raster());
    final huge = Uint8List.fromList(input);
    ByteData.sublistView(huge).setUint32(16, 8193);
    expect(
      () => compressImage(huge, const CompressionOptions()),
      failure(CompressionError.tooManyPixels),
    );
    expect(
      () => compressImage(
        Uint8List.sublistView(input, 0, input.length - 8),
        const CompressionOptions(),
      ),
      failure(CompressionError.corruptInput),
    );
    expect(
      () => compressImage(
        Uint8List.fromList([1, 2, 3]),
        const CompressionOptions(),
      ),
      failure(CompressionError.unsupportedFormat),
    );
    expect(
      () => compressImage(input, const CompressionOptions(quality: 0)),
      failure(CompressionError.invalidOptions),
    );
  });
}
