import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/files/file_export.dart';
import '../../core/files/pdf_input.dart';
import '../../core/history/app_export_history.dart';
import '../../core/services/pdf_pages_service.dart';
import 'page_ranges.dart';

/// Route only after the Android PDF page-operation capability is accepted.
class PdfMergeScreen extends _PdfPagesScreen {
  const PdfMergeScreen({
    super.key,
    super.input,
    super.pages,
    super.export,
    super.history,
  }) : super(merge: true);
}

/// Route only after the Android PDF page-operation capability is accepted.
class PdfSplitScreen extends _PdfPagesScreen {
  const PdfSplitScreen({
    super.key,
    super.input,
    super.pages,
    super.export,
    super.history,
  }) : super(merge: false);
}

class _PdfPagesScreen extends StatefulWidget {
  const _PdfPagesScreen({
    super.key,
    required this.merge,
    this.input = const PdfInput(),
    this.pages = const PdfPagesService(),
    this.export = const FileExport(),
    this.history,
  });

  final bool merge;
  final PdfInput input;
  final PdfPagesBackend pages;
  final FileExport export;
  final AppExportHistory? history;

  @override
  State<_PdfPagesScreen> createState() => _PdfPagesScreenState();
}

enum _Work { selecting, inspecting, processing, delivering }

typedef _Document = ({ImportedPdf file, int pages});

final class _Output {
  _Output(this.file, this.title, this.filename);
  final PdfPagesOutput file;
  final String title, filename;
}

class _PdfPagesScreenState extends State<_PdfPagesScreen> {
  final _documents = <_Document>[];
  final _range = TextEditingController();
  List<_Output> _outputs = [];
  Future<void>? _active;
  _Work? _work;
  bool _cancelled = false;
  bool _localFallback = false;
  bool _separate = false;
  String? _notice;
  String? _error;

  bool get _busy => _work != null;
  int get _allPages => _documents.fold(0, (n, item) => n + item.pages);

  static Future<void> _quiet(Future<void> Function() operation) async {
    try {
      await operation();
    } on Exception {
      // The owned private cache is pruned if immediate cleanup is unavailable.
    }
  }

  @override
  void dispose() {
    _range.dispose();
    final active = _active;
    final work = _work;
    final input = widget.input;
    final pages = widget.pages;
    final docs = List<_Document>.of(_documents);
    final outputs = _outputs;
    unawaited(() async {
      if (work == _Work.selecting) {
        await _quiet(input.cancel);
      } else if (work == _Work.processing || work == _Work.inspecting) {
        await _quiet(pages.cancel);
      }
      if (active != null) await _quiet(() => active);
      for (final doc in docs) {
        await _quiet(() => input.release(doc.file));
      }
      for (final output in outputs) {
        await _quiet(() => pages.release(output.file));
      }
    }());
    super.dispose();
  }

