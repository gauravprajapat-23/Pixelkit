import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pixelkit/features/passport/passport_engine.dart';

const fiveCopies = PassportOptions(
  photoWidthMm: 35,
  photoHeightMm: 45,
  copies: 5,
);

img.Image coloredBands() {
  final raster = img.Image(width: 120, height: 40, numChannels: 4);
  for (final p in raster) {
    if (p.x < 30) {
      p.setRgba(240, 10, 15, 255);
    } else if (p.x >= 90) {
      p.setRgba(15, 10, 240, 255);
    } else {
      p.setRgba(10, 210, 20, 255);
    }
  }
  return raster;
}

(int, int, int, int) rgba(img.Image image, int x, int y) {
  final p = image.getPixel(x, y);
  return (p.r.toInt(), p.g.toInt(), p.b.toInt(), p.a.toInt());
}

Matcher failure(PassportError code, [int? capacity]) => throwsA(
  isA<PassportException>()
      .having((e) => e.code, 'code', code)
      .having((e) => e.capacity, 'capacity', capacity),
);

(int, int, int)? rawDensity(Uint8List bytes) {
  final view = ByteData.sublistView(bytes);
  var offset = 8;
  while (offset + 12 <= bytes.length) {
    final len = view.getUint32(offset);
    if (len > bytes.length - offset - 12) return null;
    final label = String.fromCharCodes(bytes.sublist(offset + 4, offset + 8));
    if (label == 'IDAT') return null;
    if (label == 'pHYs' && len == 9) {
      return (
        view.getUint32(offset + 8),
        view.getUint32(offset + 12),
        view.getUint8(offset + 16),
      );
    }
    offset += len + 12;
  }
  return null;
}

