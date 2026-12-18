import 'ad_policy.dart';

/// Host proof only. No current MethodChannel or native SDK implements this
/// synchronous claim contract. In particular, the diagnostic "adReady" state
/// is a discarded load proof and is not usable inventory.
///
/// A future platform adapter must prove a bounded native claim + terminal
/// protocol, fresh consent/foreground checks, expiry, and exactly-once
/// callbacks on real Android before opt-in. A queued platform call, a pending
/// load, or an unverified snapshot is not a presentation claim. If a safe
/// transport cannot be proven, leave the port null and navigate without ads.
enum ReadyInterstitialStart { skipped, accepted }

enum ReadyInterstitialEvent { shown, failedToShow, dismissed }

/// Cache-only state. The adapter must invalidate its opaque generation on any
/// consent, foreground, or SDK inventory ownership change; each loaded ad must
/// also have its own opaque identity. Never put user/job data in either field.
final class CachedInterstitial {
  const CachedInterstitial({
    required this.readiness,
    this.inventory,
    this.generation,
  });

  final AdReadiness readiness;
  final Object? inventory;
  final Object? generation;

  bool get _usable =>
      readiness.canUseTestAd && inventory != null && generation != null;
}

/// Identity-bound to one presentation attempt, not to a photo or route. The
/// adapter must echo the exact request object (or map it to a bounded internal
/// token in a separately validated transport) with every SDK callback.
final class ReadyInterstitialRequest {
  ReadyInterstitialRequest._(this.inventory, this.generation);

  final Object inventory;
  final Object generation;
}

typedef ReadyInterstitialReport = void Function(
  ReadyInterstitialRequest request,
  ReadyInterstitialEvent event,
);

abstract interface class PreloadedInterstitialPort {
  /// A synchronous local cache read; it must not request ads, consent, or I/O.
  CachedInterstitial snapshot();

  /// Atomically and synchronously consume an already-loaded ad for this exact
  /// identity if it remains eligible. Clear the ad from the cache before a
  /// single main-thread SDK show call. Revalidate consent revision, network,
  /// foreground/activity, expiry and process-wide exclusivity at the claim.
  ///
  /// Returning [ReadyInterstitialStart.skipped] or throwing MUST mean no show
  /// was invoked or queued. If it was invoked, report the exact shown (optional)
  /// and dismissed/failed terminal events for that request, including failure
  /// before presentation. The callback can run before this method returns.
  /// Never invoke show later because a consent check/load has since completed.
  ReadyInterstitialStart tryShowReady(
    ReadyInterstitialRequest request,
    ReadyInterstitialReport report,
  );
}

/// A single app-lifetime coordinator and existing [AdPolicy], never per route.
/// No app/router/native integration is enabled by this class. A missing port
/// takes the identical offline navigation path. The weak identity maps retain
/// no paths, URIs, settings, saved-file receipts, or history.
final class PhotoResultPlacementCoordinator {
  PhotoResultPlacementCoordinator({
    required this._policy,
    PreloadedInterstitialPort? validatedPreloadedPort,
  }) : _port = validatedPreloadedPort;

  final AdPolicy _policy;
  final PreloadedInterstitialPort? _port;
  final _results = Expando<_VerifiedResult>();
  final _retired = Expando<bool>();
  int _nextJobId = 0;
  _Presentation? _active;

  static bool _opaque(Object value) =>
      value is! String && value is! num && value is! bool && value is! Record;

  /// Register once from a newly verified result publication only. Use an
  /// app-created identity object, not a stable identifier or a file receipt.
  /// Failure to record (including policy capacity) never gates navigation.
  bool recordVerifiedResult(Object receipt) {
    if (!_opaque(receipt) || _results[receipt] != null) return false;
    final id = 'photo-placement-${++_nextJobId}';
    final recorded = _policy.recordVerifiedJob(id);
    _results[receipt] = _VerifiedResult(recorded ? id : null);
    return recorded;
  }

