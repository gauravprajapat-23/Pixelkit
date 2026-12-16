import 'dart:async';
import 'dart:collection';

enum JobPhase {
  queued,
  running,
  cancelling,
  succeeded,
  cancelled,
  failed;

  bool get isTerminal => switch (this) {
    succeeded || cancelled || failed => true,
    _ => false,
  };
}

/// Stable error codes; exceptions and stack traces can contain paths or content
/// and are deliberately omitted from job results.
enum JobFailureCode {
  queueFull,
  schedulerClosed,
  invalidInput,
  consentRequired,
  unsupported,
  io,
  verificationFailed,
  cleanupFailed,
  unexpected,
}

/// Operations may throw this when they have a known, user-actionable error.
final class JobException implements Exception {
  const JobException(this.code);
  final JobFailureCode code;
}

sealed class JobOutcome<T> {
  const JobOutcome();
}

final class JobSuccess<T> extends JobOutcome<T> {
  const JobSuccess(this.value);
  final T value;
}

final class JobCancelled<T> extends JobOutcome<T> {
  const JobCancelled();
}

final class JobFailure<T> extends JobOutcome<T> {
  const JobFailure(this.code);
  final JobFailureCode code;
}

final class JobSnapshot {
  const JobSnapshot._(this.id, this.phase, this.progress);
  final int id;
  final JobPhase phase;

  /// Fraction in [0, 1], or null when there is not yet a determinate estimate.
  /// Failure and cancellation preserve the latest known fraction.
  final double? progress;
}

/// Passed to an operation, never reused for a different job.
///
/// The scheduler does not interrupt native or CPU-heavy work itself. Use a
/// worker isolate or an asynchronous native adapter, add checkpoints, and
/// connect cancellation to the underlying operation if possible. A job owns its
/// slot until the operation settles, including any asynchronous cleanup.
final class JobContext {
  JobContext._(this._isRunning, this._report, this._seal);

  final bool Function() _isRunning;
  final void Function(double?) _report;
  final bool Function() _seal;
  final Completer<void> _cancellation = Completer<void>();

  bool get isCancellationRequested => _cancellation.isCompleted;

  /// Resolves only on cancellation. Resolve/close any adapter-specific wait
  /// in its normal completion path; this is not a job-completion future.
  Future<void> get whenCancelled => _cancellation.future;

  /// Call before and after async steps and before any durable publication.
  void checkpoint() {
    if (isCancellationRequested) throw const _Cancelled();
  }

  /// Marks the bounded irreversible publication step. Throws if cancellation
  /// was already accepted. Subsequent cancel requests return false. Do not use
  /// this for processing or cleanup steps that could still honor cancellation.
  void beginCommit() {
    checkpoint();
    if (!_seal()) throw StateError('Job is not running');
  }

  /// Ignores stale, late, and regressive updates. An invalid numeric estimate
  /// throws while the job is running. Null is only an initial estimate.
  void reportProgress(double? progress) {
    if (!_isRunning()) return;
    if (progress != null &&
        (!progress.isFinite || progress < 0 || progress > 1)) {
      throw RangeError.range(progress, 0, 1, 'progress');
    }
    _report(progress);
  }
}

typedef JobOperation<T> = FutureOr<T> Function(JobContext context);

final class JobHandle<T> {
  JobHandle._(this._job);
  final _Job<T> _job;

  JobSnapshot get snapshot => _job.snapshot;

  /// Broadcast stream of subsequent snapshots. Read [snapshot] for the current
  /// value when first subscribing. Terminal state is emitted exactly once.
  Stream<JobSnapshot> get updates => _job._updates.stream;

  /// Returns a typed outcome rather than completing with an exception.
  Future<JobOutcome<T>> get result => _job._result.future;

  /// Returns whether this invocation accepted a new cancellation request.
  bool cancel() => _job.cancel();
}

/// FIFO asynchronous admission with explicit bounds and typed outcomes.
/// This is not a worker pool; callers choose their isolate/native executor.
final class JobScheduler {
  JobScheduler({this.maxConcurrent = 1, this.maxQueued = 8}) {
    RangeError.checkValueInInterval(maxConcurrent, 1, 0x7fffffff);
    RangeError.checkValueInInterval(maxQueued, 0, 0x7fffffff);
  }

  final int maxConcurrent;
  final int maxQueued;
  final ListQueue<_JobControl> _pending = ListQueue<_JobControl>();
  final Set<_JobControl> _running = {};
  final Completer<void> _drained = Completer<void>();
  int _nextId = 1;
  bool _closed = false;