  Future<void> _run(_Work phase, Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _work = phase;
      _cancelled = false;
      _notice = null;
      _error = null;
    });
    final pending = Future<void>.sync(action);
    _active = pending;
    try {
      await pending;
    } on PdfPagesFailure catch (error) {
      if (!mounted) return;
      setState(() {
        if (_cancelled || error.kind == PdfPagesError.cancelled) {
          _notice = 'Operation cancelled.';
        } else {
          _error = error.message;
        }
      });
    } on FileExportFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Exception {
      if (mounted) {
        setState(() {
          if (_cancelled) {
            _notice = 'Operation cancelled.';
          } else {
            _error = 'Could not complete the PDF operation. Try again.';
          }
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _work = null;
          _active = null;
          _cancelled = false;
        });
      }
    }
  }

  void _dropOutputs() {
    final previous = _outputs;
    _outputs = [];
    final pages = widget.pages;
    for (final output in previous) {
      unawaited(_quiet(() => pages.release(output.file)));
    }
  }

  Future<void> _pick({
    bool localOnly = false,
  }) => _run(_Work.selecting, () async {
    final input = widget.input;
    final pages = widget.pages;
    final existing = _documents.map((document) => document.file.token).toSet();
    var selected = <ImportedPdf>[];
    var adopted = false;
    try {
      if (widget.merge) {
        final remaining = PdfInput.maxBatchItems - _documents.length;
        if (remaining < 1) return;
        selected =
            await input.pickPdfs(localOnly: localOnly, limit: remaining) ?? [];
      } else {
        final single = await input.pickPdf(localOnly: localOnly);
        if (single != null) selected = [single];
      }
      if (selected.isEmpty || !mounted) return;
      final bytes =
          (widget.merge
              ? _documents.fold<int>(0, (n, doc) => n + doc.file.byteCount)
              : 0) +
          selected.fold<int>(0, (n, file) => n + file.byteCount);
      if (bytes > PdfInput.maxBatchBytes) {
        throw const PdfInputFailure(PdfInputError.batchOversized);
      }
      if (selected.any((file) => existing.contains(file.token))) {
        throw const PdfInputFailure(PdfInputError.unavailable);
      }
      setState(() => _work = _Work.inspecting);
      final checked = <_Document>[];
      for (final document in selected) {
        if (_cancelled || !mounted) break;
        final info = await pages.inspect(document);
        if (info.pageCount < 1) {
          // A successful bridge call must contain a real verified count.
          throw const FileExportFailure(FileExportError.verify);
        }
        checked.add((file: document, pages: info.pageCount));
      }
      if (!mounted) return;
      if (_cancelled) {
        setState(() => _notice = 'Operation cancelled.');
        return;
      }
      if (checked.length != selected.length) return;
      final old = widget.merge ? <_Document>[] : List<_Document>.of(_documents);
      setState(() {
        _localFallback = false;
        _dropOutputs();
        if (!widget.merge) {
          _documents.clear();
          _range.clear();
        }
        _documents.addAll(checked);
      });
      adopted = true;
      for (final doc in old) {
        unawaited(_quiet(() => input.release(doc.file)));
      }
    } on PdfInputFailure catch (error) {
      if (mounted) {
        setState(() {
          _localFallback = error.canChooseLocal;
          _error = error.message;
        });
      }
    } finally {
      if (!adopted) {
        for (final file in selected.where(
          (file) => !existing.contains(file.token),
        )) {
          await _quiet(() => input.release(file));
        }
      }
    }
  });

  void _move(int at, int offset) {
    final target = at + offset;
    if (_busy || target < 0 || target >= _documents.length) return;
    setState(() {
      final moved = _documents.removeAt(at);
      _documents.insert(target, moved);
      _dropOutputs();
      _notice = null;
      _error = null;
    });
  }

  void _remove(int at) {
    if (_busy) return;
    final input = widget.input;
    setState(() {
      final prior = _documents.removeAt(at);
      _dropOutputs();
      _notice = null;
      _error = null;
      unawaited(_quiet(() => input.release(prior.file)));
    });
  }

  void _cancel() {
    if (_cancelled ||
        (_work != _Work.inspecting && _work != _Work.processing)) {
      return;
    }
    setState(() => _cancelled = true);
    unawaited(_quiet(widget.pages.cancel));
  }

  Future<void> _prepare() async {
    if (_busy) return;
    final merge = widget.merge;
    if (_documents.length < (merge ? 2 : 1)) return;
    if (merge && _allPages > PdfPagesService.maxPages) {
      setState(
        () => _error =
            'Choose PDFs with at most ${PdfPagesService.maxPages} pages combined.',
      );
      return;
    }
    PdfPageSelection? selection;
    if (!merge) {
      try {
        selection = _parseRange();
      } on PageRangeException catch (error) {
        setState(() => _error = error.message);
        return;
      }
    }
    FocusScope.of(context).unfocus();
    final docs = _documents.map((item) => item.file).toList(growable: false);
    final total = _allPages;
    final groups = selection?.groups ?? [];
    final separate = _separate;
    final pagesCount = selection?.pages.length ?? total;
    final expectedCounts = separate && !merge
        ? groups.map((group) => group.length).toList()
        : [pagesCount];
    final backend = widget.pages;
    await _run(_Work.processing, () async {
      List<PdfPagesOutput> stages = [];
      var adopted = false;
      try {
        if (merge) {
          stages = [await backend.merge(docs)];
        } else {
          final ranges = [
            for (final group in groups) PdfPageRange(group.first, group.last),
          ];
          stages = await backend.split(docs.single, ranges, separate: separate);
        }
        if (!mounted) return;
        if (_cancelled) {
          setState(() => _notice = 'Operation cancelled.');
          return;
        }
        if (stages.length != expectedCounts.length ||
            stages.map((item) => item.stage.token).toSet().length !=
                stages.length) {
          throw const FileExportFailure(FileExportError.verify);
        }
        final next = <_Output>[];
        for (var i = 0; i < stages.length; i++) {
          final output = stages[i];
          if (output.mimeType != 'application/pdf' ||
              output.pageCount != expectedCounts[i] ||
              output.byteCount <= 0) {
            throw const FileExportFailure(FileExportError.verify);
          }
          final label = merge
              ? 'Merged PDF'
              : separate
              ? 'Range ${i + 1}: ${_groupLabel(groups[i])}'
              : 'Selected pages';
          final suffix = merge
              ? 'Merged'
              : separate
              ? 'Split-${(i + 1).toString().padLeft(2, '0')}'
              : 'Split';
          next.add(_Output(output, label, 'PixelKit-$suffix.pdf'));
        }
        setState(() {
          _dropOutputs();
          _outputs = next;
        });
        adopted = true;
      } finally {
        if (!adopted) {
          for (final output in stages) {
            await _quiet(() => backend.release(output));
          }
        }
      }
    });
  }

  static String _groupLabel(List<int> group) => group.length == 1
      ? 'Page ${group.single}'
      : 'Pages ${group.first}–${group.last}';

  Future<void> _deliver(
    _Output output, {
    bool share = false,
  }) => _run(_Work.delivering, () async {
    final exporter = widget.export;
    final history = widget.history;
    final toolId = widget.merge ? 'pdf-merge' : 'pdf-split';
    const mime = 'application/pdf';
    if (share) {
      await exporter.share(
        output.file.stage,
        displayName: output.filename,
        mimeType: mime,
      );
      return;
    }
    final dest = await exporter.save(
      output.file.stage,
      displayName: output.filename,
      mimeType: mime,
    );
    if (dest == null) {
      if (mounted) setState(() => _notice = 'Save cancelled.');
      return;
    }
    if (dest.byteCount != output.file.byteCount) {
      throw const FileExportFailure(FileExportError.verify);
    }
    if (mounted) setState(() => _notice = 'Saved as ${dest.displayName}');
    try {
      await history?.recordVerified(
        operationId:
            '${output.file.stage.token}_${DateTime.now().microsecondsSinceEpoch}',
        toolId: toolId,
        destination: dest,
      );
    } on Exception {
      if (mounted) {
        setState(
          () => _error = 'File saved, but it could not be added to History.',
        );
      }
    }
  });

  static String _pagesText(int n) => '$n ${n == 1 ? 'page' : 'pages'}';

  Widget _docCard(BuildContext context, _Document document, int index) {
    final name = document.file.displayName;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            if (widget.merge)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Text(
                  '${index + 1}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
                  Text(_pagesText(document.pages)),
                ],
              ),
            ),
            if (widget.merge)
              Wrap(
                children: [
                  IconButton(
                    tooltip: 'Move $name up',
                    onPressed: _busy || index == 0
                        ? null
                        : () => _move(index, -1),
                    icon: const Icon(Icons.keyboard_arrow_up_rounded),
                  ),
                  IconButton(
                    tooltip: 'Move $name down',
                    onPressed: _busy || index + 1 == _documents.length
                        ? null
                        : () => _move(index, 1),
                    icon: const Icon(Icons.keyboard_arrow_down_rounded),
                  ),
                  IconButton(
                    tooltip: 'Remove $name',
                    onPressed: _busy ? null : () => _remove(index),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _resultCard(BuildContext context, _Output output) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(output.title, style: Theme.of(context).textTheme.titleMedium),
          Text('${_pagesText(output.file.pageCount)} · PDF'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _busy ? null : () => _deliver(output),
                icon: const Icon(Icons.save_alt_outlined),
                label: const Text('Save PDF'),
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _deliver(output, share: true),
                icon: const Icon(Icons.share_outlined),
                label: const Text('Share PDF'),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  PdfPageSelection _parseRange() => parsePdfPageRanges(
    _range.text,
    pageCount: _allPages,
    maxSelectedPages: PdfPagesService.maxPages,
    maxGroups: _separate
        ? PdfPagesService.maxSeparateOutputs
        : PdfPagesService.maxCombinedGroups,
  );

  PdfPageSelection? get _rangePreview {
    if (widget.merge || _documents.isEmpty) return null;
    try {
      return _parseRange();
    } on PageRangeException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final merge = widget.merge;
    final docs = _documents;
    final preview = _rangePreview;
    final pickLabel = merge
        ? 'Add PDFs'
        : docs.isEmpty
        ? 'Choose PDF'
        : 'Change PDF';
    final action = merge ? 'Merge PDFs' : 'Split PDF';
    final work = _work;
    final pickingFull = merge && docs.length >= PdfInput.maxBatchItems;
    return PopScope(
      canPop: work != _Work.delivering,
      child: Scaffold(
        appBar: AppBar(title: Text(action)),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(
                merge
                    ? 'Combine PDFs in the order you choose'
                    : 'Choose the pages to extract',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              const Text(
                'Works on your device. Originals stay unchanged. '
                'Password-protected and unsupported interactive PDFs are not accepted.',
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy || pickingFull ? null : _pick,
                icon: const Icon(Icons.note_add_outlined),
                label: Text(pickLabel),
              ),
              if (_localFallback)
                TextButton(
                  onPressed: _busy || pickingFull
                      ? null
                      : () => _pick(localOnly: true),
                  child: Text(
                    merge ? 'Choose local PDFs' : 'Choose a local PDF',
                  ),
                ),
              if (merge && docs.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  '${docs.length} ${docs.length == 1 ? 'PDF' : 'PDFs'} · ${_pagesText(_allPages)}',
                ),
                const Text('Use the arrows to change the order.'),
              ],
              for (var i = 0; i < docs.length; i++)
                _docCard(context, docs[i], i),
              if (merge && docs.length < 2)
                const Text('Select at least two PDFs to merge.'),
              if (!merge && docs.isNotEmpty) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _range,
                  enabled: !_busy,
                  maxLength: 512,
                  decoration: InputDecoration(
                    labelText: 'Page numbers or ranges',
                    helperText: '1–$_allPages. Example: 1-3, 5',
                  ),
                  onChanged: (_) => setState(() {
                    _dropOutputs();
                    _notice = null;
                    _error = null;
                  }),
                ),
                const Text('Pages are saved in the order you enter.'),
                if (preview != null)
                  Text(
                    '${_pagesText(preview.pages.length)} selected · ${preview.groups.length} ${preview.groups.length == 1 ? 'range' : 'ranges'}',
                  ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('One PDF'),
                      selected: !_separate,
                      onSelected: _busy ? null : (_) => _setSeparate(false),
                    ),
                    ChoiceChip(
                      label: const Text('One PDF per range'),
                      selected: _separate,
                      onSelected: _busy ? null : (_) => _setSeparate(true),
                    ),
                  ],
                ),
              ],
              if (work != null) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _cancelled
                        ? 'Cancelling…'
                        : switch (work) {
                            _Work.selecting => 'Preparing selected PDFs…',
                            _Work.inspecting => 'Checking documents…',
                            _Work.processing =>
                              'Preparing and verifying the PDFs…',
                            _Work.delivering => 'Opening file destination…',
                          },
                  ),
                ),
                if (work == _Work.processing || work == _Work.inspecting)
                  TextButton(
                    onPressed: _cancelled ? null : _cancel,
                    child: const Text('Cancel operation'),
                  ),
              ] else ...[
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: docs.length >= (merge ? 2 : 1) ? _prepare : null,
                  child: Text(action),
                ),
              ],
              if (_error case final error?)
                Semantics(liveRegion: true, child: Text(error)),
              if (_notice case final notice?)
                Semantics(liveRegion: true, child: Text(notice)),
              for (final output in _outputs) _resultCard(context, output),
            ],
          ),
        ),
      ),
    );
  }

  void _setSeparate(bool value) {
    if (_separate == value || _busy) return;
    setState(() {
      _separate = value;
      _dropOutputs();
      _notice = null;
      _error = null;
    });
  }
}