  /// Invoke only for the explicit result-exit CTA, after any discard decision.
  /// [routeGeneration] is an opaque per-editor-route lifetime object. Check the
  /// exact current result and its top idle route in [isCurrent]. This predicate
  /// tests Flutter ownership, not Android visibility: ordinary focus changes
  /// during a presented ad must not by themselves lose a live local route.
  ///
  /// Returns false for duplicates, invalid identifiers, or stale gestures. A
  /// fresh current gesture always continues synchronously without an accepted
  /// fullscreen presentation. A revoked route is never navigated indirectly.
  bool leaveVerifiedResult({
    required Object receipt,
    required Object routeGeneration,
    required bool Function() isCurrent,
    required void Function() navigate,
  }) {
    if (!_opaque(receipt) || !_opaque(routeGeneration)) return false;
    final continuation = _Continuation(routeGeneration, isCurrent, navigate);
    if (!_current(continuation)) return false;
    final verified = _results[receipt] ??= _VerifiedResult(null);
    if (verified.departed) return false;
    verified.departed = true;

    final port = _port;
    final id = verified.policyId;
    if (port == null || id == null) {
      _continue(continuation);
      return true;
    }
    final first = _active == null ? _snapshot(port) : null;
    final ticket = _policy.offerInterstitial(
      transition: AdTransition.nextToolAfterVerifiedResult,
      verifiedJobId: id,
      readiness: _readiness(first),
    );
    if (ticket == null) {
      _continue(continuation);
      return true;
    }
    final fresh = _current(continuation) ? _snapshot(port) : null;
    if (first == null ||
        fresh == null ||
        !fresh._usable ||
        !identical(first.generation, fresh.generation) ||
        !identical(first.inventory, fresh.inventory) ||
        !_current(continuation)) {
      _policy.abandonUnusedOffer();
      _continue(continuation);
      return true;
    }
    if (!_policy.authorizeShow(ticket, fresh.readiness)) {
      _continue(continuation);
      return true;
    }
    if (!_current(continuation)) {
      _policy.onSdkFailedToShow(ticket);
      return true;
    }

    final request = ReadyInterstitialRequest._(
      fresh.inventory!,
      fresh.generation!,
    );
    final attempt = _Presentation(ticket, request, continuation);
    _active = attempt;
    ReadyInterstitialStart result;
    // A synchronous SDK callback may complete while the port is claiming
    // inventory. Defer each distinct early event (at most three) until we
    // return from the port call, so route callbacks never run in its catch.
    final earlyEvents = <ReadyInterstitialEvent>{};
    var claiming = true;
    try {
      result = port.tryShowReady(request, (eventRequest, event) {
        if (!identical(eventRequest, request)) return;
        if (claiming) {
          earlyEvents.add(event);
        } else {
          _report(attempt, eventRequest, event);
        }
      });
    } on Object {
      // Requires the port's explicit no-invocation-on-error guarantee.
      result = ReadyInterstitialStart.skipped;
    }
    claiming = false;
    for (final event in earlyEvents) {
      _report(attempt, request, event);
    }
    if (result == ReadyInterstitialStart.skipped && !attempt.shown) {
      _report(attempt, request, ReadyInterstitialEvent.failedToShow);
    }
    return true;
  }

  /// Drop local continuation if the exact Flutter route was disposed or
  /// superseded. An accepted presentation still owns its policy slot until its
  /// exact terminal event. A missing event cannot resurrect or redirect a
  /// route, and subsequent local exits remain ad-free.
  void retireRoute(Object routeGeneration) {
    if (!_opaque(routeGeneration)) return;
    _retired[routeGeneration] = true;
    final active = _active;
    if (active != null &&
        identical(active.continuation.routeGeneration, routeGeneration)) {
      active.continuation.drop();
    }
  }

  CachedInterstitial? _snapshot(PreloadedInterstitialPort port) {
    try {
      return port.snapshot();
    } on Object {
      return null;
    }
  }

  AdReadiness _readiness(CachedInterstitial? snapshot) =>
      snapshot != null && snapshot._usable
      ? snapshot.readiness
      : const AdReadiness();

  bool _current(_Continuation c) =>
      _retired[c.routeGeneration] != true && c.isCurrent?.call() == true;

  void _continue(_Continuation continuation) {
    final next = _current(continuation) ? continuation.navigate : null;
    continuation.drop();
    next?.call();
  }

  void _report(
    _Presentation attempt,
    ReadyInterstitialRequest request,
    ReadyInterstitialEvent event,
  ) {
    if (!identical(_active, attempt) || !identical(attempt.request, request)) {
      return;
    }
    switch (event) {
      case ReadyInterstitialEvent.shown:
        if (attempt.shown) return;
        attempt.shown = true;
        _policy.onSdkShown(attempt.ticket);
        return;
      case ReadyInterstitialEvent.failedToShow:
        if (attempt.shown) return;
        _policy.onSdkFailedToShow(attempt.ticket);
      case ReadyInterstitialEvent.dismissed:
        _policy.onSdkDismissed(attempt.ticket);
    }
    _active = null;
    _continue(attempt.continuation);
  }
}

final class _VerifiedResult {
  _VerifiedResult(this.policyId);

  final String? policyId;
  bool departed = false;
}

final class _Continuation {
  _Continuation(this.routeGeneration, this.isCurrent, this.navigate);

  final Object routeGeneration;
  bool Function()? isCurrent;
  void Function()? navigate;

  void drop() {
    isCurrent = null;
    navigate = null;
  }
}

final class _Presentation {
  _Presentation(this.ticket, this.request, this.continuation);

  final AdDisplayTicket ticket;
  final ReadyInterstitialRequest request;
  final _Continuation continuation;
  bool shown = false;
}