  int get queuedCount => _pending.length;
  int get activeCount => _running.length;

  JobHandle<T> submit<T>(JobOperation<T> operation) {
    final job = _Job<T>(_nextId++, operation, _finish);
    if (_closed) {
      job._fail(JobFailureCode.schedulerClosed);
    } else if (_running.length >= maxConcurrent &&
        _pending.length >= maxQueued) {
      job._fail(JobFailureCode.queueFull);
    } else {
      _pending.addLast(job);
      _pump();
    }
    return JobHandle<T>._(job);
  }

  /// Stops admission, cancels jobs where possible and waits for active cleanup.
  /// An uncooperative operation or bounded commit must return before disposal.
  Future<void> close() {
    if (!_closed) {
      _closed = true;
      for (final job in _pending.toList()) {
        job.cancel();
      }
      for (final job in _running.toList()) {
        job.cancel();
      }
      _notifyDrained();
    }
    return _drained.future;
  }

  void _pump() {
    while (!_closed && _pending.isNotEmpty && _running.length < maxConcurrent) {
      final job = _pending.removeFirst();
      _running.add(job);
      job.start();
    }
  }

  void _finish(_JobControl job) {
    _pending.remove(job);
    _running.remove(job);
    _pump();
    _notifyDrained();
  }

  void _notifyDrained() {
    if (_closed &&
        _pending.isEmpty &&
        _running.isEmpty &&
        !_drained.isCompleted) {
      _drained.complete();
    }
  }
}

abstract interface class _JobControl {
  bool cancel();
  void start();
}

final class _Cancelled implements Exception {
  const _Cancelled();
}

final class _Job<T> implements _JobControl {
  _Job(int id, this._operation, this._onFinish)
    : snapshot = JobSnapshot._(id, JobPhase.queued, null) {
    _context = JobContext._(
      () => snapshot.phase == JobPhase.running,
      _report,
      () {
        if (snapshot.phase != JobPhase.running || _committing) return false;
        _committing = true;
        return true;
      },
    );
  }

  final JobOperation<T> _operation;
  final void Function(_JobControl job) _onFinish;
  final StreamController<JobSnapshot> _updates = StreamController.broadcast();
  final Completer<JobOutcome<T>> _result = Completer<JobOutcome<T>>();
  late final JobContext _context;
  JobSnapshot snapshot;
  bool _committing = false;

  @override
  void start() {
    _publish(JobPhase.running, null);
    // Return the handle before calling user code, and avoid running work for
    // a job cancelled during the same event-loop turn.
    unawaited(Future<void>.microtask(_run));
  }

  Future<void> _run() async {
    try {
      _context.checkpoint();
      final value = await _operation(_context);
      _context.checkpoint();
      _finish(JobSuccess<T>(value), JobPhase.succeeded);
    } on _Cancelled {
      _finish(JobCancelled<T>(), JobPhase.cancelled);
    } on JobException catch (failure) {
      // Keep failures to safely clean up visible even after cancellation.
      if (_context.isCancellationRequested &&
          failure.code != JobFailureCode.cleanupFailed) {
        _finish(JobCancelled<T>(), JobPhase.cancelled);
      } else {
        _fail(failure.code);
      }
    } on Object {
      if (_context.isCancellationRequested) {
        _finish(JobCancelled<T>(), JobPhase.cancelled);
      } else {
        _fail(JobFailureCode.unexpected);
      }
    }
  }

  @override
  bool cancel() {
    switch (snapshot.phase) {
      case JobPhase.queued:
        _context._cancellation.complete();
        _finish(JobCancelled<T>(), JobPhase.cancelled);
        return true;
      case JobPhase.running:
        if (_committing) return false;
        _context._cancellation.complete();
        _publish(JobPhase.cancelling, snapshot.progress);
        return true;
      default:
        return false;
    }
  }

  void _report(double? progress) {
    final current = snapshot.progress;
    if (progress == null || (current != null && progress <= current)) return;
    _publish(JobPhase.running, progress);
  }

  void _fail(JobFailureCode code) {
    _finish(JobFailure<T>(code), JobPhase.failed);
  }

  void _finish(JobOutcome<T> outcome, JobPhase phase) {
    if (snapshot.phase.isTerminal) return;
    _publish(phase, phase == JobPhase.succeeded ? 1.0 : snapshot.progress);
    _result.complete(outcome);
    unawaited(_updates.close());
    _onFinish(this);
  }

  void _publish(JobPhase phase, double? progress) {
    snapshot = JobSnapshot._(snapshot.id, phase, progress);
    _updates.add(snapshot);
  }
}
