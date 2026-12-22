import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'sakuga_database_stub.dart'
    if (dart.library.io) 'sakuga_database_io.dart'
    as impl;

export 'sakuga_database_stub.dart'
    if (dart.library.io) 'sakuga_database_io.dart'
    show SakugaDatabase;

/// Lazily opens and manages the local SQLite database on native platforms.
/// Returns `null` on Web (where persistence is owned by the self-hosted gateway).
final sakugaDatabaseProvider = Provider<Future<impl.SakugaDatabase?> Function()>(
  (ref) {
    Future<impl.SakugaDatabase?>? opening;
    impl.SakugaDatabase? opened;

    ref.onDispose(() {
      opened?.close();
      opened = null;
      opening = null;
    });

    return () {
      if (opened != null) return Future.value(opened);
      return opening ??= impl.openDefaultSakugaDatabase().then((db) {
        opened = db;
        return db;
      });
    };
  },
);
