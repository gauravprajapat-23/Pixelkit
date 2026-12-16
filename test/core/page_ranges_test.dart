import 'package:flutter_test/flutter_test.dart';
import 'package:pixelkit/features/pdf_pages/page_ranges.dart';

Matcher failure(PageRangeError kind) =>
    throwsA(isA<PageRangeException>().having((e) => e.kind, 'kind', kind));

void main() {
  test('preserves group boundaries and actual requested order', () {
    final selection = parsePdfPageRanges('6, 2 – 4, 1', pageCount: 6);
    expect(selection.groups, [
      [6],
      [2, 3, 4],
      [1],
    ]);
    expect(selection.pages, [6, 2, 3, 4, 1]);
    expect(() => selection.pages.add(5), throwsUnsupportedError);
    expect(() => selection.groups[0].add(5), throwsUnsupportedError);
  });

  test('rejects invalid syntax and ambiguous partial segments', () {
    for (final input in [
      '-1',
      '0',
      '1,',
      ',2',
      '1,,2',
      '2-3-4',
      '1.5',
      '1;2',
      '01',
    ]) {
      expect(
        () => parsePdfPageRanges(input, pageCount: 12),
        failure(PageRangeError.syntax),
      );
    }
    expect(
      () => parsePdfPageRanges(' ', pageCount: 1),
      failure(PageRangeError.empty),
    );
  });

  test('rejects overlaps, reversed ranges and unavailable pages', () {
    expect(
      () => parsePdfPageRanges('1-3, 3', pageCount: 4),
      failure(PageRangeError.duplicate),
    );
    expect(
      () => parsePdfPageRanges('3-1', pageCount: 4),
      failure(PageRangeError.reversed),
    );
    expect(
      () => parsePdfPageRanges('4-5', pageCount: 4),
      failure(PageRangeError.outOfBounds),
    );
  });

  test('checks work budgets before materializing oversized ranges', () {
    expect(
      () => parsePdfPageRanges('1-999999', pageCount: 999999),
      failure(PageRangeError.tooLarge),
    );
    expect(
      () => parsePdfPageRanges('1,3,5', pageCount: 5, maxGroups: 2),
      failure(PageRangeError.tooLarge),
    );
    expect(
      () => parsePdfPageRanges('1-3,5-6', pageCount: 8, maxSelectedPages: 4),
      failure(PageRangeError.tooLarge),
    );
    expect(
      () => parsePdfPageRanges('1' * 600, pageCount: 10),
      failure(PageRangeError.tooLarge),
    );
  });
}
