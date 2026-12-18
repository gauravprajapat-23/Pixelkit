import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pixelkit/features/compressor/compressor_engine.dart';
import 'package:pixelkit/features/converter/converter_engine.dart';
import 'package:pixelkit/features/filters/filter_engine.dart';

const _warm = FilterSettings(filter: PhotoFilter.warm);

img.Image _pattern(int width, int height) {
  final raster = img.Image(width: width, height: height, numChannels: 4);
  for (final p in raster) {
    p.setRgba(
      (100 + 23 * p.x + 9 * p.y) % 256,
      (150 + 27 * p.x + 31 * p.y) % 256,
      (200 + 19 * p.x + 11 * p.y) % 256,
      (123 + 43 * p.x + 55 * p.y) % 256,
    );
  }
  return raster;
}

List<int> _rgba(img.Pixel pixel) => [
  pixel.r.toInt(),
  pixel.g.toInt(),
  pixel.b.toInt(),
  pixel.a.toInt(),
];

List<List<int>> _grid(img.Image pic) => pic.map(_rgba).toList();

Matcher _failure(ConversionError expected) => throwsA(
  isA<ConversionException>().having((error) => error.code, 'code', expected),
);

void main() {
  test(
    'warm, mono and cool have stable pointwise math and unchanged alpha',
    () {
      final data = img.encodePng(_pattern(1, 1));
      const expected = {
        PhotoFilter.original: [100, 150, 200, 123],
        PhotoFilter.warm: [114, 150, 172, 123],
        PhotoFilter.mono: [143, 143, 143, 123],
        PhotoFilter.cool: [86, 150, 228, 123],
      };
      for (final entry in expected.entries) {
        final output = filterPhoto(data, FilterSettings(filter: entry.key));
        expect((output.width, output.height), (1, 1));
        expect(output.mimeType, 'image/png');
        expect(_rgba(img.decodePng(output.bytes)!.getPixel(0, 0)), entry.value);
      }
      const halfStrength = {
        PhotoFilter.warm: [107, 150, 186, 123],
        PhotoFilter.mono: [122, 147, 172, 123],
        PhotoFilter.cool: [93, 150, 214, 123],
      };
      for (final entry in halfStrength.entries) {
        final output = filterPhoto(
          data,
          FilterSettings(filter: entry.key, intensity: 50),
        );
        expect(_rgba(img.decodePng(output.bytes)!.getPixel(0, 0)), entry.value);
      }
    },
  );

  test('zero intensity and Original leave RGB and alpha untouched', () {
    final raster = _pattern(12, 5);
    final source = img.encodePng(raster);
    for (final filter in PhotoFilter.values) {
      final result = filterPhoto(
        source,
        FilterSettings(filter: filter, intensity: 0),
      );
      expect(_grid(img.decodePng(result.bytes)!), _grid(raster));
    }
    final original = filterPhoto(
      source,
      const FilterSettings(filter: PhotoFilter.original, intensity: 57),
    );
    expect(_grid(img.decodePng(original.bytes)!), _grid(raster));
  });

  test(
    'channel clipping never wraps and transparent PNG remains transparent',
    () {
      final raster = img.Image(width: 2, height: 1, numChannels: 4)
        ..setPixelRgba(0, 0, 250, 0, 16, 0)
        ..setPixelRgba(1, 0, 16, 0, 250, 255);
      final result = filterPhoto(img.encodePng(raster), _warm);
      expect(_grid(img.decodePng(result.bytes)!), [
        [255, 0, 14, 0],
        [18, 0, 215, 255],
      ]);
      expect(result.transparencyFlattened, isFalse);
    },
  );

  test(
    'bounded before and after previews match full-resolution point samples',
    () {
      final raster = _pattern(32, 19);
      final source = img.encodePng(raster);
      for (final filter in PhotoFilter.values) {
        final settings = FilterSettings(filter: filter, intensity: 37);
        final preview = previewPhotoFilter(source, settings, maxEdge: 13);
        final result = filterPhoto(source, settings);
        expect((preview.sourceWidth, preview.sourceHeight), (32, 19));
        expect((preview.width, preview.height), (13, 8));
        expect((result.width, result.height), (32, 19));
        img.Image sample(img.Image picture) => img.copyResize(
          picture,
          width: preview.width,
          height: preview.height,
          interpolation: img.Interpolation.nearest,
        );
        expect(
          _grid(img.decodePng(preview.originalPngBytes)!),
          _grid(sample(raster)),
        );
        expect(
          _grid(img.decodePng(preview.filteredPngBytes)!),
          _grid(sample(img.decodePng(result.bytes)!)),
        );
      }
    },
  );

  test('no upscale, no leaked metadata, and no edits to the input bytes', () {
    final source = img.encodePng(
      _pattern(3, 2)..textData = {'private': 'synthetic private marker'},
    );
    final original = Uint8List.fromList(source);
    final preview = previewPhotoFilter(source, _warm);
    final edited = filterPhoto(source, _warm);
    expect((preview.width, preview.height), (3, 2));
    expect((preview.sourceWidth, preview.sourceHeight), (3, 2));
    for (final png in [
      preview.originalPngBytes,
      preview.filteredPngBytes,
      edited.bytes,
    ]) {
      expect(img.decodePng(png)!.textData, anyOf(isNull, isEmpty));
    }
    expect(source, orderedEquals(original));
    expect(edited.originalBytes, source.length);
    expect(edited.outputBytes, edited.bytes.length);
  });

  test('JPEG EXIF rotation is baked in both preview and export', () {
    final landscape = img.Image(width: 80, height: 40);
    for (final p in landscape) {
      p.setRgb(p.x < 40 ? 220 : 10, 20, p.x < 40 ? 12 : 220);
    }
    landscape.exif.imageIfd.orientation = 6;
    final source = img.encodeJpg(landscape, quality: 97);
    final preview = previewPhotoFilter(source, _warm, maxEdge: 40);
    expect((preview.sourceWidth, preview.sourceHeight), (40, 80));
    expect((preview.width, preview.height), (20, 40));
    final thumb = img.decodePng(preview.filteredPngBytes)!;
    expect(thumb.getPixel(10, 5).r, greaterThan(190));
    expect(thumb.getPixel(10, 34).b, greaterThan(160));
    final output = filterPhoto(source, _warm);
    expect(output.mimeType, 'image/jpeg');
    expect(output.extension, 'jpg');
    final jpeg = img.decodeJpg(output.bytes)!;
    expect((jpeg.width, jpeg.height), (40, 80));
    expect(jpeg.exif.imageIfd.orientation, isNull);
    expect(jpeg.getPixel(20, 12).r, greaterThan(190));
    expect(jpeg.getPixel(20, 68).b, greaterThan(160));
  });

  test(
    'indexed PNG and grayscale+alpha raster normalize without losing alpha',
    () {
      final palette = img.PaletteUint8(2, 4)
        ..setRgba(0, 100, 150, 200, 123)
        ..setRgba(1, 0, 180, 240, 12);
      final indexed = img.Image(width: 2, height: 1, palette: palette)
        ..getPixel(0, 0).index = 0
        ..getPixel(1, 0).index = 1;
      final output = filterPhoto(img.encodePng(indexed), _warm);
      expect(_grid(img.decodePng(output.bytes)!), [
        [114, 150, 172, 123],
        [0, 180, 206, 12],
      ]);
      final gray = img.Image(width: 2, height: 1, numChannels: 2)
        ..setPixelRgba(0, 0, 100, 100, 100, 123)
        ..setPixelRgba(1, 0, 250, 250, 250, 4);
      final warming = filterPhoto(img.encodePng(gray), _warm);
      expect(_grid(img.decodePng(warming.bytes)!), [
        [114, 100, 86, 123],
        [255, 250, 215, 4],
      ]);
    },
  );

  test('WebP same-format and PNG-to-WebP keep alpha and proper MIME', () {
    final raster = img.Image(width: 40, height: 24, numChannels: 4);
    for (final p in raster) {
      p.setRgba(130, 70, 180, p.x < 20 ? 0 : 123);
    }
    final sourceWebp = img.encodeWebP(raster);
    final sourcePng = img.encodePng(raster);
    for (final input in [sourceWebp, sourcePng]) {
      final output = filterPhoto(input, _warm, format: CompressionFormat.webp);
      final webp = img.decodeWebP(output.bytes)!;
      expect(output.mimeType, 'image/webp');
      expect(output.extension, 'webp');
      expect((output.width, output.height), (40, 24));
      expect(webp.getPixel(4, 4).a, 0);
      expect(webp.getPixel(34, 4).a, 123);
      expect(output.transparencyFlattened, isFalse);
    }
    final same = filterPhoto(sourceWebp, _warm);
    expect(same.format, CompressionFormat.webp);
  });

  test('explicit JPEG format never silently flattens alpha', () {
    final source = img.encodePng(_pattern(5, 3));
    expect(
      () => filterPhoto(source, _warm, format: CompressionFormat.jpeg),
      _failure(ConversionError.matteRequired),
    );
    final output = filterPhoto(
      source,
      _warm,
      format: CompressionFormat.jpeg,
      jpegMatte: ConversionMatte.white,
    );
    expect(output.mimeType, 'image/jpeg');
    expect(output.transparencyFlattened, isTrue);
    expect(img.decodeJpg(output.bytes)!.hasAlpha, isFalse);
  });

  test(
    'invalid settings and unsupported/corrupt/oversize input fail safely',
    () {
      final source = img.encodePng(_pattern(3, 2));
      for (final intensity in [-1, 101]) {
        final invalid = FilterSettings(
          filter: PhotoFilter.warm,
          intensity: intensity,
        );
        expect(
          () => filterPhoto(source, invalid),
          _failure(ConversionError.invalidOptions),
        );
        expect(
          () => previewPhotoFilter(source, invalid),
          _failure(ConversionError.invalidOptions),
        );
      }
      for (final edge in [0, 1025]) {
        expect(
          () => previewPhotoFilter(source, _warm, maxEdge: edge),
          _failure(ConversionError.invalidOptions),
        );
      }
      final notAnImage = Uint8List.fromList([0, 1, 2, 3]);
      final truncated = Uint8List.sublistView(source, 0, 12);
      final oversize = Uint8List.fromList(source);
      ByteData.sublistView(oversize).setUint32(16, 100000);
      for (final (input, error) in [
        (notAnImage, ConversionError.unsupportedFormat),
        (truncated, ConversionError.corruptInput),
        (oversize, ConversionError.tooManyPixels),
      ]) {
        expect(() => filterPhoto(input, _warm), _failure(error));
        expect(() => previewPhotoFilter(input, _warm), _failure(error));
      }
    },
  );
}
