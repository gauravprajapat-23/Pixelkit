import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pixelkit/features/resizer/resize_engine.dart';

img.Image raster({int width = 64, int height = 32, bool alpha = false}) {
  final image = img.Image(
    width: width,
    height: height,
    numChannels: alpha ? 4 : 3,
  );
  for (final p in image) {
    p.setRgba(
      p.x < width / 2 ? 230 : 20,
      33,
      p.x < width / 2 ? 20 : 230,
      alpha ? 120 : 255,
    );
  }
  return image;
}

Matcher failure(ResizeError code) =>
    throwsA(isA<ResizeException>().having((e) => e.code, 'code', code));

void main() {
  const output = ResizeOptions(width: 32, height: 16);
  test(
    'unlocked resize honors exact dimensions, including a changed ratio',
    () {
      final source = img.encodeJpg(raster());
      final result = resizeImage(
        source,
        const ResizeOptions(width: 20, height: 29),
      );
      expect((result.width, result.height), (20, 29));
      expect((result.sourceWidth, result.sourceHeight), (64, 32));
      expect(result.mimeType, 'image/jpeg');
      expect(result.extension, 'jpg');
      expect(result.originalBytes, source.length);
      expect(result.outputBytes, result.bytes.length);
      final reopened = img.decodeJpg(result.bytes)!;
      expect((reopened.width, reopened.height), (20, 29));
    },
  );

  test('locked width and locked height use half-up rounding independently', () {
    expect(
      resolveResizeDimensions(
        sourceWidth: 4,
        sourceHeight: 3,
        width: 6,
        height: 500,
        aspectLocked: true,
      ),
      (width: 6, height: 5),
    );
    expect(
      resolveResizeDimensions(
        sourceWidth: 3,
        sourceHeight: 4,
        width: 500,
        height: 6,
        aspectLocked: true,
        editedAxis: ResizeAxis.height,
      ),
      (width: 5, height: 6),
    );
    expect(
      resolveResizeDimensions(
        sourceWidth: 64,
        sourceHeight: 1,
        width: 1,
        height: 0,
        aspectLocked: true,
      ),
      (width: 1, height: 1),
    );
  });

  test(
    'orientation-normalized input controls both axes and exported composition',
    () {
      final input = img.encodeJpg(
        raster()..exif.imageIfd.orientation = 6,
        quality: 95,
      );
      expect(inspectResizeImage(input), (width: 32, height: 64));
      final result = resizeImage(
        input,
        const ResizeOptions(width: 16, height: 1, aspectLocked: true),
      );
      expect((result.width, result.height), (16, 32));
      final reopened = img.decodeJpg(result.bytes)!;
      expect(reopened.getPixel(7, 4).r, greaterThan(170));
      expect(reopened.getPixel(7, 27).b, greaterThan(170));
      expect(reopened.exif.imageIfd.orientation, isNull);
    },
  );

  test('PNG retains alpha, original bytes and removes user metadata', () {
    final payload = img.encodePng(
      raster(alpha: true)..textData = {'private': 'sample'},
    );
    final saved = Uint8List.fromList(payload);
    final result = resizeImage(payload, output);
    expect(result.mimeType, 'image/png');
    expect(result.extension, 'png');
    final reopened = img.decodePng(result.bytes)!;
    expect((reopened.width, reopened.height), (32, 16));
    expect(reopened.getPixel(5, 5).a, 120);
    expect(reopened.textData, anyOf(isNull, isEmpty));
    expect(payload, orderedEquals(saved));
  });

  test(
    'straight RGB of completely invisible pixels does not tint blended edges',
    () {
      final image = img.Image(width: 2, height: 1, numChannels: 4)
        ..setPixelRgba(0, 0, 255, 0, 0, 255)
        ..setPixelRgba(1, 0, 0, 0, 255, 0);
      final result = resizeImage(
        img.encodePng(image),
        const ResizeOptions(width: 1, height: 1),
      );
      final pixel = img.decodePng(result.bytes)!.getPixel(0, 0);
      expect((pixel.r, pixel.g, pixel.b, pixel.a), (255, 0, 0, 128));
    },
  );

  test(
    'WebP output retains format, exact dimensions and partial transparency',
    () {
      final input = img.encodeWebP(raster(alpha: true));
      final result = resizeImage(
        input,
        const ResizeOptions(width: 19, height: 15),
      );
      final reopened = img.decodeWebP(result.bytes)!;
      expect(result.mimeType, 'image/webp');
      expect(result.extension, 'webp');
      expect((reopened.width, reopened.height), (19, 15));
      expect(reopened.getPixel(4, 4).a, 120);
    },
  );

  test(
    'input and output limits fail instead of silently substituting dimensions',
    () {
      final input = img.encodePng(raster());
      final tooWide = Uint8List.fromList(input);
      ByteData.sublistView(tooWide).setUint32(16, 8193);
      expect(
        () => resizeImage(tooWide, output),
        failure(ResizeError.tooManyPixels),
      );
      expect(
        () => resizeImage(input, const ResizeOptions(width: 1, height: 0)),
        failure(ResizeError.invalidDimensions),
      );
      expect(
        () =>
            resizeImage(input, const ResizeOptions(width: 8192, height: 8192)),
        failure(ResizeError.tooManyPixels),
      );
      expect(
        () => resolveResizeDimensions(
          sourceWidth: 1,
          sourceHeight: 8192,
          width: 2,
          height: 1,
          aspectLocked: true,
        ),
        failure(ResizeError.tooManyPixels),
      );
      expect(
        () => resizeImage(Uint8List(32 * 1024 * 1024 + 1), output),
        failure(ResizeError.inputTooLarge),
      );
    },
  );

  test(
    'malformed, unsupported, and animated images are not flattened or accepted',
    () {
      final input = img.encodePng(raster());
      expect(
        () => resizeImage(
          Uint8List.sublistView(input, 0, input.length - 8),
          output,
        ),
        failure(ResizeError.corruptInput),
      );
      expect(
        () => resizeImage(Uint8List.fromList([1, 2, 3]), output),
        failure(ResizeError.unsupportedFormat),
      );
      final bitDepth = Uint8List.fromList(input)..[24] = 16;
      expect(
        () => resizeImage(bitDepth, output),
        failure(ResizeError.unsupportedImage),
      );
      final animated = Uint8List.fromList(input)
        ..setRange(37, 41, 'acTL'.codeUnits);
      expect(
        () => resizeImage(animated, output),
        failure(ResizeError.unsupportedImage),
      );
    },
  );
}
