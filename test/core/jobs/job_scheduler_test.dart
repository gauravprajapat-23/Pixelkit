import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pixelkit/core/jobs/job_scheduler.dart';

Matcher failedWith(JobFailureCode code) =>
    isA<JobFailure<int>>().having((failure) => failure.code, 'code', code);

Future<void> turn() => Future<void>.delayed(Duration.zero);

void main() {
  test('bounded concurrent FIFO execution never admits overflow', () async {
    final scheduler = JobScheduler(maxConcurrent: 2, maxQueued: 2);
    final gates = List.generate(4, (_) => Completer<void>());
    final started = <int>[];
    final jobs = [
      for (var i = 0; i < 4; i++)
        scheduler.submit<int>((_) async {
          started.add(i);
          await gates[i].future;
          return i;
        }),
    ];
    expect(scheduler.activeCount, 2);
    expect(scheduler.queuedCount, 2);
    expect(jobs[2].snapshot.phase, JobPhase.queued);
    final overflow = scheduler.submit<int>((_) => fail('must not run'));
    expect(await overflow.result, failedWith(JobFailureCode.queueFull));
    expect(started, [0, 1]);
    gates[1].complete();
    expect(await jobs[1].result, isA<JobSuccess<int>>());
    await turn();
    expect(started, [0, 1, 2]);
    expect(scheduler.activeCount, 2);
    gates[2].complete();
    await jobs[2].result;
    await turn();
    expect(started, [0, 1, 2, 3]);
    gates[0].complete();
    gates[3].complete();
    await Future.wait(jobs.map((job) => job.result));
    expect(scheduler.activeCount, 0);
    expect(scheduler.queuedCount, 0);
    await scheduler.close();
  });

  test(
    'queued cancel never invokes the operation and frees capacity',
    () async {
      final scheduler = JobScheduler(maxQueued: 1);
      final unblock = Completer<int>();
      final first = scheduler.submit<int>((_) => unblock.future);
      final queued = scheduler.submit<int>((_) => fail('must not run'));
      final updates = queued.updates.toList();
      expect(queued.cancel(), isTrue);
      expect(queued.cancel(), isFalse);
      expect(await queued.result, isA<JobCancelled<int>>());
      expect((await updates).map((s) => s.phase), [JobPhase.cancelled]);
      expect(scheduler.queuedCount, 0);
      final third = scheduler.submit<int>((_) => 3);
      expect(third.snapshot.phase, JobPhase.queued);
      unblock.complete(1);
      expect(await first.result, isA<JobSuccess<int>>());
      expect(await third.result, isA<JobSuccess<int>>());
      await scheduler.close();
    },
  );

  test('same-turn cancel starts no operation', () async {
    final scheduler = JobScheduler();
    final job = scheduler.submit<int>((_) => fail('must not run'));
    final updates = job.updates.toList();
    expect(job.cancel(), isTrue);
    expect(await job.result, isA<JobCancelled<int>>());
    expect((await updates).map((s) => s.phase), [
      JobPhase.cancelling,
      JobPhase.cancelled,
    ]);
    await scheduler.close();
  });

  test('running cancellation waits for cleanup before reusing slot', () async {
    final scheduler = JobScheduler(maxQueued: 1);
    final started = Completer<void>();
    final cleaning = Completer<void>();
    final cleanup = Completer<void>();
    final job = scheduler.submit<int>((ctx) async {
      started.complete();
      try {
        await ctx.whenCancelled;
        expect(ctx.isCancellationRequested, isTrue);
        ctx.checkpoint();
        fail('checkpoint must stop the operation');
      } finally {
        cleaning.complete();
        await cleanup.future;
      }
    });
    await started.future;
    expect(job.cancel(), isTrue);
    final following = scheduler.submit<int>((_) => 42);
    await cleaning.future;
    expect(job.snapshot.phase, JobPhase.cancelling);
    expect(following.snapshot.phase, JobPhase.queued);
    expect(scheduler.activeCount, 1);
    cleanup.complete();
    expect(await job.result, isA<JobCancelled<int>>());
    expect(await following.result, isA<JobSuccess<int>>());
    await scheduler.close();
  });

  test(
    'late success and progress after accepted cancel are discarded',
    () async {
      final scheduler = JobScheduler();
      final started = Completer<void>();
      final completion = Completer<int>();
      late JobContext context;
      final job = scheduler.submit<int>((ctx) {
        context = ctx;
        ctx.reportProgress(0.2);
        started.complete();
        return completion.future;
      });
      final updates = job.updates.toList();
      await started.future;
      expect(job.cancel(), isTrue);
      context.reportProgress(0.9);
      completion.complete(7);
      expect(await job.result, isA<JobCancelled<int>>());
      context.reportProgress(double.nan);
      final recorded = await updates;
      expect(recorded.map((s) => s.phase), [
        JobPhase.running,
        JobPhase.cancelling,
        JobPhase.cancelled,
      ]);
      expect(recorded.map((s) => s.progress), [0.2, 0.2, 0.2]);
      expect(job.cancel(), isFalse);
      await scheduler.close();
    },
  );

  test(
    'progress is monotonic and success has only one terminal event',
    () async {
      final scheduler = JobScheduler();
      final job = scheduler.submit<int>((ctx) {
        for (final value in <double?>[null, 0, 0.5, 0.25, null, 0.5]) {
          ctx.reportProgress(value);
        }
        return 9;
      });
      final updates = job.updates.toList();
      final result = await job.result;
      expect(result, isA<JobSuccess<int>>().having((r) => r.value, 'value', 9));
      expect(await job.result, same(result));
      final recorded = await updates;
      expect(recorded.map((s) => s.progress), [0, 0.5, 1]);
      expect(recorded.where((s) => s.phase.isTerminal).length, 1);
      expect(job.snapshot.phase, JobPhase.succeeded);
      await scheduler.close();
    },
  );

  test('errors become safe codes and unblock subsequent work', () async {
    final scheduler = JobScheduler();
    final known = scheduler.submit<int>(
      (_) => throw const JobException(JobFailureCode.invalidInput),
    );
    final raw = scheduler.submit<int>(
      (_) async => throw StateError('do not expose local paths'),
    );
    final invalidProgress = scheduler.submit<int>((ctx) {
      ctx.reportProgress(double.infinity);
      return 10;
    });
    final following = scheduler.submit<int>((_) => 1);
    expect(await known.result, failedWith(JobFailureCode.invalidInput));
    for (final job in [raw, invalidProgress]) {
      expect(await job.result, failedWith(JobFailureCode.unexpected));
    }
    expect(await following.result, isA<JobSuccess<int>>());
    await scheduler.close();
  });

  test('cancel cannot obscure failures at irreversible publication', () async {
    final scheduler = JobScheduler();
    final entered = Completer<void>();
    final commit = Completer<int>();
    final job = scheduler.submit<int>((context) {
      context.beginCommit();
      entered.complete();
      return commit.future;
    });
    await entered.future;
    expect(job.cancel(), isFalse);
    expect(job.snapshot.phase, JobPhase.running);
    commit.completeError(const JobException(JobFailureCode.verificationFailed));
    expect(await job.result, failedWith(JobFailureCode.verificationFailed));
    await scheduler.close();
  });

  test(
    'accepted cancel prevents entry into irreversible publication',
    () async {
      final scheduler = JobScheduler();
      final entered = Completer<void>();
      final beforeCommit = Completer<void>();
      final job = scheduler.submit<int>((context) async {
        entered.complete();
        await beforeCommit.future;
        context.beginCommit();
        fail('must not publish');
      });
      await entered.future;
      expect(job.cancel(), isTrue);
      beforeCommit.complete();
      expect(await job.result, isA<JobCancelled<int>>());
      await scheduler.close();
    },
  );

  test('close rejects new work, cancels and awaits active cleanup', () async {
    final scheduler = JobScheduler();
    final entered = Completer<void>();
    final release = Completer<void>();
    final running = scheduler.submit<int>((ctx) async {
      entered.complete();
      await ctx.whenCancelled;
      await release.future;
      throw const JobException(JobFailureCode.io);
    });
    await entered.future;
    final queued = scheduler.submit<int>((_) => fail('must not run'));
    final closing = scheduler.close();
    expect(scheduler.close(), same(closing));
    expect(await queued.result, isA<JobCancelled<int>>());
    expect(running.snapshot.phase, JobPhase.cancelling);
    final afterClose = scheduler.submit<int>((_) => fail('must not run'));
    expect(await afterClose.result, failedWith(JobFailureCode.schedulerClosed));
    release.complete();
    expect(await running.result, isA<JobCancelled<int>>());
    await closing;
    expect(scheduler.activeCount, 0);
    expect(scheduler.queuedCount, 0);
  });

  test(
    'cleanup verification failure stays visible after cancellation',
    () async {
      final scheduler = JobScheduler();
      final entered = Completer<void>();
      final job = scheduler.submit<int>((ctx) async {
        entered.complete();
        await ctx.whenCancelled;
        throw const JobException(JobFailureCode.cleanupFailed);
      });
      await entered.future;
      expect(job.cancel(), isTrue);
      expect(await job.result, failedWith(JobFailureCode.cleanupFailed));
      expect(job.snapshot.phase, JobPhase.failed);
      await scheduler.close();
    },
  );

  test('zero waiting capacity works and invalid bounds fail', () async {
    expect(() => JobScheduler(maxConcurrent: 0), throwsRangeError);
    expect(() => JobScheduler(maxQueued: -1), throwsRangeError);
    final scheduler = JobScheduler(maxQueued: 0);
    final job = scheduler.submit<int>((_) => 1);
    final blocked = scheduler.submit<int>((_) => fail('must not run'));
    expect(await blocked.result, failedWith(JobFailureCode.queueFull));
    expect(await job.result, isA<JobSuccess<int>>());
    await scheduler.close();
  });
}
