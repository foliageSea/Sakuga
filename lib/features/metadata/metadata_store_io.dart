import 'package:sakuga_media/data/metadata/metadata_store.dart';
import 'package:sakuga_media/data/metadata/sqlite_metadata_store.dart';

import '../../core/database/sakuga_database_io.dart';

MetadataStore? createSqliteMetadataStore(SakugaDatabase? database) {
  if (database == null || database.isClosed) return null;
  return SqliteMetadataStore(database.raw);
}
