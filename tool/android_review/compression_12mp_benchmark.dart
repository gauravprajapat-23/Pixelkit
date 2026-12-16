// Host-only driver for the exact T01 codec. Invoke through bench_compression_12mp.py.
// Do not import this in the app; it has no Android, Flutter UI or network code.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:pixelkit/features/compressor/compressor_engine.dart';

typedef _CodecSample = ({
  CompressionResult? result,
  String? error,
  int? engineUs,
});

_CodecSample _testCodec(String inputPath, CompressionOptions options) {
  final Uint8List bytes;
  try {
    // Same offline file-to-worker boundary as the image editor. File I/O is
    // inside worker wall time but outside codec time.
    bytes = File(inputPath).readAsBytesSync();
  } on FileSystemException {
    return (result: null, error: 'fixtureReadFailed', engineUs: null);
  }
  final time = Stopwatch()..start();
  try {
    final result = compressImage(bytes, options);
    time.stop();
    return (result: result, error: null, engineUs: time.elapsedMicroseconds);
  } on CompressionException catch (error) {
    time.stop();
    return (
      result: null,
      error: error.code.name,
      engineUs: time.elapsedMicroseconds,
    );
  } on Object {
    time.stop();
    return (
      result: null,
      error: 'unexpectedCodecFailure',
      engineUs: time.elapsedMicroseconds,
    );
  }
}

bool _sameBytes(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

Future<void> main(List<String> args) async {
  if (args.length != 5) {
    stderr.writeln(
      'Expected INPUT SAMPLE_OUTPUT WARMUP RUNS TARGET_BYTES_OR_NONE',
    );
    exitCode = 64;
    return;
  }
  final warmups = int.tryParse(args[2]);
  final runs = int.tryParse(args[3]);
  final target = args[4] == 'none' ? null : int.tryParse(args[4]);
  if (warmups == null ||
      warmups < 1 ||
      warmups > 3 ||
      runs == null ||
      runs < 1 ||
      runs > 10 ||
      (args[4] != 'none' &&
          (target == null || target <= 0 || target > 33554432))) {
    stderr.writeln('Invalid host benchmark run or target bounds');
    exitCode = 64;
    return;
  }

  final inputPath = args[0];
  final sampleFile = File(args[1]);
  // The wrapper provides exclusively created scratch. Never overwrite a
  // previous output, follow a symlink, or write source-control files.
  final sourceRoot = File.fromUri(Platform.script).parent.parent.parent
      .resolveSymbolicLinksSync();
  final outputParent = sampleFile.parent.resolveSymbolicLinksSync();
  final separator = Platform.pathSeparator;
  if (outputParent == sourceRoot ||
      outputParent.startsWith('$sourceRoot$separator') ||
      FileSystemEntity.typeSync(sampleFile.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
    stderr.writeln('Expected a new sample output outside the source checkout');
    exitCode = 64;
    return;
  }

  final options = CompressionOptions(targetBytes: target);
  final records = <Map<String, Object?>>[];
  Uint8List? representative;
  var deterministic = true;
  var ok = true;
  for (var i = 0; i < warmups + runs; i++) {
    final outer = Stopwatch()..start();
    _CodecSample attempt;
    try {
      attempt = await Isolate.run(() => _testCodec(inputPath, options));
    } on Object {
      attempt = (result: null, error: 'workerFailure', engineUs: null);
    }
    outer.stop();
    final result = attempt.result;
    records.add({
      'phase': i < warmups ? 'warmup' : 'measured',
      'ordinal': i < warmups ? i + 1 : i - warmups + 1,
      'engine_us': attempt.engineUs,
      'worker_wall_us': outer.elapsedMicroseconds,
      'error': attempt.error,
      'input_bytes': result?.originalBytes,
      'output_bytes': result?.outputBytes,
      'width': result?.width,
      'height': result?.height,
      'mime': result?.mimeType,
      'quality_used': result?.qualityUsed,
      'target_met': result?.targetMet,
    });
    if (result == null) {
      ok = false;
    } else {
      final prior = representative;
      if (prior == null) {
        representative = result.bytes;
      } else if (!_sameBytes(prior, result.bytes)) {
        deterministic = false;
      }
    }
  }
  if (representative != null) {
    sampleFile.createSync(exclusive: true);
    sampleFile.writeAsBytesSync(representative, flush: true);
  }
  stdout.writeln(
    jsonEncode({
      'tool': 'PK-T01 compressImage',
      'engine': 'lib/features/compressor/compressor_engine.dart',
      'runtime': Platform.version,
      'os': Platform.operatingSystem,
      'logical_processors': Platform.numberOfProcessors,
      'process_peak_rss_bytes': ProcessInfo.maxRss,
      'quality': options.quality,
      'target_bytes': target,
      'planned_warmups': warmups,
      'planned_runs': runs,
      'records': records,
      'byte_identical_successful_outputs': representative == null
          ? null
          : deterministic,
    }),
  );
  if (!ok || !deterministic) exitCode = 1;
}
