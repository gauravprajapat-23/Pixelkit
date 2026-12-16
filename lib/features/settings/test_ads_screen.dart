import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/services/test_ads_service.dart';

enum _Action { probe, consent, privacy, load }

/// A manual, load-only diagnostic in builds whose native capability is enabled.
/// Do not route it in production or expose any full-screen presentation here.
class TestAdsScreen extends StatefulWidget {
  const TestAdsScreen({super.key, this.service = const TestAdsService()});

  final TestAdsService service;

  @override
  State<TestAdsScreen> createState() => _TestAdsScreenState();
}

class _TestAdsScreenState extends State<TestAdsScreen>
    with WidgetsBindingObserver {
  TestAdsSnapshot? _snapshot;
  _Action? _pending;
  String? _problem;
  int _generation = 0;
  bool _foreground = false;
  bool _suspended = false;
  Future<void>? _cancelBarrier;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    final lifecycle = binding.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _suspended =
        lifecycle != null &&
        lifecycle != AppLifecycleState.resumed &&
        lifecycle != AppLifecycleState.inactive;
    binding.addObserver(this);
    binding.addPostFrameCallback((_) {
      if (mounted && _foreground && _generation == 0) {
        unawaited(_use(_Action.probe));
      }
    });
  }

  @override
  void didUpdateWidget(covariant TestAdsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.service, widget.service)) return;
    _invalidate(oldWidget.service);
    if (_foreground) unawaited(_use(_Action.probe));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    if (state == AppLifecycleState.resumed) {
      final needsProbe = _suspended || _snapshot == null;
      setState(() {
        _foreground = true;
        _suspended = false;
      });
      if (needsProbe) unawaited(_use(_Action.probe));
      return;
    }
    if (state == AppLifecycleState.inactive) {
      // Losing input focus is not necessarily backgrounding (e.g. a UMP form).
      // Disable new actions without cancelling an otherwise active form.
      if (_foreground) setState(() => _foreground = false);
      return;
    }
    if (!_suspended) {
      setState(() {
        _foreground = false;
        _suspended = true;
        _invalidate(widget.service);
      });
    }
  }

  static Future<void> _cancel(TestAdsService service) async {
    try {
      await service.cancelPending();
    } on TestAdsChannelFailure {
      // Native lifecycle invalidation is the fallback; no status is restored.
    }
  }

  void _invalidate(TestAdsService service) {
    _generation++;
    _snapshot = null;
    _pending = null;
    _problem = null;
    _cancelBarrier = _cancel(service);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _generation++;
    unawaited(_cancel(widget.service));
    super.dispose();
  }

  bool _allowed(_Action action) {
    if (!_foreground || _pending != null) return false;
    final snapshot = _snapshot;
    return switch (action) {
      _Action.probe => true,
      _Action.consent =>
        snapshot?.available == true && snapshot!.status != TestAdsStatus.busy,
      _Action.privacy =>
        snapshot?.available == true &&
            snapshot!.privacyOptionsRequired &&
            snapshot.status != TestAdsStatus.busy,
      _Action.load => snapshot?.canLoadTestAd == true,
    };
  }

  Future<void> _use(_Action action) async {
    if (!_allowed(action) || ModalRoute.isCurrentOf(context) == false) return;
    final generation = ++_generation;
    final service = widget.service;
    setState(() {
      _pending = action;
      _problem = null;
    });
    try {
      await _cancelBarrier;
      if (!mounted || generation != _generation) return;
      if (!_foreground || ModalRoute.isCurrentOf(context) == false) return;
      final received = await switch (action) {
        _Action.probe => service.capabilities(),
        _Action.consent => service.requestConsent(),
        _Action.privacy => service.showPrivacyOptions(),
        _Action.load => service.loadTestAd(),
      };
      if (!mounted || generation != _generation) return;
      if (ModalRoute.isCurrentOf(context) == false) {
        setState(() => _invalidate(service));
        return;
      }
      setState(() => _snapshot = received);
    } on TestAdsChannelFailure catch (failure) {
      if (!mounted || generation != _generation) return;
      setState(() {
        // A failed or malformed reply cannot leave a button enabled from an
        // older consent/load snapshot. A passive check can recover the UI.
        _snapshot = null;
        _problem = switch (failure.kind) {
          TestAdsChannelError.unavailable =>
            'Test ads are unavailable in this build.',
          TestAdsChannelError.malformed =>
            'Could not confirm the test ads status.',
          TestAdsChannelError.failed =>
            'The test ads check did not finish. Try again.',
        };
      });
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _pending = null);
      }
    }
  }

  static String _statusText(TestAdsSnapshot? state) {
    if (state == null) return 'Test ads status not checked.';
    if (!state.available) return 'Test ads are unavailable in this build.';
    return switch (state.status) {
      TestAdsStatus.unavailable => 'Test ads are unavailable in this build.',
      TestAdsStatus.idle => 'Check ad consent before loading a sample.',
      TestAdsStatus.busy => 'A test ads check is already in progress.',
      TestAdsStatus.ready => 'Consent status allows a test ad request.',
      TestAdsStatus.blocked => 'A test ad request is not permitted right now.',
      TestAdsStatus.adReady => 'Test ad loaded (not shown)',
    };
  }

  static String? _outcomeText(
    TestAdsSnapshot? state,
  ) => switch (state?.outcome) {
    null || TestAdsOutcome.ok || TestAdsOutcome.unavailable => null,
    TestAdsOutcome.blocked => 'Check consent again before loading a sample.',
    TestAdsOutcome.busy => 'Wait for the current check, then retry.',
    TestAdsOutcome.failed => 'The diagnostic did not finish. You can retry.',
    TestAdsOutcome.noFill => 'No sample ad was available. Try again later.',
    TestAdsOutcome.cancelled => 'The diagnostic was cancelled.',
    TestAdsOutcome.offline => 'You’re offline. Your file tools still work.',
  };

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    final pending = _pending;
    final outcome = _outcomeText(snapshot);
    final activeRoute = ModalRoute.isCurrentOf(context) != false;
    bool can(_Action action) =>
        activeRoute && _allowed(action) && pending == null;

    return Scaffold(
      appBar: AppBar(title: const Text('Test ads')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text(
              'Developer diagnostic',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            const Text(
              'Checks Google ad consent and optionally loads one sample ad. '
              'Sample ads are not displayed here and don’t earn revenue. '
              'This does not affect any file tool.',
            ),
            const SizedBox(height: 16),
            if (pending != null) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(switch (pending) {
                  _Action.probe => 'Checking availability…',
                  _Action.consent => 'Checking ad consent…',
                  _Action.privacy => 'Opening privacy choices…',
                  _Action.load => 'Loading sample ad…',
                }),
              ),
            ],
            if (pending == null && _problem == null)
              Semantics(liveRegion: true, child: Text(_statusText(snapshot))),
            if (_problem case final message?)
              Semantics(liveRegion: true, child: Text(message)),
            if (pending == null && outcome != null)
              Semantics(liveRegion: true, child: Text(outcome)),
            const SizedBox(height: 16),
            if (pending == null &&
                (snapshot == null || snapshot.status == TestAdsStatus.busy))
              OutlinedButton(
                onPressed: can(_Action.probe)
                    ? () => _use(_Action.probe)
                    : null,
                child: const Text('Check availability'),
              ),
            if (snapshot?.available == true) ...[
              OutlinedButton.icon(
                onPressed: can(_Action.consent)
                    ? () => _use(_Action.consent)
                    : null,
                icon: const Icon(Icons.privacy_tip_outlined),
                label: const Text('Check ad consent'),
              ),
              if (snapshot!.privacyOptionsRequired)
                OutlinedButton(
                  onPressed: can(_Action.privacy)
                      ? () => _use(_Action.privacy)
                      : null,
                  child: const Text('Privacy choices'),
                ),
              FilledButton(
                onPressed: can(_Action.load) ? () => _use(_Action.load) : null,
                child: const Text('Load sample ad'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
