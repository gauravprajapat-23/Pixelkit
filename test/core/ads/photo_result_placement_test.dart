import 'package:flutter_test/flutter_test.dart';
import 'package:pixelkit/core/ads/ad_policy.dart';
import 'package:pixelkit/core/ads/photo_result_placement.dart';

const ready = AdReadiness(
  foreground: true,
  umpCanRequestAds: true,
  online: true,
  modalFree: true,
  loadedInventory: AdInventory.test,
);

class _SdkAttempt {
  _SdkAttempt(this.request, this.report);

  final ReadyInterstitialRequest request;
  final ReadyInterstitialReport report;

  void emit(ReadyInterstitialEvent event, [ReadyInterstitialRequest? other]) =>
      report(other ?? request, event);
}

class _FakePort implements PreloadedInterstitialPort {
  Object inventory = Object();
  Object generation = Object();
  AdReadiness readiness = ready;
  final reads = <int>[];
  final attempts = <_SdkAttempt>[];
  CachedInterstitial Function(int read)? onSnapshot;
  ReadyInterstitialStart Function(_SdkAttempt attempt)? onAttempt;
  bool omitInventory = false;
  bool omitGeneration = false;

  @override
  CachedInterstitial snapshot() {
    final read = reads.length + 1;
    reads.add(read);
    return onSnapshot?.call(read) ??
        CachedInterstitial(
          readiness: readiness,
          inventory: omitInventory ? null : inventory,
          generation: omitGeneration ? null : generation,
        );
  }

  @override
  ReadyInterstitialStart tryShowReady(
    ReadyInterstitialRequest request,
    ReadyInterstitialReport report,
  ) {
    final attempt = _SdkAttempt(request, report);
    attempts.add(attempt);
    return onAttempt?.call(attempt) ?? ReadyInterstitialStart.accepted;
  }
}

class _Clock {
  Duration now = Duration.zero;
  Duration read() => now;
}

class _Route {
  final generation = Object();
  bool current = true;
  int exits = 0;

  bool leave(PhotoResultPlacementCoordinator coordinator, Object receipt) =>
      coordinator.leaveVerifiedResult(
        receipt: receipt,
        routeGeneration: generation,
        isCurrent: () => current,
        navigate: () => exits++,
      );
}

// Looks equal by value; never equal as a receipt identity.
class _EqualReceipt {
  @override
  bool operator ==(Object other) => other is _EqualReceipt;

  @override
  int get hashCode => 0;
}

PhotoResultPlacementCoordinator _coordinator(_Clock clock, [_FakePort? sdk]) =>
    PhotoResultPlacementCoordinator(
      policy: AdPolicy(monotonicNow: clock.read),
      validatedPreloadedPort: sdk,
    );

List<Object> _verified(PhotoResultPlacementCoordinator coordinator, int n) =>
    List<Object>.generate(n, (_) {
      final receipt = Object();
      expect(coordinator.recordVerifiedResult(receipt), isTrue);
      return receipt;
    });

