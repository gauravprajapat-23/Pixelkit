/// Pure, app-scoped policy. This does not load ads, request consent, register
/// UI, start a timer, or publish anything. Keep one instance across editor
/// routes. Release inventory is deliberately rejected here.
///
/// Android adapter contract:
/// 1. Record only newly verified jobs with an opaque, app-generated ID. Never
///    use a filename or replay historical jobs at startup.
/// 2. Offer only from a direct UI gesture, using freshly read consent and
///    already-loaded inventory. Never wait for a background load to show.
/// 3. Authorize immediately before invoking the SDK's one show call. App
///    backgrounding, route loss, another sheet, or consent changes revoke any
///    unused authorization using [AdPolicy.abandonUnusedOffer].
/// 4. Forward callbacks bound to the exact ticket. Release a loaded SDK ad
///    on dismissal or failure; do not show it again. The app always continues
///    its local route and export flows, regardless of the ad outcome.
///
/// Integration reference:
/// https://developers.google.com/admob/android/interstitial
/// https://developers.google.com/admob/android/rewarded
/// https://developers.google.com/admob/android/privacy
/// https://developers.google.com/admob/android/test-ads
/// https://support.google.com/admob/answer/7313578
library;

enum AdTransition {
  launch,
  onboarding,
  permissionPrompt,
  editing,
  processing,
  resultOpened,
  back,
  save,
  share,
  export,
  resume,
  nextToolAfterVerifiedResult,
  optionalEnhancementOptIn,
}

enum AdKind { interstitial, rewarded }

enum AdInventory { none, test, live }

/// Current facts, not permissions cached at app launch. [umpCanRequestAds]
/// must reflect the current UMP state; don't infer it from a local preference.
final class AdReadiness {
  const AdReadiness({
    this.foreground = false,
    this.umpCanRequestAds = false,
    this.online = false,
    this.modalFree = false,
    this.loadedInventory = AdInventory.none,
  });

  final bool foreground, umpCanRequestAds, online, modalFree;
  final AdInventory loadedInventory;

  bool get canUseTestAd =>
      foreground &&
      umpCanRequestAds &&
      online &&
      modalFree &&
      loadedInventory == AdInventory.test;
}

/// Identity-bound permission to attempt one SDK call during one UI gesture.
/// Only [AdPolicy] can create a ticket; possessing a ticket alone is not a
/// reward or permission to continue any core flow.
final class AdDisplayTicket {
  const AdDisplayTicket._(this.kind, this._issuedAt, [this._benefitId]);

  final AdKind kind;
  final Duration _issuedAt;
  final String? _benefitId;
}

final class AdRewardGrant {
  const AdRewardGrant._(this.benefitId);

  /// Configured by the app's approved optional capability, never the SDK's
  /// arbitrary reward text or an amount supplied by the user.
  final String benefitId;
}

final class _Offer {
  _Offer(this.ticket);
  final AdDisplayTicket ticket;
  bool invoked = false;
  bool shown = false;
  bool rewarded = false;
}

final class AdPolicy {
  AdPolicy({Duration Function()? monotonicNow})
    : _clock = monotonicNow ?? _stopwatchClock() {
    _lastObserved = _clock();
    // An app can restart while the previous session was displaying an ad.
    // Waiting from startup is conservative and avoids a hidden re-show loop
    // without relying on mutable wall-clock time or a persistent user ID.
    _cooldownUntil = _lastObserved + minimumSpacing;
  }

  static const verifiedJobsPerInterstitial = 3;
  static const minimumSpacing = Duration(seconds: 120);
  static const maxGestureAge = Duration(seconds: 1);
  static const maxRememberedEvents = 4096;
  static final _opaque = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

  final Duration Function() _clock;
  final _verified = <String, bool>{};
  final _usedRewardGestures = <String>{};
  late Duration _lastObserved;
  late Duration _cooldownUntil;
  int _verifiedCredit = 0;
  bool _capacityReached = false;
  _Offer? _offer;

  static Duration Function() _stopwatchClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  Duration? _now() {
    final now = _clock();
    if (now < _lastObserved) return null;
    _lastObserved = now;
    return now;
  }

  /// Returns false for repeated, malformed or overflow IDs. Memory is bounded
  /// for the lifetime of the app session. If the cap is exceeded, fail closed
  /// instead of evicting old IDs and allowing them to count twice.
  bool recordVerifiedJob(String jobId) {
    if (_capacityReached ||
        !_opaque.hasMatch(jobId) ||
        _verified.containsKey(jobId)) {
      return false;
    }
    if (_verified.length >= maxRememberedEvents) {
      _capacityReached = true;
      abandonUnusedOffer();
      return false;
    }
    _verified[jobId] = false;
    if (_verifiedCredit < verifiedJobsPerInterstitial) _verifiedCredit++;
    return true;
  }

