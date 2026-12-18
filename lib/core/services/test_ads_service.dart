import 'package:flutter/services.dart';

enum TestAdsStatus { unavailable, idle, busy, ready, blocked, adReady }

enum TestAdsOutcome {
  ok,
  blocked,
  unavailable,
  busy,
  failed,
  noFill,
  cancelled,
  offline,
}

enum TestAdsChannelError { unavailable, malformed, failed }

final class TestAdsChannelFailure implements Exception {
  const TestAdsChannelFailure(this.kind);

  final TestAdsChannelError kind;

  @override
  String toString() => 'TestAdsChannelFailure(${kind.name})';
}

/// Current debug diagnostic state, never a production placement permission.
/// `ready` means the native coordinator currently allows a manual demo load.
final class TestAdsSnapshot {
  const TestAdsSnapshot._({
    required this.available,
    required this.status,
    required this.privacyOptionsRequired,
    required this.outcome,
  });

  static const unsupported = TestAdsSnapshot._(
    available: false,
    status: TestAdsStatus.unavailable,
    privacyOptionsRequired: false,
    outcome: TestAdsOutcome.unavailable,
  );

  final bool available;
  final TestAdsStatus status;
  final bool privacyOptionsRequired;
  final TestAdsOutcome outcome;

  bool get canLoadTestAd =>
      available &&
      status == TestAdsStatus.ready &&
      (outcome == TestAdsOutcome.ok ||
          outcome == TestAdsOutcome.noFill ||
          outcome == TestAdsOutcome.failed);

  factory TestAdsSnapshot._decode(Object? value) {
    if (value is! Map<Object?, Object?>) {
      throw const TestAdsChannelFailure(TestAdsChannelError.malformed);
    }
    final available = value['available'];
    final requiresPrivacy = value['privacyOptionsRequired'];
    final rawStatus = value['status'];
    final rawOutcome = value['outcome'];
    final status = rawStatus is String
        ? TestAdsStatus.values.asNameMap()[rawStatus]
        : null;
    final outcome = rawOutcome is String
        ? TestAdsOutcome.values.asNameMap()[rawOutcome]
        : null;
    if (available is! bool ||
        requiresPrivacy is! bool ||
        status == null ||
        outcome == null ||
        (!available &&
            (status != TestAdsStatus.unavailable ||
                requiresPrivacy ||
                outcome != TestAdsOutcome.unavailable)) ||
        (available &&
            (status == TestAdsStatus.unavailable ||
                outcome == TestAdsOutcome.unavailable)) ||
        // adReady is an earlier load receipt, not the result of this call.
        (status == TestAdsStatus.adReady &&
            !const {
              TestAdsOutcome.ok,
              TestAdsOutcome.busy,
              TestAdsOutcome.blocked,
              TestAdsOutcome.failed,
            }.contains(outcome))) {
      throw const TestAdsChannelFailure(TestAdsChannelError.malformed);
    }
    return TestAdsSnapshot._(
      available: available,
      status: status,
      privacyOptionsRequired: requiresPrivacy,
      outcome: outcome,
    );
  }
}

/// Load-only Android debug diagnostics. Neither mounting a screen nor querying
/// capabilities starts an SDK request. There is no ad-display or reward method.
final class TestAdsService {
  const TestAdsService({
    this.channel = const MethodChannel('pixelkit/test_ads'),
  });

  final MethodChannel channel;

  Future<TestAdsSnapshot> capabilities() => _call('capabilities');

  Future<bool> available() async {
    try {
      return (await capabilities()).available;
    } on TestAdsChannelFailure {
      return false;
    }
  }

  /// Explicit user action; may show the applicable UMP message.
  Future<TestAdsSnapshot> requestConsent() => _call('requestConsent');

  /// Explicit user action, only when the current SDK snapshot requires it.
  Future<TestAdsSnapshot> showPrivacyOptions() => _call('showPrivacyOptions');

  /// Load exactly one demo request by user action. Never displays it.
  Future<TestAdsSnapshot> loadTestAd() => _call('loadTestAd');

  /// Invalidate loaded inventory and pending callbacks without new network work.
  Future<TestAdsSnapshot> cancelPending() => _call('cancelPending');

  Future<TestAdsSnapshot> _call(String method) async {
    try {
      final raw = await channel.invokeMethod<Object?>(method);
      return TestAdsSnapshot._decode(raw);
    } on MissingPluginException {
      if (method == 'capabilities') return TestAdsSnapshot.unsupported;
      throw const TestAdsChannelFailure(TestAdsChannelError.unavailable);
    } on PlatformException catch (error) {
      // Failure data is intentionally not surfaced, stored or included in logs.
      throw TestAdsChannelFailure(
        error.code == 'unavailable'
            ? TestAdsChannelError.unavailable
            : TestAdsChannelError.failed,
      );
    }
  }
}
