import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'preferences.dart';

final preferenceStoreProvider = Provider<PreferenceStore>(
  (ref) => SessionPreferences(),
);

final appSessionProvider = NotifierProvider<AppSessionController, AppSession>(
  AppSessionController.new,
);

class AppSession {
  const AppSession({
    required this.introComplete,
    required this.appearance,
    required this.persistent,
  });

  final bool introComplete;
  final ThemeMode appearance;
  final bool persistent;

  AppSession copyWith({
    bool? introComplete,
    ThemeMode? appearance,
    bool? persistent,
  }) => AppSession(
    introComplete: introComplete ?? this.introComplete,
    appearance: appearance ?? this.appearance,
    persistent: persistent ?? this.persistent,
  );
}

class AppSessionController extends Notifier<AppSession> {
  Future<void> _writes = Future<void>.value();

  @override
  AppSession build() {
    final store = ref.watch(preferenceStoreProvider);
    return AppSession(
      introComplete: store.introComplete,
      appearance: store.appearance,
      persistent: store is DevicePreferences,
    );
  }

  void _enqueue(Future<void> Function(PreferenceStore) change) {
    final store = ref.read(preferenceStoreProvider);
    _writes = _writes.then((_) async {
      try {
        await change(store);
      } catch (_) {
        if (ref.mounted) state = state.copyWith(persistent: false);
      }
    });
  }

  void completeIntro() {
    if (state.introComplete) return;
    state = state.copyWith(introComplete: true);
    _enqueue((store) => store.setIntroComplete());
  }

  void setAppearance(ThemeMode value) {
    if (state.appearance == value) return;
    state = state.copyWith(appearance: value);
    _enqueue((store) => store.setAppearance(value));
  }
}