void main() {
  test(
    'four by six at 300 DPI packs six typical photos with exact rounded px',
    () {
      final plan = planPassportSheet(fiveCopies);
      expect((plan.width, plan.height), (1200, 1800));
      expect((plan.photoWidth, plan.photoHeight), (413, 531));
      expect(plan.capacity, 6);
      expect(plan.copies, 5);
      expect(plan.placements.map((tile) => (tile.x, tile.y)), [
        (175, 79),
        (612, 79),
        (175, 634),
        (612, 634),
        (393, 1189),
      ]);
      expect(
        plan.placements.every(
          (tile) => tile.width == 413 && tile.height == 531,
        ),
        isTrue,
      );
    },
  );

  test('A4 dimensions and full-capacity bounds retain margins and gaps', () {
    const options = PassportOptions(
      photoWidthMm: 35,
      photoHeightMm: 45,
      sheet: PassportSheet.a4,
      copies: 30,
    );
    final plan = planPassportSheet(options);
    expect((plan.width, plan.height), (2480, 3508));
    expect(plan.capacity, 30);
    expect(plan.copies, plan.capacity);
    for (final placement in plan.placements) {
      expect(placement.x, greaterThanOrEqualTo(47));
      expect(placement.y, greaterThanOrEqualTo(47));
      expect(placement.x + placement.width, lessThanOrEqualTo(plan.width - 47));
      expect(
        placement.y + placement.height,
        lessThanOrEqualTo(plan.height - 47),
      );
    }
  });

  test('verified PNG contains physical density and visibly repeated centered crops', () {
    final sample = coloredBands()..textData = {'private': 'example'};
    final bytes = img.encodePng(sample);
    final preserved = Uint8List.fromList(bytes);
    final sheet = renderPassportSheet(bytes, fiveCopies);
    expect(sheet.mimeType, 'image/png');
    expect(sheet.extension, 'png');
    expect(sheet.outputBytes, sheet.bytes.lengthInBytes);
    expect(sheet.originalBytes, bytes.lengthInBytes);
    expect(sheet.dpi, 300);
    expect(sheet.sourceUpscaled, isTrue);
    expect(rawDensity(sheet.bytes), (11811, 11811, 1));
    expect(sheet.pixelsPerMeter * .0254, closeTo(300.0, .001));
    final png = img.decodePng(sheet.bytes)!;
    expect((png.width, png.height), (1200, 1800));
    expect(png.hasAlpha, isFalse);
    expect(png.textData, anyOf(isNull, isEmpty));
    expect(rgba(png, 0, 0), (255, 255, 255, 255));
    for (final tile in sheet.plan.placements) {
      expect(rgba(png, tile.x, tile.y), (10, 210, 20, 255));
      expect(rgba(png, tile.x - 1, tile.y), (255, 255, 255, 255));
      expect(rgba(png, tile.x + tile.width - 1, tile.y + tile.height - 1), (
        10,
        210,
        20,
        255,
      ));
    }
    expect(bytes, orderedEquals(preserved));
  });

  test(
    'uses white rather than dark fringe to flatten translucent photo pixels',
    () {
      final raster = img.Image(width: 2, height: 1, numChannels: 4)
        ..setPixelRgba(0, 0, 255, 0, 0, 255)
        ..setPixelRgba(1, 0, 0, 0, 255, 0);
      final sheet = renderPassportSheet(
        img.encodePng(raster),
        const PassportOptions(photoWidthMm: .1, photoHeightMm: .1),
      );
      final image = img.decodePng(sheet.bytes)!;
      final tile = sheet.plan.placements.single;
      expect((tile.width, tile.height), (1, 1));
      expect(rgba(image, tile.x, tile.y), (255, 128, 128, 255));
    },
  );

  test('JPEG EXIF orientation is respected before the centered photo crop', () {
    final photo = img.Image(width: 48, height: 24);
    for (final p in photo) {
      p.setRgb(p.x < 24 ? 240 : 12, 20, p.x < 24 ? 12 : 240);
    }
    photo.exif.imageIfd.orientation = 6;
    final sheet = renderPassportSheet(
      img.encodeJpg(photo, quality: 97),
      const PassportOptions(photoWidthMm: 10, photoHeightMm: 20),
    );
    final image = img.decodePng(sheet.bytes)!;
    final tile = sheet.plan.placements.single;
    expect(image.getPixel(tile.x + 20, tile.y + 20).r, greaterThan(200));
    expect(
      image.getPixel(tile.x + 20, tile.y + tile.height - 20).b,
      greaterThan(200),
    );
    expect(image.exif.imageIfd.orientation, isNull);
  });

  test('does not claim upscaling when the effective source crop is larger', () {
    final sheet = renderPassportSheet(
      img.encodeWebP(coloredBands()),
      const PassportOptions(photoWidthMm: 2.5, photoHeightMm: 2.5),
    );
    expect(sheet.sourceUpscaled, isFalse);
  });

  test(
    'invalid dimensions or copy counts and impossible fits fail explicitly',
    () {
      for (final width in [double.nan, double.infinity, -1.0, 0.01]) {
        expect(
          () => planPassportSheet(
            PassportOptions(photoWidthMm: width, photoHeightMm: 25),
          ),
          failure(PassportError.invalidDimensions),
        );
      }
      expect(
        () => planPassportSheet(
          const PassportOptions(photoWidthMm: 35, photoHeightMm: 45, copies: 0),
        ),
        failure(PassportError.invalidCopies),
      );
      expect(
        () => planPassportSheet(
          const PassportOptions(
            photoWidthMm: 35,
            photoHeightMm: 45,
            copies: 65,
          ),
        ),
        failure(PassportError.invalidCopies),
      );
      expect(
        () => planPassportSheet(
          const PassportOptions(photoWidthMm: 35, photoHeightMm: 45, copies: 7),
        ),
        failure(PassportError.copiesDoNotFit, 6),
      );
      expect(
        () => planPassportSheet(
          const PassportOptions(photoWidthMm: 100, photoHeightMm: 150),
        ),
        failure(PassportError.copiesDoNotFit, 0),
      );
    },
  );

  test('rejects malformed, unsupported and over-limit source bytes', () {
    final source = img.encodePng(coloredBands());
    final huge = Uint8List.fromList(source);
    ByteData.sublistView(huge).setUint32(16, 8193);
    expect(
      () => renderPassportSheet(huge, fiveCopies),
      failure(PassportError.tooManyPixels),
    );
    expect(
      () => renderPassportSheet(
        Uint8List.sublistView(source, 0, source.lengthInBytes - 4),
        fiveCopies,
      ),
      failure(PassportError.corruptInput),
    );
    expect(
      () => renderPassportSheet(Uint8List.fromList([1, 3, 4]), fiveCopies),
      failure(PassportError.unsupportedFormat),
    );
    expect(
      () => renderPassportSheet(Uint8List(32 * 1024 * 1024 + 1), fiveCopies),
      failure(PassportError.inputTooLarge),
    );
  });
}
