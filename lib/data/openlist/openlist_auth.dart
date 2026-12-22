import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/data/openlist/openlist_auth.dart';

export 'package:sakuga_media/data/openlist/openlist_auth.dart';

final openListAuthProvider = Provider<OpenListAuthService>(
  (ref) => OpenListAuthService(),
);
