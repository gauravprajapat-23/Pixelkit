import 'package:flutter_test/flutter_test.dart';
import 'package:pixelkit/core/ads/ad_policy.dart';

const ready = AdReadiness(
  foreground: true,
  umpCanRequestAds: true,
  online: true,
  modalFree: true,
  loadedInventory: AdInventory.test,
);

final class _Clock {
  Duration time = Duration.zero;
  Duration now() => time;
  void add(Duration duration) => time += duration;
}

AdDisplayTicket? interstitial(
  AdPolicy policy,
  String job, {
  AdReadiness readiness = ready,
  AdTransition transition = AdTransition.nextToolAfterVerifiedResult,
}) => policy.offerInterstitial(
  transition: transition,
  verifiedJobId: job,
  readiness: readiness,
);

AdDisplayTicket? rewarded(
  AdPolicy policy,
  String gesture, {
  AdReadiness readiness = ready,
  bool disclosed = true,
  bool optional = true,
  AdTransition transition = AdTransition.optionalEnhancementOptIn,
  String benefit = 'approved-enhancement',
}) => policy.offerRewarded(
  transition: transition,
  gestureId: gesture,
  benefitId: benefit,
  offerDisclosed: disclosed,
  optionalBenefitAvailable: optional,
  readiness: readiness,
);

void record(AdPolicy policy, Iterable<int> ids) {
  for (final id in ids) {
    expect(policy.recordVerifiedJob('job$id'), isTrue);
  }
}

