import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pixelkit/features/image_pdf/image_pdf_engine.dart';

Uint8List _fixture(int width, int height, {required bool red}) {
  final raster = img.Image(width: width, height: height, numChannels: 4);
  for (final pixel in raster) {
    if (red) {
      pixel.setRgba(235, 12, 20, pixel.x < width ~/ 2 ? 0 : 255);
    } else {
      pixel.setRgba(8, 22, 234, 255);
    }
  }
  raster.textData = {'do-not-embed': 'PixelKit private synthetic marker'};
  return img.encodePng(raster);
}

Matcher _failure(ImagePdfError code, {int? page}) => isA<ImagePdfException>()
    .having((error) => error.code, 'code', code)
    .having((error) => error.page, 'page', page);

void _verify(ImagePdfResult pdf, [Uint8List? bytes]) => verifyImagePdfStructure(
  bytes ?? pdf.bytes,
  pageCount: pdf.pageCount,
  widthPt: pdf.widthPt,
  heightPt: pdf.heightPt,
);

bool _hasPoppler() {
  try {
    return Process.runSync('pdfinfo', ['-v']).exitCode == 0 &&
        Process.runSync('pdftoppm', ['-v']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

Future<ProcessResult> _run(String tool, List<String> args) async {
  final run = await Process.run(tool, args);
  expect(run.exitCode, 0, reason: run.stderr.toString());
  return run;
}

void main() {
  test(
    'exports valid A4, A5, Letter and landscape without changing inputs',
    () async {
      final source = _fixture(21, 30, red: true);
      final original = Uint8List.fromList(source);
      const sizes = {
        ImagePdfPageSize.a4: (595.276, 841.890),
        ImagePdfPageSize.a5: (419.528, 595.276),
        ImagePdfPageSize.letter: (612.0, 792.0),
      };
      for (final entry in sizes.entries) {
        for (final landscape in [false, true]) {
          final result = await makeImagesPdf([
            source,
          ], ImagePdfSettings(pageSize: entry.key, landscape: landscape));
          final (width, height) = entry.value;
          expect(result.widthPt, closeTo(landscape ? height : width, 0.01));
          expect(result.heightPt, closeTo(landscape ? width : height, 0.01));
          expect(result.pageCount, 1);
          expect(result.mimeType, 'application/pdf');
          expect(result.extension, 'pdf');
          expect(result.outputBytes, result.bytes.length);
          expect(result.originalBytes, original.length);
          expect(
            latin1.decode(result.bytes),
            isNot(contains('PixelKit private synthetic marker')),
          );
          _verify(result);
        }
      }
      expect(source, orderedEquals(original));
    },
  );

  test(
    'accepts exactly eight pages and rejects empty or excessive input',
    () async {
      final source = _fixture(2, 3, red: false);
      final pages = List.filled(imagePdfMaxPages, source);
      final result = await makeImagesPdf(pages, const ImagePdfSettings());
      expect(result.pageCount, 8);
      expect(result.originalBytes, 8 * source.length);
      _verify(result);
      await expectLater(
        makeImagesPdf([], const ImagePdfSettings()),
        throwsA(_failure(ImagePdfError.noImages)),
      );
      await expectLater(
        makeImagesPdf([...pages, source], const ImagePdfSettings()),
        throwsA(_failure(ImagePdfError.tooManyPages)),
      );
    },
  );

  test('rejects invalid margins and aggregate bytes before decoding', () async {
    final bogus = Uint8List.fromList([1]);
    for (final margin in [-0.1, 50.1, double.nan, double.infinity]) {
      await expectLater(
        makeImagesPdf([bogus], ImagePdfSettings(marginMm: margin)),
        throwsA(_failure(ImagePdfError.invalidOptions)),
      );
    }
    final oversized = Uint8List(imagePdfMaxInputBytes ~/ 2 + 1);
    await expectLater(
      makeImagesPdf([oversized, oversized], const ImagePdfSettings()),
      throwsA(_failure(ImagePdfError.inputTooLarge)),
    );
  });

  test(
    'bad second input reports typed one-based position, no partial result',
    () async {
      final source = _fixture(12, 5, red: false);
      final truncated = Uint8List.sublistView(source, 0, 12);
      final oversize = Uint8List.fromList(source);
      ByteData.sublistView(oversize).setUint32(16, 100000);
      for (final (invalidImage, code) in [
        (truncated, ImagePdfError.corruptInput),
        (oversize, ImagePdfError.tooManyPixels),
        (Uint8List(16), ImagePdfError.unsupportedFormat),
      ]) {
        await expectLater(
          makeImagesPdf([source, invalidImage], const ImagePdfSettings()),
          throwsA(_failure(code, page: 2)),
        );
      }
    },
  );

  test(
    'runtime postflight rejects altered table, page count, box and JPEG data',
    () async {
      final result = await makeImagesPdf([
        _fixture(10, 12, red: false),
        _fixture(12, 12, red: true),
      ], const ImagePdfSettings());
      final pdf = result.bytes;
      final raw = latin1.decode(pdf);
      final count = RegExp(r'/Count\s+2\b').firstMatch(raw)!;
      final wrongCount = Uint8List.fromList(pdf)..[count.end - 1] = 0x31;
      final xref = RegExp(r'startxref\n(\d+)\n%%EOF').firstMatch(raw)!;
      final offset = int.parse(xref.group(1)!);
      final wrongTable = Uint8List.fromList(pdf)..[offset] = 0x30;
      final firstJpeg = raw.indexOf(String.fromCharCodes([0xff, 0xd8]));
      expect(firstJpeg, greaterThan(0));
      final wrongStream = Uint8List.fromList(pdf)..[firstJpeg] = 0;
      final truncated = Uint8List.sublistView(pdf, 0, pdf.length - 12);
      for (final corrupted in [
        wrongCount,
        wrongTable,
        wrongStream,
        truncated,
      ]) {
        expect(
          () => _verify(result, corrupted),
          throwsA(_failure(ImagePdfError.outputVerificationFailed)),
        );
      }
      expect(
        () => verifyImagePdfStructure(
          pdf,
          pageCount: 2,
          widthPt: result.widthPt + 10,
          heightPt: result.heightPt,
        ),
        throwsA(_failure(ImagePdfError.outputVerificationFailed)),
      );
    },
  );

  test(
    'independent Poppler reads page boxes, content order and white matte',
    () async {
      final directory = await Directory.systemTemp.createTemp('pixelkit-pdf-');
      try {
        final pdf = await makeImagesPdf(
          [_fixture(40, 80, red: false), _fixture(80, 40, red: true)],
          const ImagePdfSettings(
            pageSize: ImagePdfPageSize.letter,
            marginMm: 12,
          ),
        );
        final source = File('${directory.path}/ordered.pdf');
        await source.writeAsBytes(pdf.bytes, flush: true);
        final info = await _run('pdfinfo', [
          '-box',
          '-f',
          '1',
          '-l',
          '2',
          source.path,
        ]);
        expect(
          info.stdout,
          matches(RegExp(r'^Pages:\s+2\s*$', multiLine: true)),
        );
        final boxes = RegExp(
          r'^Page\s+\d+\s+MediaBox:\s+0\.00\s+0\.00\s+612\.00\s+792\.00\s*$',
          multiLine: true,
        );
        expect(boxes.allMatches(info.stdout as String), hasLength(2));
        final prefix = '${directory.path}/page';
        await _run('pdftoppm', ['-r', '72', '-png', source.path, prefix]);

        final first = img.decodePng(await File('$prefix-1.png').readAsBytes())!;
        final second = img.decodePng(
          await File('$prefix-2.png').readAsBytes(),
        )!;
        final blue = first.getPixel(300, 396);
        final red = second.getPixel(452, 396);
        final transparent = second.getPixel(70, 396);
        expect(blue.b, greaterThan(200));
        expect(blue.r, lessThan(35));
        expect(red.r, greaterThan(200));
        expect(red.b, lessThan(35));
        for (final white in [
          transparent,
          first.getPixel(20, 396),
          first.getPixel(300, 10),
          second.getPixel(450, 150),
          second.getPixel(2, 396),
        ]) {
          expect([white.r, white.g, white.b], everyElement(greaterThan(244)));
        }
      } finally {
        await directory.delete(recursive: true);
      }
    },
    skip: _hasPoppler() ? false : 'Optional host fixture requires Poppler.',
  );
}