void main() {
  test('the default unbound coordinator always navigates synchronously', () {
    final clock = _Clock();
    final coordinator = _coordinator(clock);
    final receipts = _verified(coordinator, 3);
    clock.now = const Duration(minutes: 2);
    final route = _Route();
    expect(route.leave(coordinator, receipts.last), isTrue);
    expect(route.exits, 1);
    expect(route.leave(coordinator, receipts.last), isFalse);
    expect(route.exits, 1);
  });

  test(
    'an unregistered result can leave but can never acquire late eligibility',
    () {
      final clock = _Clock();
      final sdk = _FakePort();
      final coordinator = _coordinator(clock, sdk);
      _verified(coordinator, 3);
      clock.now = const Duration(minutes: 2);
      final route = _Route();
      final unregistered = Object();
      expect(route.leave(coordinator, unregistered), isTrue);
      expect(route.exits, 1);
      expect(coordinator.recordVerifiedResult(unregistered), isFalse);
      expect(route.leave(coordinator, unregistered), isFalse);
      expect(sdk.reads, isEmpty);
    },
  );

  final blocked = <String, AdReadiness>{
    'offline': const AdReadiness(
      foreground: true,
      umpCanRequestAds: true,
      modalFree: true,
      loadedInventory: AdInventory.test,
    ),
    'no consent': const AdReadiness(
      foreground: true,
      online: true,
      modalFree: true,
      loadedInventory: AdInventory.test,
    ),
    'no fill': const AdReadiness(
      foreground: true,
      umpCanRequestAds: true,
      online: true,
      modalFree: true,
    ),
    'covered by modal': const AdReadiness(
      foreground: true,
      umpCanRequestAds: true,
      online: true,
      loadedInventory: AdInventory.test,
    ),
    'backgrounded': const AdReadiness(
      umpCanRequestAds: true,
      online: true,
      modalFree: true,
      loadedInventory: AdInventory.test,
    ),
    'live inventory': const AdReadiness(
      foreground: true,
      umpCanRequestAds: true,
      online: true,
      modalFree: true,
      loadedInventory: AdInventory.live,
    ),
  };

  for (final item in blocked.entries) {
    test('${item.key} continues without waiting or retrying', () {
      final clock = _Clock();
      final sdk = _FakePort()..readiness = item.value;
      final coordinator = _coordinator(clock, sdk);
      final receipt = _verified(coordinator, 3).last;
      clock.now = const Duration(minutes: 2);
      final route = _Route();
      expect(route.leave(coordinator, receipt), isTrue);
      expect(route.exits, 1);
      expect(sdk.reads, [1]);
      expect(sdk.attempts, isEmpty);
      sdk.readiness = ready;
      expect(route.leave(coordinator, receipt), isFalse);
      expect(sdk.reads, [1]);
      expect(sdk.attempts, isEmpty);
    });
  }

  test(
    'a claimed ready status without an inventory identity cannot present',
    () {
      final clock = _Clock();
      final sdk = _FakePort()..omitInventory = true;
      final coordinator = _coordinator(clock, sdk);
      final receipt = _verified(coordinator, 3).last;
      clock.now = const Duration(minutes: 2);
      final route = _Route();
      expect(route.leave(coordinator, receipt), isTrue);
      expect(route.exits, 1);
      expect(sdk.attempts, isEmpty);
      sdk.omitInventory = false;
      sdk.omitGeneration = true;
      final other = _verified(coordinator, 1).single;
      expect(route.leave(coordinator, other), isTrue);
      expect(route.exits, 2);
      expect(sdk.attempts, isEmpty);
    },
  );

  test('one app policy enforces three unique jobs and startup spacing', () {
    final clock = _Clock();
    final sdk = _FakePort();
    final coordinator = _coordinator(clock, sdk);
    final a = _EqualReceipt();
    final b = _EqualReceipt();
    expect(a, b);
    expect(coordinator.recordVerifiedResult(a), isTrue);
    expect(coordinator.recordVerifiedResult(a), isFalse);
    expect(coordinator.recordVerifiedResult(b), isTrue);
    final route = _Route();
    clock.now = const Duration(seconds: 119);
    expect(route.leave(coordinator, a), isTrue);
    expect(route.exits, 1);
    clock.now = const Duration(seconds: 120);
    expect(route.leave(coordinator, b), isTrue);
    expect(route.exits, 2);
    expect(sdk.attempts, isEmpty);
    final c = _verified(coordinator, 1).single;
    expect(route.leave(coordinator, c), isTrue);
    expect(sdk.attempts, hasLength(1));
    expect(route.exits, 2);
    sdk.attempts.single.emit(ReadyInterstitialEvent.dismissed);
    expect(route.exits, 3);
  });

  for (final changed in ['consent', 'generation', 'inventory']) {
    test(
      'last-moment $changed change drops the offer and leaves immediately',
      () {
        final clock = _Clock();
        final sdk = _FakePort();
        final coordinator = _coordinator(clock, sdk);
        final receipt = _verified(coordinator, 3).last;
        clock.now = const Duration(minutes: 2);
        sdk.onSnapshot = (read) => CachedInterstitial(
          readiness: read == 2 && changed == 'consent'
              ? blocked['no consent']!
              : ready,
          generation: read == 2 && changed == 'generation'
              ? Object()
              : sdk.generation,
          inventory: read == 2 && changed == 'inventory'
              ? Object()
              : sdk.inventory,
        );
        final route = _Route();
        expect(route.leave(coordinator, receipt), isTrue);
        expect(route.exits, 1);
        expect(sdk.reads, [1, 2]);
        expect(sdk.attempts, isEmpty);
      },
    );
  }

  test('stale UI route is inert; route lost during preflight cannot keep a ticket', () {
    final clock = _Clock();
    final sdk = _FakePort();
    final coordinator = _coordinator(clock, sdk);
    final receipt = _verified(coordinator, 3).last;
    clock.now = const Duration(minutes: 2);
    final route = _Route()..current = false;
    expect(route.leave(coordinator, receipt), isFalse);
    expect(sdk.reads, isEmpty);
    route.current = true;
    sdk.onSnapshot = (read) {
      if (read == 2) coordinator.retireRoute(route.generation);
      return CachedInterstitial(
        readiness: ready,
        inventory: sdk.inventory,
        generation: sdk.generation,
      );
    };
    expect(route.leave(coordinator, receipt), isTrue);
    expect(route.exits, 0);
    expect(sdk.attempts, isEmpty);
    expect(route.leave(coordinator, receipt), isFalse);

    // The abandoned ticket cannot block a future validated result indefinitely.
    sdk.onSnapshot = null;
    final next = _verified(coordinator, 3).last;
    final newRoute = _Route();
    expect(newRoute.leave(coordinator, next), isTrue);
    expect(sdk.attempts, hasLength(1));
    sdk.attempts.single.emit(ReadyInterstitialEvent.dismissed);
    expect(newRoute.exits, 1);
  });

  test(
    'accepted show binds exact inventory and callback, with no double exit',
    () {
      final clock = _Clock();
      final sdk = _FakePort();
      final coordinator = _coordinator(clock, sdk);
      final receipt = _verified(coordinator, 3).last;
      clock.now = const Duration(minutes: 2);
      final route = _Route();
      expect(route.leave(coordinator, receipt), isTrue);
      final attempt = sdk.attempts.single;
      expect(attempt.request.inventory, same(sdk.inventory));
      expect(attempt.request.generation, same(sdk.generation));
      expect(attempt.request.inventory, isNot(same(receipt)));
      expect(route.leave(coordinator, receipt), isFalse);
      expect(route.exits, 0);
      attempt.emit(ReadyInterstitialEvent.shown);
      attempt.emit(ReadyInterstitialEvent.shown);
      attempt.emit(
        ReadyInterstitialEvent.failedToShow,
      ); // Inconsistent late event.
      expect(route.exits, 0);
      attempt.emit(ReadyInterstitialEvent.dismissed);
      attempt.emit(ReadyInterstitialEvent.dismissed);
      expect(route.exits, 1);
      expect(sdk.attempts, hasLength(1));
    },
  );

  test(
    'a previous SDK attempt cannot finish, grant, or navigate a new one',
    () {
      final clock = _Clock();
      final sdk = _FakePort();
      final coordinator = _coordinator(clock, sdk);
      clock.now = const Duration(minutes: 2);
      final first = _Route();
      first.leave(coordinator, _verified(coordinator, 3).last);
      final stale = sdk.attempts.single;
      stale.emit(ReadyInterstitialEvent.dismissed);
      expect(first.exits, 1);
      clock.now += const Duration(seconds: 120);
      sdk.inventory = Object();
      final second = _Route();
      second.leave(coordinator, _verified(coordinator, 3).last);
      final active = sdk.attempts.last;
      expect(active, isNot(same(stale)));
      stale.emit(ReadyInterstitialEvent.shown);
      stale.emit(ReadyInterstitialEvent.dismissed);
      active.emit(ReadyInterstitialEvent.dismissed, stale.request);
      expect(second.exits, 0);
      active.emit(ReadyInterstitialEvent.failedToShow);
      expect(second.exits, 1);
    },
  );

  test(
    'an accepted attempt blocks only other ads, not other local departures',
    () {
      final clock = _Clock();
      final sdk = _FakePort();
      final coordinator = _coordinator(clock, sdk);
      clock.now = const Duration(minutes: 2);
      final first = _Route();
      first.leave(coordinator, _verified(coordinator, 3).last);
      final active = sdk.attempts.single;
      coordinator.retireRoute(first.generation);
      final second = _Route();
      second.leave(coordinator, _verified(coordinator, 3).last);
      expect(sdk.attempts, hasLength(1));
      expect(second.exits, 1);
      active.emit(ReadyInterstitialEvent.shown);
      active.emit(ReadyInterstitialEvent.dismissed);
      expect(first.exits, 0);
    },
  );

  test('synchronous failure/dismissal callback cannot cause a second exit', () {
    for (final event in [
      ReadyInterstitialEvent.failedToShow,
      ReadyInterstitialEvent.dismissed,
    ]) {
      final clock = _Clock();
      final sdk = _FakePort()
        ..onAttempt = (attempt) {
          attempt.emit(event);
          attempt.emit(event);
          return ReadyInterstitialStart.accepted;
        };
      final coordinator = _coordinator(clock, sdk);
      clock.now = const Duration(minutes: 2);
      final route = _Route();
      route.leave(coordinator, _verified(coordinator, 3).last);
      expect(route.exits, 1);
      expect(sdk.attempts, hasLength(1));
    }
  });

  test('adapter snapshots and start failures continue synchronously', () {
    for (final error in ['snapshot', 'skip', 'throw']) {
      final clock = _Clock();
      final sdk = _FakePort();
      if (error == 'snapshot') {
        sdk.onSnapshot = (_) => throw StateError('synthetic unavailable');
      } else if (error == 'skip') {
        sdk.onAttempt = (_) => ReadyInterstitialStart.skipped;
      } else {
        sdk.onAttempt = (_) => throw StateError('synthetic pre-claim failure');
      }
      final coordinator = _coordinator(clock, sdk);
      clock.now = const Duration(minutes: 2);
      final route = _Route();
      final receipt = _verified(coordinator, 3).last;
      expect(route.leave(coordinator, receipt), isTrue);
      expect(route.exits, 1);
      if (sdk.attempts.isNotEmpty) {
        sdk.attempts.single.emit(ReadyInterstitialEvent.dismissed);
      }
      expect(route.exits, 1);
    }
  });

  test('confirmed SDK shown time restarts global spacing across routes', () {
    final clock = _Clock();
    final sdk = _FakePort();
    final coordinator = _coordinator(clock, sdk);
    clock.now = const Duration(seconds: 120);
    final first = _Route();
    first.leave(coordinator, _verified(coordinator, 3).last);
    final playing = sdk.attempts.single;
    clock.now = const Duration(seconds: 130);
    playing.emit(ReadyInterstitialEvent.shown);
    playing.emit(ReadyInterstitialEvent.dismissed);
    sdk.inventory = Object();
    final next = _Route();
    final receipts = _verified(coordinator, 3);
    clock.now = const Duration(seconds: 249);
    expect(next.leave(coordinator, receipts.first), isTrue);
    expect(next.exits, 1);
    expect(sdk.attempts, hasLength(1));
    clock.now = const Duration(seconds: 250);
    expect(next.leave(coordinator, receipts.last), isTrue);
    expect(next.exits, 1);
    expect(sdk.attempts, hasLength(2));
    sdk.attempts.last.emit(ReadyInterstitialEvent.dismissed);
    expect(next.exits, 2);
  });

  test(
    'policy capacity exhaustion can never gate verified local navigation',
    () {
      final clock = _Clock();
      final sdk = _FakePort();
      final coordinator = _coordinator(clock, sdk);
      _verified(coordinator, AdPolicy.maxRememberedEvents);
      final receipt = Object();
      expect(coordinator.recordVerifiedResult(receipt), isFalse);
      clock.now = const Duration(minutes: 2);
      final route = _Route();
      expect(route.leave(coordinator, receipt), isTrue);
      expect(route.exits, 1);
      expect(route.leave(coordinator, receipt), isFalse);
      expect(sdk.reads, isEmpty);
      expect(sdk.attempts, isEmpty);
    },
  );

  test('re-entrance during the cache read cannot repeat the same CTA', () {
    final clock = _Clock();
    final sdk = _FakePort();
    final coordinator = _coordinator(clock, sdk);
    clock.now = const Duration(minutes: 2);
    final route = _Route();
    final receipt = _verified(coordinator, 3).last;
    sdk.onSnapshot = (_) {
      expect(route.leave(coordinator, receipt), isFalse);
      return CachedInterstitial(
        readiness: ready,
        inventory: sdk.inventory,
        generation: sdk.generation,
      );
    };
    route.leave(coordinator, receipt);
    expect(sdk.attempts, hasLength(1));
    sdk.attempts.single.emit(ReadyInterstitialEvent.dismissed);
    expect(route.exits, 1);
  });
}
