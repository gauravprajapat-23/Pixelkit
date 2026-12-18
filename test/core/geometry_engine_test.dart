import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pixelkit/features/geometry/geometry_engine.dart';

img.Image pixels() {
  final image = img.Image(width: 3, height: 2, numChannels: 4);
  for (final p in image) {
    final n = p.y * 3 + p.x + 1;
    p.setRgba(n * 37, n * 7, n * 31, n * 41);
  }
  return image;
}

List<int> red(img.Image image) => [
  for (var y = 0; y < image.height; y++)
    for (var x = 0; x < image.width; x++) image.getPixel(x, y).r.toInt() ~/ 37,
];

img.Image leftAndRight() {
  final raster = img.Image(width: 72, height: 40, numChannels: 3);
  for (final p in raster) {
    p.setRgb(p.x < 36 ? 230 : 18, 15, p.x < 36 ? 14 : 235);
  }
  return raster;
}

Matcher failure(GeometryError code) =>
    throwsA(isA<GeometryException>().having((e) => e.code, 'code', code));

void main() {
  test('crop uses exact source coordinates and preserves PNG pixel values and alpha', () {
    final source = img.encodePng(pixels()..textData = {'private': 'fixture'});
    final copy = Uint8List.fromList(source);
    final result = cropImage(
      source,
      const GeometryCrop(x: 1, y: 0, width: 2, height: 2),
    );
    final image = img.decodePng(result.bytes)!;
    expect(red(image), [2, 3, 5, 6]);
    expect(image.map((p) => p.a), [82, 123, 205, 246]);
    expect(result.mimeType, 'image/png');
    expect(result.extension, 'png');
    expect(result.originalBytes, source.length);
    expect(result.outputBytes, result.bytes.length);
    expect((result.width, result.height), (2, 2));
    expect(image.textData, anyOf(isNull, isEmpty));
    expect(source, orderedEquals(copy));
  });

  test('crop a single corner pixel without a boundary rounding change', () {
    final result = cropImage(
      img.encodePng(pixels()),
      const GeometryCrop(x: 2, y: 1, width: 1, height: 1),
    );
    final image = img.decodePng(result.bytes)!;
    expect((image.width, image.height), (1, 1));
    expect(red(image), [6]);
    expect(image.getPixel(0, 0).a, 246);
  });

  test('every quarter turn on a non-square grid is clockwise and exact', () {
    final encoded = img.encodePng(pixels());
    const expected = [
      [1, 2, 3, 4, 5, 6],
      [4, 1, 5, 2, 6, 3],
      [6, 5, 4, 3, 2, 1],
      [3, 6, 2, 5, 1, 4],
    ];
    for (var turns = 0; turns < expected.length; turns++) {
      final result = rotateFlipImage(
        encoded,
        GeometryRotation(quarterTurns: turns),
      );
      final actual = img.decodePng(result.bytes)!;
      expect(red(actual), expected[turns], reason: '$turns quarter-turns');
      expect((result.width, result.height), turns.isEven ? (3, 2) : (2, 3));
      expect(actual.map((p) => p.a.toInt() ~/ 41), expected[turns]);
    }
  });

  test('horizontal, vertical, and both flips are taken after rotation', () {
    final data = img.encodePng(pixels());
    List<int> apply(bool horizontal, bool vertical) => red(
      img.decodePng(
        rotateFlipImage(
          data,
          GeometryRotation(
            quarterTurns: 1,
            flipHorizontal: horizontal,
            flipVertical: vertical,
          ),
        ).bytes,
      )!,
    );
    expect(apply(true, false), [1, 4, 2, 5, 3, 6]);
    expect(apply(false, true), [6, 3, 5, 2, 4, 1]);
    expect(apply(true, true), [3, 6, 2, 5, 1, 4]);
  });

  test('photo preview and exact crop agree after JPEG EXIF orientation', () {
    final encoded = img.encodeJpg(
      leftAndRight()..exif.imageIfd.orientation = 6,
      quality: 97,
    );
    final preview = geometryPreview(encoded, maxEdge: 36);
    expect((preview.sourceWidth, preview.sourceHeight), (40, 72));
    expect((preview.width, preview.height), (20, 36));
    final thumbnail = img.decodePng(preview.pngBytes)!;
    expect(thumbnail.exif.imageIfd.orientation, isNull);
    expect(thumbnail.getPixel(10, 4).r, greaterThan(180));
    expect(thumbnail.getPixel(10, 32).b, greaterThan(180));
    final crop = cropImage(
      encoded,
      const GeometryCrop(x: 0, y: 46, width: 40, height: 26),
      quality: 97,
    );
    final full = img.decodeJpg(crop.bytes)!;
    expect((full.width, full.height), (40, 26));
    expect(full.getPixel(20, 10).b, greaterThan(180));
    expect(full.getPixel(20, 10).r, lessThan(45));
    expect(full.exif.imageIfd.orientation, isNull);
  });

  test(
    'the preview thumbnail is bounded, never upscaled, and preserves alpha',
    () {
      final encoded = img.encodePng(pixels());
      final thumbnail = geometryPreview(encoded);
      expect((thumbnail.sourceWidth, thumbnail.sourceHeight), (3, 2));
      expect((thumbnail.width, thumbnail.height), (3, 2));
      expect(img.decodePng(thumbnail.pngBytes)!.getPixel(2, 1).a, 246);
      final tiny = geometryPreview(encoded, maxEdge: 1);
      expect((tiny.width, tiny.height), (1, 1));
      expect((tiny.sourceWidth, tiny.sourceHeight), (3, 2));
    },
  );

  test(
    'WebP crop and rotate retain actual alpha and correct MIME/geometry',
    () {
      final raster = img.Image(width: 48, height: 25, numChannels: 4);
      for (final p in raster) {
        p.setRgba(140, 50, 200, p.x < 24 ? 0 : 180);
      }
      final encoded = img.encodeWebP(raster);
      final crop = cropImage(
        encoded,
        const GeometryCrop(x: 4, y: 5, width: 40, height: 15),
      );
      final cropRaster = img.decodeWebP(crop.bytes)!;
      expect(crop.mimeType, 'image/webp');
      expect((cropRaster.width, cropRaster.height), (40, 15));
      expect(cropRaster.getPixel(10, 10).a, 0);
      expect(cropRaster.getPixel(30, 10).a, 180);
      final rotated = rotateFlipImage(
        encoded,
        const GeometryRotation(quarterTurns: 1),
      );
      final rotatedRaster = img.decodeWebP(rotated.bytes)!;
      expect(rotated.extension, 'webp');
      expect((rotatedRaster.width, rotatedRaster.height), (25, 48));
      expect(rotatedRaster.getPixel(12, 8).a, 0);
      expect(rotatedRaster.getPixel(12, 40).a, 180);
    },
  );

  test(
    'WebP EXIF mirrored orientation is applied to preview but is not retained',
    () {
      final raster = leftAndRight()..exif.imageIfd.orientation = 2;
      final encoded = img.encodeWebP(raster);
      final preview = geometryPreview(encoded, maxEdge: 72);
      final png = img.decodePng(preview.pngBytes)!;
      expect(png.getPixel(12, 10).b, greaterThan(170));
      expect(png.getPixel(60, 10).r, greaterThan(170));
      final edited = rotateFlipImage(
        encoded,
        const GeometryRotation(quarterTurns: 0, flipHorizontal: true),
      );
      final actual = img.decodeWebP(edited.bytes)!;
      expect(actual.getPixel(12, 10).r, greaterThan(170));
      expect(actual.getPixel(60, 10).b, greaterThan(170));
      expect(actual.exif.imageIfd.orientation, isNull);
    },
  );

  test(
    'indexed PNG retains palette color and alpha through crop and rotate',
    () {
      final palette = img.PaletteUint8(2, 4)
        ..setRgba(0, 200, 10, 15, 250)
        ..setRgba(1, 18, 208, 17, 100);
      final raster = img.Image(width: 3, height: 2, palette: palette);
      for (final p in raster) {
        p.index = p.x < 2 ? 0 : 1;
      }
      final data = img.encodePng(raster);
      final cropped = cropImage(
        data,
        const GeometryCrop(x: 1, y: 0, width: 2, height: 2),
      );
      final pic = img.decodePng(cropped.bytes)!;
      expect((pic.getPixel(0, 0).r, pic.getPixel(0, 0).a), (200, 250));
      expect((pic.getPixel(1, 0).g, pic.getPixel(1, 0).a), (208, 100));
      final rotated = rotateFlipImage(
        data,
        const GeometryRotation(quarterTurns: 1),
      );
      final turned = img.decodePng(rotated.bytes)!;
      expect((turned.getPixel(1, 1).r, turned.getPixel(1, 1).a), (200, 250));
      expect((turned.getPixel(1, 2).g, turned.getPixel(1, 2).a), (208, 100));
    },
  );

  test('invalid rectangles and controls are rejected, never clamped', () {
    final png = img.encodePng(pixels());
    for (final crop in const [
      GeometryCrop(x: -1, y: 0, width: 1, height: 1),
      GeometryCrop(x: 0, y: 0, width: 0, height: 1),
      GeometryCrop(x: 3, y: 0, width: 1, height: 2),
      GeometryCrop(x: 1, y: 1, width: 2, height: 2),
      GeometryCrop(x: 1, y: 1, width: 0x7fffffffffffffff, height: 1),
    ]) {
      expect(() => cropImage(png, crop), failure(GeometryError.invalidCrop));
    }
    expect(
      () => rotateFlipImage(png, const GeometryRotation(quarterTurns: 4)),
      failure(GeometryError.invalidRotation),
    );
    expect(
      () => geometryPreview(png, maxEdge: 2048),
      failure(GeometryError.invalidPreviewBounds),
    );
    expect(
      () => geometryPreview(png, maxEdge: 0),
      failure(GeometryError.invalidPreviewBounds),
    );
  });

  test(
    'preview and editing reject corrupt, oversized, and unsupported inputs',
    () {
      final png = img.encodePng(pixels());
      final oversize = Uint8List.fromList(png);
      ByteData.sublistView(oversize).setUint32(16, 8193);
      expect(
        () => geometryPreview(oversize),
        failure(GeometryError.tooManyPixels),
      );
      expect(
        () => geometryPreview(Uint8List.sublistView(png, 0, png.length - 4)),
        failure(GeometryError.corruptInput),
      );
      expect(
        () => rotateFlipImage(
          Uint8List.fromList([0, 2, 3]),
          const GeometryRotation(quarterTurns: 0),
        ),
        failure(GeometryError.unsupportedFormat),
      );
    },
  );
}
