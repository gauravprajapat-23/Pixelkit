import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract interface class PreferenceStore {
  bool get introComplete;
  ThemeMode get appearance;
  Future<void> setIntroComplete();
  Future<void> setAppearance(ThemeMode value);
}

class SessionPreferences implements PreferenceStore {
  @override
  bool introComplete = false;
  @override
  ThemeMode appearance = ThemeMode.system;

  @override
  Future<void> setIntroComplete() async {
    introComplete = true;
  }

  @override
  Future<void> setAppearance(ThemeMode value) async {
    appearance = value;
  }
}

class DevicePreferences implements PreferenceStore {
  DevicePreferences(this._preferences);
  final SharedPreferences _preferences;
  static const _introKey = 'onboarding.complete.v1';
  static const _appearanceKey = 'appearance.theme.v1';

  @override
  bool get introComplete {
    final value = _preferences.get(_introKey);
    return value is bool && value;
  }

  @override
  ThemeMode get appearance => switch (_preferences.get(_appearanceKey)) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };

  @override
  Future<void> setIntroComplete() async {
    if (!await _preferences.setBool(_introKey, true)) {
      throw StateError('Onboarding preference was not saved');
    }
  }

  @override
  Future<void> setAppearance(ThemeMode value) async {
    if (!await _preferences.setString(_appearanceKey, value.name)) {
      throw StateError('Appearance preference was not saved');
    }
  }
}