void main() {
  test(
    'one interstitial per three distinct verified jobs; no banked backlog',
    () {
      final clock = _Clock();
      final policy = AdPolicy(monotonicNow: clock.now);
      clock.add(AdPolicy.minimumSpacing);
      record(policy, [1, 2]);
      expect(policy.recordVerifiedJob('job2'), isFalse);
      expect(interstitial(policy, 'job2'), isNull);
      expect(interstitial(policy, 'unverified'), isNull);
      record(policy, [3, 4, 5, 6]);
      final ticket = interstitial(policy, 'job6')!;
      expect(ticket.kind, AdKind.interstitial);
      expect(policy.authorizeShow(ticket, ready), isTrue);
      expect(policy.authorizeShow(ticket, ready), isFalse);
      policy.onSdkShown(ticket);
      expect(policy.onSdkRewardEarned(ticket), isNull);
      policy.onSdkDismissed(ticket);
      clock.add(AdPolicy.minimumSpacing);
      expect(interstitial(policy, 'job6'), isNull);
      record(policy, [7, 8]);
      expect(interstitial(policy, 'job8'), isNull);
      record(policy, [9]);
      expect(interstitial(policy, 'job9'), isNotNull);
    },
  );

  test('startup and actual presentation both require the full 120 seconds', () {
    final clock = _Clock();
    final policy = AdPolicy(monotonicNow: clock.now);
    record(policy, [1, 2, 3]);
    clock.add(const Duration(seconds: 119, milliseconds: 999));
    expect(interstitial(policy, 'job3'), isNull);
    clock.add(const Duration(milliseconds: 1));
    record(policy, [4]);
    final ticket = interstitial(policy, 'job4')!;
    expect(policy.authorizeShow(ticket, ready), isTrue);
    clock.add(const Duration(seconds: 4));
    policy.onSdkShown(ticket);
    policy.onSdkDismissed(ticket);
    record(policy, [5, 6, 7]);
    clock.add(const Duration(seconds: 119, milliseconds: 999));
    expect(interstitial(policy, 'job7'), isNull);
    clock.add(const Duration(milliseconds: 1));
    record(policy, [8]);
    expect(interstitial(policy, 'job8'), isNotNull);
  });

  test(
    'launch, prompts, editor, progress, Back and exports cannot request ads',
    () {
      final clock = _Clock();
      final policy = AdPolicy(monotonicNow: clock.now);
      clock.add(AdPolicy.minimumSpacing);
      record(policy, [1, 2, 3]);
      for (final transition in AdTransition.values) {
        if (transition != AdTransition.nextToolAfterVerifiedResult) {
          expect(
            interstitial(policy, 'job3', transition: transition),
            isNull,
            reason: transition.name,
          );
        }
        if (transition != AdTransition.optionalEnhancementOptIn) {
          expect(
            rewarded(policy, 'same', transition: transition),
            isNull,
            reason: transition.name,
          );
        }
      }
      expect(interstitial(policy, 'job3'), isNotNull);
    },
  );

  test('foreground, UMP consent, online, no modal, and loaded test inventory are mandatory', () {
    const blocked = [
      AdReadiness(
        umpCanRequestAds: true,
        online: true,
        modalFree: true,
        loadedInventory: AdInventory.test,
      ),
      AdReadiness(
        foreground: true,
        online: true,
        modalFree: true,
        loadedInventory: AdInventory.test,
      ),
      AdReadiness(
        foreground: true,
        umpCanRequestAds: true,
        modalFree: true,
        loadedInventory: AdInventory.test,
      ),
      AdReadiness(
        foreground: true,
        umpCanRequestAds: true,
        online: true,
        loadedInventory: AdInventory.test,
      ),
      AdReadiness(
        foreground: true,
        umpCanRequestAds: true,
        online: true,
        modalFree: true,
      ),
      AdReadiness(
        foreground: true,
        umpCanRequestAds: true,
        online: true,
        modalFree: true,
        loadedInventory: AdInventory.live,
      ),
    ];
    for (final denied in blocked) {
      final clock = _Clock();
      final policy = AdPolicy(monotonicNow: clock.now);
      clock.add(AdPolicy.minimumSpacing);
      record(policy, [1, 2, 3]);
      expect(interstitial(policy, 'job3', readiness: denied), isNull);
      expect(rewarded(policy, 'tap', readiness: denied), isNull);
      // A late inventory or consent update cannot resurrect the same gesture.
      expect(interstitial(policy, 'job3'), isNull);
      expect(rewarded(policy, 'tap'), isNull);
      record(policy, [4]);
      expect(interstitial(policy, 'job4'), isNotNull);
    }
  });

  test('show rechecks safety and cannot reuse a rejected authorization', () {
    final clock = _Clock();
    final policy = AdPolicy(monotonicNow: clock.now);
    clock.add(AdPolicy.minimumSpacing);
    record(policy, [1, 2, 3]);
    final ticket = interstitial(policy, 'job3')!;
    expect(policy.authorizeShow(ticket, const AdReadiness()), isFalse);
    expect(policy.authorizeShow(ticket, ready), isFalse);
    expect(interstitial(policy, 'job3'), isNull);
    record(policy, [4, 5, 6]);
    final newTicket = interstitial(policy, 'job6')!;
    expect(policy.authorizeShow(newTicket, ready), isTrue);
  });

  test('expired and abandoned tickets cannot auto-present after route/lifecycle changes', () {
    final clock = _Clock();
    final policy = AdPolicy(monotonicNow: clock.now);
    clock.add(AdPolicy.minimumSpacing);
    record(policy, [1, 2, 3]);
    final old = interstitial(policy, 'job3')!;
    clock.add(AdPolicy.maxGestureAge);
    expect(policy.authorizeShow(old, ready), isFalse);
    expect(interstitial(policy, 'job3'), isNull);
    final unused = rewarded(policy, 'opt1')!;
    policy.abandonUnusedOffer();
    expect(policy.authorizeShow(unused, ready), isFalse);
    expect(rewarded(policy, 'opt1'), isNull);
    final fresh = rewarded(policy, 'opt2')!;
    expect(policy.authorizeShow(fresh, ready), isTrue);
  });

  test(
    'only one full-screen attempt is active and a failed SDK does not re-show',
    () {
      final clock = _Clock();
      final policy = AdPolicy(monotonicNow: clock.now);
      clock.add(AdPolicy.minimumSpacing);
      record(policy, [1, 2, 3]);
      final first = interstitial(policy, 'job3')!;
      expect(rewarded(policy, 'blocked-while-reserved'), isNull);
      expect(policy.authorizeShow(first, ready), isTrue);
      clock.add(AdPolicy.minimumSpacing);
      expect(rewarded(policy, 'blocked-while-active'), isNull);
      policy.onSdkFailedToShow(first);
      expect(policy.authorizeShow(first, ready), isFalse);
      expect(rewarded(policy, 'blocked-while-active'), isNull);
      expect(interstitial(policy, 'job3'), isNull);
      expect(rewarded(policy, 'fresh-choice'), isNotNull);
    },
  );

  test('no reward without truthful optional opt-in and current SDK earned callback', () {
    final clock = _Clock();
    final policy = AdPolicy(monotonicNow: clock.now);
    clock.add(AdPolicy.minimumSpacing);
    expect(rewarded(policy, 'hidden', disclosed: false), isNull);
    expect(rewarded(policy, 'hidden'), isNull);
    expect(rewarded(policy, 'required', optional: false), isNull);
    expect(rewarded(policy, 'empty', benefit: ''), isNull);
    final ticket = rewarded(policy, 'accept')!;
    expect(policy.onSdkRewardEarned(ticket), isNull);
    expect(policy.authorizeShow(ticket, ready), isTrue);
    policy.onSdkShown(ticket);
    final grant = policy.onSdkRewardEarned(ticket);
    expect(grant?.benefitId, 'approved-enhancement');
    expect(policy.onSdkRewardEarned(ticket), isNull);
    policy.onSdkDismissed(ticket);
    expect(policy.onSdkRewardEarned(ticket), isNull);
    clock.add(AdPolicy.minimumSpacing);
    expect(rewarded(policy, 'accept'), isNull);
  });

  test(
    'missing reward callback, failed show and stale tickets yield no grant',
    () {
      final clock = _Clock();
      final policy = AdPolicy(monotonicNow: clock.now);
      final anotherPolicy = AdPolicy(monotonicNow: clock.now);
      clock.add(AdPolicy.minimumSpacing);
      final old = rewarded(policy, 'old')!;
      final foreign = rewarded(anotherPolicy, 'foreign')!;
      expect(policy.authorizeShow(foreign, ready), isFalse);
      expect(policy.authorizeShow(old, ready), isTrue);
      policy.onSdkDismissed(old);
      expect(policy.onSdkRewardEarned(old), isNull);
      clock.add(AdPolicy.minimumSpacing);
      final fresh = rewarded(policy, 'fresh')!;
      expect(policy.authorizeShow(fresh, ready), isTrue);
      policy.onSdkFailedToShow(foreign);
      expect(policy.onSdkRewardEarned(old), isNull);
      policy.onSdkFailedToShow(fresh);
      expect(policy.onSdkRewardEarned(fresh), isNull);
    },
  );

  test(
    'clock regression is fail-closed and cannot extend a playing gesture',
    () {
      final clock = _Clock();
      final policy = AdPolicy(monotonicNow: clock.now);
      clock.add(AdPolicy.minimumSpacing);
      final ticket = rewarded(policy, 'tap')!;
      clock.time = const Duration(seconds: 30);
      expect(policy.authorizeShow(ticket, ready), isFalse);
      expect(rewarded(policy, 'while-clock-is-backward'), isNull);
      clock.time = const Duration(seconds: 120);
      expect(rewarded(policy, 'tap'), isNull);
      final resumed = rewarded(policy, 'new-tap')!;
      expect(policy.authorizeShow(resumed, ready), isTrue);
    },
  );

  test(
    'tracker has bounded exact-duplicate memory and fails closed on overflow',
    () {
      final clock = _Clock();
      final policy = AdPolicy(monotonicNow: clock.now);
      clock.add(AdPolicy.minimumSpacing);
      for (var i = 0; i < AdPolicy.maxRememberedEvents; i++) {
        expect(policy.recordVerifiedJob('opaque-id-$i'), isTrue);
      }
      expect(policy.recordVerifiedJob('opaque-id-0'), isFalse);
      expect(policy.recordVerifiedJob('overflow'), isFalse);
      expect(interstitial(policy, 'opaque-id-0'), isNull);
      expect(rewarded(policy, 'opt'), isNull);
    },
  );
}
