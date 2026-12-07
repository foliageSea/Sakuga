import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/data/fnmovie/fnmovie_auth.dart';

export 'package:sakuga_media/data/fnmovie/fnmovie_auth.dart';

final fnMovieAuthProvider = Provider<FnMovieAuthService>(
  (ref) => FnMovieAuthService(),
);
