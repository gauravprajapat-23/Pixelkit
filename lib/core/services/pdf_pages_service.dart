import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';

import '../files/file_export.dart';
import '../files/pdf_input.dart';
import '../pdf/strict_pdf_pages.dart';

final class PdfPageRange {
  const PdfPageRange(this.first, this.last);
  final int first, last;
}

final class PdfDocumentInfo {
  const PdfDocumentInfo({required this.pageCount});
  final int pageCount;
}

final class PdfPagesOutput {
  const PdfPagesOutput({
    required this.stage,
    required this.pageCount,
    required this.byteCount,
  });
  final StagedExport stage;
  final int pageCount, byteCount;
  String get mimeType => 'application/pdf';
}

enum PdfPagesError {
  unavailable,
  busy,
  cancelled,
  invalidRequest,
  invalidSource,
  malformed,
  repairedXref,
  protectedPdf,
  unsupportedInteractive,
  invalidRange,
  resourceLimit,
  importFailed,
  verification,
  storage,
  failed,
}

final class PdfPagesFailure implements Exception {
  const PdfPagesFailure(this.kind, {this.sourceNumber});
  final PdfPagesError kind;
  final int? sourceNumber;

  String get message => switch (kind) {
    PdfPagesError.unavailable =>
      'PDF Merge and Split are not available in this build.',
    PdfPagesError.busy => 'Wait for the current PDF operation to finish.',
    PdfPagesError.cancelled => 'PDF operation cancelled.',
    PdfPagesError.invalidRequest =>
      'Choose PDFs and valid page ranges to continue.',
    PdfPagesError.invalidSource =>
      'This PDF is no longer available. Choose it again.',
    PdfPagesError.malformed => 'This PDF is damaged or incomplete.',
    PdfPagesError.repairedXref =>
      'This PDF has a damaged page index and cannot be safely copied.',
    PdfPagesError.protectedPdf =>
      'Encrypted or password-protected PDFs are not supported.',
    PdfPagesError.unsupportedInteractive => 'This PDF contains forms, annotations, signatures, scripts or attachments.',
    PdfPagesError.invalidRange =>
      'One or more requested pages are outside this document.',
    PdfPagesError.resourceLimit => 'This selection exceeds the supported number, size or complexity of pages.',
    PdfPagesError.importFailed => 'The selected pages could not be copied.',
    PdfPagesError.verification =>
      'The PDF output could not be verified. Nothing was saved.',
    PdfPagesError.storage =>
      'Could not store the temporary PDF. Check available device storage.',
    PdfPagesError.failed => 'Could not complete this PDF operation.',
  };
}

abstract interface class PdfPagesBackend {
  Future<bool> available();
  Future<PdfDocumentInfo> inspect(ImportedPdf source);
  Future<PdfPagesOutput> merge(List<ImportedPdf> sources);
  Future<List<PdfPagesOutput>> split(
    ImportedPdf source,
    List<PdfPageRange> ranges, {
    bool separate = false,
  });
  Future<void> cancel();
  Future<void> release(PdfPagesOutput output);
}

final class PdfPagesService implements PdfPagesBackend {
  const PdfPagesService({
    this.channel = const MethodChannel('pixelkit/pdf_pages'),
    this.exporter = const FileExport(),
  });

  static const maxPages = StrictPdfPages.maxPages;
  static const maxSeparateOutputs = 8;
  static const maxCombinedGroups = 24;
  static const _soname = 'libpdfium.so';
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  final MethodChannel channel;
  final FileExport exporter;
  static _Job? _active;

