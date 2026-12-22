/// Web stub for [SakugaDatabase]. Web clients do not open a local SQLite DB.
class SakugaDatabase {
  const SakugaDatabase._();

  bool get isClosed => true;

  String? readMeta(String key) => null;

  void writeMeta(String key, String value) {}

  void close() {}
}

Future<SakugaDatabase?> openDefaultSakugaDatabase() async => null;
