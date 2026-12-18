import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/pixelkit_app.dart';
import 'app/preferences.dart';
import 'app/session.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  PreferenceStore store;
  try {
    store = DevicePreferences(
      await SharedPreferences.getInstance().timeout(const Duration(seconds: 1)),
    );
  } catch (_) {
    // Offline tools must remain accessible if device preferences are unavailable.
    store = SessionPreferences();
  }
  runApp(
    ProviderScope(
      overrides: [preferenceStoreProvider.overrideWithValue(store)],
      child: const PixelKitApp(),
    ),
  );
}
