import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pixelkit/features/watermark/watermark_engine.dart';

img.Image solid(
  int width,
  int height, {
  int r = 0,
  int g = 0,
  int b = 0,
  int a = 255,
}) =>
    img.Image(width: width, height: height, numChannels: 4)
      ..clear(img.ColorRgba8(r, g, b, a));

(int, int, int, int) rgba(img.Image image, int x, int y) {
  final p = image.getPixel(x, y);
  return (p.r.toInt(), p.g.toInt(), p.b.toInt(), p.a.toInt());
}

Matcher failure(WatermarkError code, {bool overlay = false}) => throwsA(
  isA<WatermarkException>()
      .having((e) => e.code, 'code', code)
      .having((e) => e.overlay, 'overlay', overlay),
);

void main() {
  test('composites the chosen opacity against alpha using source-over', () {
    final base = img.encodePng(solid(8, 4, b: 255, a: 128));
    final stamp = img.encodePng(solid(2, 2, r: 255, a: 128));
    final originalBase = Uint8List.fromList(base);
    final originalStamp = Uint8List.fromList(stamp);
    final result = watermarkImage(
      base,
      stamp,
      const WatermarkOptions(
        widthFraction: .25,
        opacity: .5,
        marginFraction: 0,
      ),
    );
    final actual = img.decodePng(result.bytes)!;
    expect(result.placement, (x: 6, y: 2, width: 2, height: 2));
    expect((result.sourceWidth, result.sourceHeight), (8, 4));
    expect(result.mimeType, 'image/png');
    expect(result.originalBytes, base.lengthInBytes);
    expect(result.outputBytes, result.bytes.lengthInBytes);
    expect(rgba(actual, 0, 0), (0, 0, 255, 128));
    expect(rgba(actual, 7, 3), (102, 0, 153, 160));
    expect(base, orderedEquals(originalBase));
    expect(stamp, orderedEquals(originalStamp));
  });

  test('fully transparent RGB does not bleed into scaled logo edges', () {
    final mark = solid(2, 1, r: 255)..setPixelRgba(1, 0, 0, 0, 255, 0);
    final result = watermarkImage(
      img.encodePng(solid(1, 1, a: 0)),
      img.encodePng(mark),
      const WatermarkOptions(opacity: 1, widthFraction: 1, marginFraction: 0),
    );
    expect(rgba(img.decodePng(result.bytes)!, 0, 0), (255, 0, 0, 128));
  });

  test(
    'places all nine anchors exactly and preserves the logo aspect ratio',
    () {
      final source = img.encodePng(solid(20, 10));
      final stamp = img.encodePng(solid(4, 2, g: 255));
      const expected = [
        (1, 1),
        (8, 1),
        (15, 1),
        (1, 4),
        (8, 4),
        (15, 4),
        (1, 7),
        (8, 7),
        (15, 7),
      ];
      for (final position in WatermarkPosition.values) {
        final result = watermarkImage(
          source,
          stamp,
          WatermarkOptions(
            position: position,
            widthFraction: .2,
            marginFraction: .1,
            opacity: 1,
          ),
        );
        expect((result.overlayX, result.overlayY), expected[position.index]);
        expect((result.overlayWidth, result.overlayHeight), (4, 2));
        final image = img.decodePng(result.bytes)!;
        expect(rgba(image, result.overlayX, result.overlayY), (0, 255, 0, 255));
        expect(rgba(image, 0, 0), (0, 0, 0, 255));
      }
    },
  );

  test('tall logo scales within the canvas and tiny-canvas margins do not collapse it', () {
    final logo = img.encodePng(solid(4, 40, g: 255));
    final result = watermarkImage(
      img.encodePng(solid(30, 12)),
      logo,
      const WatermarkOptions(widthFraction: 1, marginFraction: .25),
    );
    expect(result.placement, (x: 26, y: 3, width: 1, height: 6));
    final tiny = watermarkImage(
      img.encodePng(solid(2, 2)),
      logo,
      const WatermarkOptions(widthFraction: 1, marginFraction: .25),
    );
    expect((tiny.width, tiny.height), (2, 2));
    expect(tiny.overlayWidth, 1);
    expect(tiny.overlayHeight, 2);
  });

  test('recorded preview placement matches verified full output', () {
    final source = img.encodePng(solid(60, 30, b: 255));
    final mark = img.encodePng(solid(6, 5, r: 255));
    const options = WatermarkOptions(
      opacity: 1,
      position: WatermarkPosition.topRight,
      widthFraction: .4,
      marginFraction: 0,
    );
    final full = watermarkImage(source, mark, options);
    final draft = watermarkImage(source, mark, options, previewMaxEdge: 30);
    expect((draft.width, draft.height), (30, 15));
    expect((draft.sourceWidth, draft.sourceHeight), (60, 30));
    expect(draft.placement, full.placement);
    expect(draft.mimeType, 'image/png');
    final preview = img.decodePng(draft.bytes)!;
    expect(rgba(preview, 24, 4), (255, 0, 0, 255));
    expect(rgba(preview, 4, 4), (0, 0, 255, 255));
  });

  test(
    'orientation is normalized on both JPEG source and selected overlay',
    () {
      final base = solid(30, 20, g: 45).convert(numChannels: 3)
        ..exif.imageIfd.orientation = 6;
      final overlay = solid(12, 6, r: 235).convert(numChannels: 3)
        ..exif.imageIfd.orientation = 6;
      final result = watermarkImage(
        img.encodeJpg(base),
        img.encodeJpg(overlay),
        const WatermarkOptions(
          position: WatermarkPosition.topLeft,
          opacity: 1,
          widthFraction: .3,
          marginFraction: 0,
        ),
      );
      expect((result.width, result.height), (20, 30));
      expect(result.placement, (x: 0, y: 0, width: 6, height: 12));
      expect(result.mimeType, 'image/jpeg');
      expect(img.decodeJpg(result.bytes)!.exif.imageIfd.orientation, isNull);
    },
  );

  test(
    'WebP source saves verified WebP with unaffected transparent pixels',
    () {
      final source = img.encodeWebP(solid(25, 25, a: 0));
      final overlay = img.encodeWebP(solid(5, 5, b: 240, a: 200));
      final result = watermarkImage(
        source,
        overlay,
        const WatermarkOptions(widthFraction: .4, opacity: .5),
      );
      expect(result.extension, 'webp');
      final opened = img.decodeWebP(result.bytes)!;
      expect((opened.width, opened.height), (25, 25));
      expect(opened.getPixel(0, 0).a, 0);
      expect(opened.getPixel(result.overlayX + 3, result.overlayY + 3).a, 100);
    },
  );

  test(
    'rejects empty/invisible overlays, options, bad files and preview bounds',
    () {
      final source = img.encodePng(solid(12, 20));
      final stamp = img.encodePng(solid(2, 2));
      const defaults = WatermarkOptions();
      expect(
        () => watermarkImage(source, Uint8List(0), defaults),
        failure(WatermarkError.invalidOverlay, overlay: true),
      );
      expect(
        () =>
            watermarkImage(source, img.encodePng(solid(2, 2, a: 0)), defaults),
        failure(WatermarkError.invisibleOverlay, overlay: true),
      );
      expect(
        () => watermarkImage(
          source,
          Uint8List(watermarkMaxOverlayBytes + 1),
          defaults,
        ),
        failure(WatermarkError.overlayTooLarge, overlay: true),
      );
      expect(
        () => watermarkImage(source, Uint8List.fromList([1, 2]), defaults),
        failure(WatermarkError.unsupportedFormat, overlay: true),
      );
      expect(
        () => watermarkImage(Uint8List.fromList([1, 2]), stamp, defaults),
        failure(WatermarkError.unsupportedFormat),
      );
      expect(
        () => watermarkImage(
          source,
          stamp,
          const WatermarkOptions(opacity: double.nan),
        ),
        failure(WatermarkError.invalidOptions),
      );
      expect(
        () => watermarkImage(
          source,
          stamp,
          const WatermarkOptions(widthFraction: 0),
        ),
        failure(WatermarkError.invalidOptions),
      );
      expect(
        () => watermarkImage(source, stamp, defaults, previewMaxEdge: 2048),
        failure(WatermarkError.invalidPreviewBounds),
      );
    },
  );
}
