import 'package:shared_preferences/shared_preferences.dart';

import '../../core/database/sakuga_database_stub.dart';
import 'playback_progress_repository.dart';

PlaybackProgressRepository createNativePlaybackProgressRepository({
  required Future<SakugaDatabase?> Function() databaseProvider,
  required SharedPreferencesAsync legacyPreferences,
}) => PreferencesPlaybackProgressRepository(legacyPreferences);

Stream<String>? localProgressChangesOf(PlaybackProgressRepository repo) => null;
