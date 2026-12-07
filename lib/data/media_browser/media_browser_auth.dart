import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

export 'package:sakuga_media/data/media_browser/media_browser_auth.dart';

Future<String> loadOrCreateDeviceId(
  SharedPreferencesAsync preferences,
  String key,
) async {
  final stored = await preferences.getString(key);
  if (stored != null && stored.isNotEmpty) return stored;
  final random = Random.secure();
  final id = List.generate(
    24,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  await preferences.setString(key, id);
  return id;
}
