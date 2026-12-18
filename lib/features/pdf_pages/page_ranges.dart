/// Bounded, ordered expressions such as "4, 1-2". Pages are 1-based.
enum PageRangeError {
  empty,
  syntax,
  reversed,
  outOfBounds,
  duplicate,
  tooLarge,
}

final class PageRangeException implements Exception {
  const PageRangeException(this.kind);
  final PageRangeError kind;
  String get message => switch (kind) {
    PageRangeError.empty => 'Enter at least one page or range.',
    PageRangeError.syntax =>
      'Use page numbers and ascending ranges, for example 1-3, 5.',
    PageRangeError.reversed =>
      'Write ranges from the smaller page number to the larger one.',
    PageRangeError.outOfBounds =>
      'One or more pages are outside this document.',
    PageRangeError.duplicate => 'Remove overlapping ranges or repeated pages.',
    PageRangeError.tooLarge =>
      'Too many pages or ranges. Choose a smaller set.',
  };
}

/// Keeps both groups and order so the editor can return one PDF or create a
/// separate file per supplied range. A single page is a group of one.
final class PdfPageSelection {
  const PdfPageSelection._(this.groups, this.pages);
  final List<List<int>> groups;
  final List<int> pages;
}

final _range = RegExp(r'^([1-9][0-9]{0,5})(?:\s*[-–]\s*([1-9][0-9]{0,5}))?$');

PdfPageSelection parsePdfPageRanges(
  String value, {
  required int pageCount,
  int maxSelectedPages = 80,
  int maxGroups = 24,
}) {
  if (pageCount < 1) throw const PageRangeException(PageRangeError.outOfBounds);
  RangeError.checkValueInInterval(maxSelectedPages, 1, 1000);
  RangeError.checkValueInInterval(maxGroups, 1, 100);
  if (value.length > 512) {
    throw const PageRangeException(PageRangeError.tooLarge);
  }
  final input = value.trim();
  if (input.isEmpty) throw const PageRangeException(PageRangeError.empty);
  final entries = input.split(',');
  if (entries.length > maxGroups) {
    throw const PageRangeException(PageRangeError.tooLarge);
  }
  final seen = <int>{};
  final groups = <List<int>>[];
  for (final entry in entries) {
    final match = _range.firstMatch(entry.trim());
    if (match == null) throw const PageRangeException(PageRangeError.syntax);
    final first = int.parse(match.group(1)!);
    final last = int.parse(match.group(2) ?? match.group(1)!);
    if (last < first) throw const PageRangeException(PageRangeError.reversed);
    if (first > pageCount || last > pageCount) {
      throw const PageRangeException(PageRangeError.outOfBounds);
    }
    if (last - first + 1 > maxSelectedPages - seen.length) {
      throw const PageRangeException(PageRangeError.tooLarge);
    }
    final next = <int>[];
    for (var number = first; number <= last; number++) {
      if (!seen.add(number)) {
        throw const PageRangeException(PageRangeError.duplicate);
      }
      next.add(number);
    }
    groups.add(List.unmodifiable(next));
  }
  return PdfPageSelection._(List.unmodifiable(groups), List.unmodifiable(seen));
}