  @override
  Future<bool> available() async {
    try {
      // Configuration is not a load test. The native lease and isolated
      // worker verify PDFium only once the user starts a PDF operation.
      return identical(await channel.invokeMethod<Object?>('available'), true);
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<PdfDocumentInfo> inspect(ImportedPdf source) async {
    final result = await _run(_Operation.inspect, [source], const [], 0);
    return PdfDocumentInfo(pageCount: result.inspectedCount!);
  }

  @override
  Future<PdfPagesOutput> merge(List<ImportedPdf> sources) async {
    if (sources.length < 2) {
      throw const PdfPagesFailure(PdfPagesError.invalidRequest);
    }
    return (await _run(_Operation.merge, sources, const [], 1)).outputs.single;
  }

  @override
  Future<List<PdfPagesOutput>> split(
    ImportedPdf source,
    List<PdfPageRange> ranges, {
    bool separate = false,
  }) async {
    if (ranges.isEmpty) {
      throw const PdfPagesFailure(PdfPagesError.invalidRequest);
    }
    if (ranges.length > (separate ? maxSeparateOutputs : maxCombinedGroups)) {
      throw const PdfPagesFailure(PdfPagesError.resourceLimit);
    }
    var selected = 0;
    final ordered = <StrictPdfRange>[];
    for (final range in ranges) {
      if (range.first < 1 ||
          range.first > range.last ||
          range.last > maxPages) {
        throw const PdfPagesFailure(PdfPagesError.invalidRange);
      }
      selected += range.last - range.first + 1;
      if (selected > maxPages) {
        throw const PdfPagesFailure(PdfPagesError.resourceLimit);
      }
      ordered.add(StrictPdfRange(range.first, range.last));
    }
    return (await _run(
      separate ? _Operation.separate : _Operation.split,
      [source],
      ordered,
      separate ? ordered.length : 1,
    )).outputs;
  }

  @override
  Future<void> cancel() async {
    // Only the service that started this job can cancel it.
    final active = _active;
    if (active != null && identical(active.service, this)) active.cancel();
  }

  @override
  Future<void> release(PdfPagesOutput output) async {
    try {
      await exporter.release(output.stage);
    } on FileExportFailure {
      throw const PdfPagesFailure(PdfPagesError.storage);
    }
  }

  Future<_Result> _run(
    _Operation operation,
    List<ImportedPdf> sources,
    List<StrictPdfRange> ranges,
    int expectedOutputs,
  ) async {
    if (_active != null) throw const PdfPagesFailure(PdfPagesError.busy);
    if (sources.length > StrictPdfPages.maxSources) {
      throw const PdfPagesFailure(PdfPagesError.resourceLimit);
    }
    var aggregate = 0;
    final received = <_Input>[];
    for (final (index, pdf) in sources.indexed) {
      final number = index + 1;
      if (!_uuid.hasMatch(pdf.token) ||
          pdf.mimeType != 'application/pdf' ||
          pdf.byteCount < 1) {
        throw PdfPagesFailure(
          PdfPagesError.invalidSource,
          sourceNumber: number,
        );
      }
      aggregate += pdf.byteCount;
      if (aggregate > StrictPdfPages.maxInputBytes) {
        throw PdfPagesFailure(
          PdfPagesError.resourceLimit,
          sourceNumber: number,
        );
      }
      // Do not use the path, display name, or a URI supplied by the caller.
      received.add(_Input(pdf.token, pdf.byteCount));
    }
    final job = _Job(this);
    _active = job;
    _Lease? lease;
    final stages = <StagedExport>[];
    var keepStages = false;
    try {
      // Lease first. A build without PDFium does not allocate cache stages.
      lease = await _acquire();
      _checkpoint(job);
      for (var i = 0; i < expectedOutputs; i++) {
        final stage = await exporter.allocate();
        stages.add(stage);
        if (stage.path.split('/').last != stage.token ||
            !_uuid.hasMatch(stage.token) ||
            stages.take(i).any((existing) => existing.token == stage.token) ||
            !await _matchesCanonicalStage(stage, lease.outputRoot)) {
          throw const PdfPagesFailure(PdfPagesError.storage);
        }
        _checkpoint(job);
      }
      final done = await _spawnWorker(
        job,
        _Work(
          operation,
          lease.inputRoot,
          lease.outputRoot,
          received,
          ranges,
          stages.map((stage) => stage.token).toList(growable: false),
        ),
      );
      _checkpoint(job);
      if (done.failure != null) throw done.failure!;
      final count = done.inspectedCount;
      if (operation == _Operation.inspect) {
        if (count == null ||
            count < 1 ||
            count > maxPages ||
            done.outputs.isNotEmpty) {
          throw const PdfPagesFailure(PdfPagesError.verification);
        }
        keepStages = true;
        return _Result(count, const []);
      }
      if (count != null || done.outputs.length != stages.length) {
        throw const PdfPagesFailure(PdfPagesError.verification);
      }
      var bytes = 0;
      var pages = 0;
      final result = <PdfPagesOutput>[];
      for (var i = 0; i < done.outputs.length; i++) {
        final output = done.outputs[i];
        bytes += output.bytes;
        pages += output.pages;
        if (output.bytes < 1 ||
            output.pages < 1 ||
            bytes > StrictPdfPages.maxOutputBytes ||
            pages > maxPages) {
          throw const PdfPagesFailure(PdfPagesError.verification);
        }
        result.add(
          PdfPagesOutput(
            stage: stages[i],
            pageCount: output.pages,
            byteCount: output.bytes,
          ),
        );
      }
      keepStages = true;
      return _Result(null, List<PdfPagesOutput>.unmodifiable(result));
    } on FileExportFailure {
      throw const PdfPagesFailure(PdfPagesError.storage);
    } finally {
      try {
        if (lease != null && !job.lifecycleUncertain) {
          // The worker has exited only after FPDF_DestroyLibrary. A VM
          // error without a clean completion leaves the lease quarantined.
          try {
            await channel.invokeMethod<void>('release', {'lease': lease.token});
          } on PlatformException {
            // Never force-clear the process lease outside its own gate.
          } on MissingPluginException {
            // The old process keeps the lease until restart.
          }
        }
        if (!keepStages || job.cancelled) {
          final seen = <String>{};
          for (final stage in stages) {
            if (!seen.add(stage.token)) continue;
            try {
              await exporter.release(stage);
            } on FileExportFailure {
              // Private startup pruning is the fallback. Nothing was saved.
            }
          }
        }
      } finally {
        if (identical(_active, job)) _active = null;
      }
      _checkpoint(job);
    }
  }

  static Future<bool> _matchesCanonicalStage(
    StagedExport stage,
    String root,
  ) async {
    try {
      return await File(stage.path).resolveSymbolicLinks() ==
          '$root/${stage.token}';
    } on FileSystemException {
      return false;
    }
  }

  Future<_Lease> _acquire() async {
    try {
      final data = await channel.invokeMapMethod<String, Object?>('acquire');
      final token = data?['lease'];
      final input = data?['inputRoot'];
      final output = data?['outputRoot'];
      if (token is! String ||
          !_uuid.hasMatch(token) ||
          input is! String ||
          output is! String ||
          !input.startsWith('/') ||
          !input.endsWith('/pixelkit_pdf_input') ||
          output !=
              '${input.substring(0, input.length - '/pixelkit_pdf_input'.length)}/pixelkit_output') {
        if (token is String && _uuid.hasMatch(token)) {
          await channel.invokeMethod<void>('release', {'lease': token});
        }
        throw const PdfPagesFailure(PdfPagesError.unavailable);
      }
      return _Lease(token, input, output);
    } on PlatformException catch (e) {
      throw PdfPagesFailure(switch (e.code) {
        'busy' => PdfPagesError.busy,
        'storage' => PdfPagesError.storage,
        _ => PdfPagesError.unavailable,
      });
    } on MissingPluginException {
      throw const PdfPagesFailure(PdfPagesError.unavailable);
    }
  }

  static void _checkpoint(_Job job) {
    if (job.cancelled) throw const PdfPagesFailure(PdfPagesError.cancelled);
  }

  static Future<_Done> _spawnWorker(_Job job, _Work work) async {
    final events = ReceivePort();
    final terminated = Completer<void>();
    _Done? result;
    job.lifecycleUncertain = true;
    events.listen((Object? event) {
      switch (event) {
        case SendPort port:
          job.control = port;
          if (job.cancelled) port.send(true);
        case _Done done:
          result = done;
          job.lifecycleUncertain = false;
        case null:
          if (!terminated.isCompleted) terminated.complete();
        default:
          // Unexpected VM error is deliberately not shown or logged.
          result = _Done.failure(const PdfPagesFailure(PdfPagesError.failed));
          job.lifecycleUncertain = true;
      }
    });
    try {
      await Isolate.spawn(
        _workEntry,
        (events.sendPort, work),
        onError: events.sendPort,
        onExit: events.sendPort,
        errorsAreFatal: true,
      );
      await terminated.future;
      return result ??
          _Done.failure(const PdfPagesFailure(PdfPagesError.failed));
    } on IsolateSpawnException {
      job.lifecycleUncertain = false;
      throw const PdfPagesFailure(PdfPagesError.failed);
    } finally {
      events.close();
      job.control = null;
    }
  }

  static Future<void> _workEntry((SendPort, _Work) job) async {
    final (events, work) = job;
    final control = ReceivePort();
    var cancelled = false;
    control.listen((_) => cancelled = true);
    events.send(control.sendPort);
    Future<void> checkpoint() async {
      await Future<void>.delayed(Duration.zero);
      if (cancelled) throw const PdfPagesFailure(PdfPagesError.cancelled);
    }

    StrictPdfPages? worker;
    _Done done;
    try {
      await checkpoint();
      worker = StrictPdfPages.openIsolated(modulePath: _soname);
      final sources = <Uint8List>[];
      for (final (index, source) in work.sources.indexed) {
        await checkpoint();
        sources.add(_readSource(work.inputRoot, source, index + 1));
      }
      if (work.operation == _Operation.inspect) {
        final count = worker.inspectPageCount(sources.single);
        await checkpoint();
        done = _Done(inspectedCount: count, outputs: const []);
      } else {
        var bytes = 0;
        final outputs = <_Output>[];
        Future<void> stage(StrictPdfResult output) async {
          await checkpoint();
          if (output.bytes.length > StrictPdfPages.maxOutputBytes - bytes) {
            throw const PdfPagesFailure(PdfPagesError.resourceLimit);
          }
          await _writeStage(
            work.outputRoot,
            work.stages[outputs.length],
            output.bytes,
            checkpoint,
          );
          bytes += output.bytes.length;
          outputs.add(_Output(output.pageCount, output.bytes.length));
        }

        switch (work.operation) {
          case _Operation.merge:
            await stage(worker.merge(sources));
          case _Operation.split:
            await stage(worker.split(sources.single, work.ranges));
          case _Operation.separate:
            await worker.splitEach(sources.single, work.ranges, stage);
          case _Operation.inspect:
            throw const PdfPagesFailure(PdfPagesError.failed);
        }
        done = _Done(outputs: outputs);
      }
    } on StrictPdfException catch (error) {
      done = _Done.failure(
        PdfPagesFailure(switch (error.code) {
          StrictPdfError.nativeUnavailable ||
          StrictPdfError.workerClosed => PdfPagesError.unavailable,
          StrictPdfError.malformed => PdfPagesError.malformed,
          StrictPdfError.repairedXref => PdfPagesError.repairedXref,
          StrictPdfError.protectedPdf => PdfPagesError.protectedPdf,
          StrictPdfError.unsupportedInteractive =>
            PdfPagesError.unsupportedInteractive,
          StrictPdfError.invalidRange => PdfPagesError.invalidRange,
          StrictPdfError.resourceLimit => PdfPagesError.resourceLimit,
          StrictPdfError.importFailed => PdfPagesError.importFailed,
          StrictPdfError.outputVerificationFailed => PdfPagesError.verification,
        }, sourceNumber: error.sourceNumber),
      );
    } on PdfPagesFailure catch (error) {
      done = _Done.failure(error);
    } on FileSystemException {
      done = _Done.failure(const PdfPagesFailure(PdfPagesError.storage));
    } catch (_) {
      done = _Done.failure(const PdfPagesFailure(PdfPagesError.failed));
    } finally {
      worker?.dispose();
      control.close();
    }
    Isolate.exit(events, done);
  }

  static File _privateFile(String base, String token) {
    if (!_uuid.hasMatch(token)) {
      throw const PdfPagesFailure(PdfPagesError.invalidSource);
    }
    final file = File('$base/$token');
    if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        file.resolveSymbolicLinksSync() != file.path) {
      throw const PdfPagesFailure(PdfPagesError.invalidSource);
    }
    return file;
  }

  static Uint8List _readSource(String root, _Input source, int number) {
    try {
      final file = _privateFile(root, source.token).openSync();
      try {
        if (file.lengthSync() != source.bytes) {
          throw PdfPagesFailure(
            PdfPagesError.invalidSource,
            sourceNumber: number,
          );
        }
        final result = file.readSync(source.bytes);
        if (result.length != source.bytes || file.readByteSync() != -1) {
          throw PdfPagesFailure(
            PdfPagesError.invalidSource,
            sourceNumber: number,
          );
        }
        return result;
      } finally {
        file.closeSync();
      }
    } on FileSystemException {
      throw PdfPagesFailure(PdfPagesError.invalidSource, sourceNumber: number);
    } on PdfPagesFailure {
      throw PdfPagesFailure(PdfPagesError.invalidSource, sourceNumber: number);
    }
  }

  static Future<void> _writeStage(
    String root,
    String token,
    Uint8List bytes,
    Future<void> Function() checkpoint,
  ) async {
    final File staged;
    try {
      staged = _privateFile(root, token);
    } on PdfPagesFailure {
      throw const PdfPagesFailure(PdfPagesError.storage);
    }
    if (await staged.length() != 0) {
      throw const PdfPagesFailure(PdfPagesError.storage);
    }
    final sink = await staged.open(mode: FileMode.write);
    try {
      for (var offset = 0; offset < bytes.length; offset += 65536) {
        final end = (offset + 65536).clamp(0, bytes.length);
        await sink.writeFrom(bytes, offset, end);
        await checkpoint();
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    final proof = await staged.open();
    try {
      if (await proof.length() != bytes.length) {
        throw const PdfPagesFailure(PdfPagesError.verification);
      }
      for (var offset = 0; offset < bytes.length; offset += 65536) {
        final end = (offset + 65536).clamp(0, bytes.length);
        final block = await proof.read(end - offset);
        if (block.length != end - offset) {
          throw const PdfPagesFailure(PdfPagesError.verification);
        }
        for (var i = 0; i < block.length; i++) {
          if (block[i] != bytes[offset + i]) {
            throw const PdfPagesFailure(PdfPagesError.verification);
          }
        }
        await checkpoint();
      }
      if (await proof.readByte() != -1) {
        throw const PdfPagesFailure(PdfPagesError.verification);
      }
    } finally {
      await proof.close();
    }
  }
}

enum _Operation { inspect, merge, split, separate }

final class _Job {
  _Job(this.service);
  final PdfPagesService service;
  bool cancelled = false;
  bool lifecycleUncertain = false;
  SendPort? control;
  void cancel() {
    cancelled = true;
    control?.send(true);
  }
}

final class _Lease {
  const _Lease(this.token, this.inputRoot, this.outputRoot);
  final String token, inputRoot, outputRoot;
}

final class _Input {
  const _Input(this.token, this.bytes);
  final String token;
  final int bytes;
}

final class _Work {
  const _Work(
    this.operation,
    this.inputRoot,
    this.outputRoot,
    this.sources,
    this.ranges,
    this.stages,
  );
  final _Operation operation;
  final String inputRoot, outputRoot;
  final List<_Input> sources;
  final List<StrictPdfRange> ranges;
  final List<String> stages;
}

final class _Output {
  const _Output(this.pages, this.bytes);
  final int pages, bytes;
}

final class _Done {
  const _Done({this.inspectedCount, required this.outputs}) : failure = null;
  const _Done.failure(this.failure) : inspectedCount = null, outputs = const [];
  final int? inspectedCount;
  final PdfPagesFailure? failure;
  final List<_Output> outputs;
}

final class _Result {
  const _Result(this.inspectedCount, this.outputs);
  final int? inspectedCount;
  final List<PdfPagesOutput> outputs;
}