  AdDisplayTicket? offerInterstitial({
    required AdTransition transition,
    required String verifiedJobId,
    required AdReadiness readiness,
  }) {
    if (transition != AdTransition.nextToolAfterVerifiedResult ||
        _capacityReached ||
        _verified[verifiedJobId] != false) {
      return null;
    }
    // A natural result-leaving gesture is consumed even when consent or an
    // ad is unavailable. Changes after this gesture must not resurrect it.
    _verified[verifiedJobId] = true;
    final now = _availableTime(readiness);
    if (now == null || _verifiedCredit < verifiedJobsPerInterstitial) {
      return null;
    }
    // Do not bank a backlog. Showing/failing/skipping this attempt requires
    // three new unique verified jobs before another interstitial can be offered.
    _verifiedCredit = 0;
    final ticket = AdDisplayTicket._(AdKind.interstitial, now);
    _offer = _Offer(ticket);
    return ticket;
  }

  /// The user must have just accepted a clearly disclosed, currently active,
  /// non-essential enhancement. [gestureId] is app-created once per tap, not
  /// once per SDK callback. The caller must provide a normal no-ad alternative.
  AdDisplayTicket? offerRewarded({
    required AdTransition transition,
    required String gestureId,
    required String benefitId,
    required bool offerDisclosed,
    required bool optionalBenefitAvailable,
    required AdReadiness readiness,
  }) {
    if (transition != AdTransition.optionalEnhancementOptIn ||
        _capacityReached ||
        !_opaque.hasMatch(gestureId) ||
        _usedRewardGestures.contains(gestureId)) {
      return null;
    }
    if (_usedRewardGestures.length >= maxRememberedEvents) {
      _capacityReached = true;
      abandonUnusedOffer();
      return null;
    }
    _usedRewardGestures.add(gestureId);
    if (!offerDisclosed ||
        !optionalBenefitAvailable ||
        !_opaque.hasMatch(benefitId)) {
      return null;
    }
    final now = _availableTime(readiness);
    if (now == null) return null;
    final ticket = AdDisplayTicket._(AdKind.rewarded, now, benefitId);
    _offer = _Offer(ticket);
    return ticket;
  }

  Duration? _availableTime(AdReadiness readiness) {
    if (_capacityReached || !readiness.canUseTestAd) return null;
    final now = _now();
    if (now == null) return null;
    final active = _offer;
    if (active != null &&
        !active.invoked &&
        now - active.ticket._issuedAt >= maxGestureAge) {
      _offer = null;
    }
    if (_offer != null || now < _cooldownUntil) return null;
    return now;
  }

  /// Call with fresh context immediately before the SDK show call, not from a
  /// later load callback. No retry is permitted for the same ticket.
  bool authorizeShow(AdDisplayTicket ticket, AdReadiness readiness) {
    final active = _offer;
    if (active == null || !identical(active.ticket, ticket) || active.invoked) {
      return false;
    }
    final now = _now();
    if (now == null ||
        _capacityReached ||
        !readiness.canUseTestAd ||
        now - ticket._issuedAt >= maxGestureAge ||
        now < _cooldownUntil) {
      _offer = null;
      return false;
    }
    active.invoked = true;
    // Conservative even if the SDK later fails. A delivered shown callback
    // restarts the full interval from the presentation, not the earlier call.
    _cooldownUntil = now + minimumSpacing;
    return true;
  }

  /// Drop a ticket before SDK invocation when the route/consent/lifecycle no
  /// longer matches. The consumed UI event is not restored.
  void abandonUnusedOffer() {
    if (_offer case final offer? when !offer.invoked) _offer = null;
  }

  _Offer? _invoked(AdDisplayTicket ticket) {
    final offer = _offer;
    return offer != null && offer.invoked && identical(offer.ticket, ticket)
        ? offer
        : null;
  }

  /// The SDK presentation callback, not a load callback.
  void onSdkShown(AdDisplayTicket ticket) {
    final offer = _invoked(ticket);
    if (offer == null || offer.shown) return;
    offer.shown = true;
    final now = _now() ?? _lastObserved;
    _cooldownUntil = now + minimumSpacing;
  }

  /// Only call this from the current SDK's OnUserEarnedRewardListener. No
  /// grant can come from return-to-app, a timeout, load, impression or
  /// dismissal. Direct Google rewarded ads deliver this before dismissal;
  /// unreviewed mediation or late callbacks after closure are not supported.
  AdRewardGrant? onSdkRewardEarned(AdDisplayTicket ticket) {
    final offer = _invoked(ticket);
    if (offer == null || ticket.kind != AdKind.rewarded || offer.rewarded) {
      return null;
    }
    offer.rewarded = true;
    return AdRewardGrant._(ticket._benefitId!);
  }

  void onSdkFailedToShow(AdDisplayTicket ticket) {
    final offer = _invoked(ticket);
    if (offer == null || offer.shown) return;
    _offer = null;
  }

  void onSdkDismissed(AdDisplayTicket ticket) {
    final offer = _invoked(ticket);
    if (offer == null) return;
    if (!offer.shown) {
      // The shown callback can be missing. Dismissal is conservative evidence
      // that a full-screen surface may have opened after the show call.
      _cooldownUntil = (_now() ?? _lastObserved) + minimumSpacing;
    }
    _offer = null;
  }
}
