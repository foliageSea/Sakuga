import '../../core/database/sakuga_database_stub.dart';
import 'download_storage.dart';

DownloadStorage createSqliteDownloadStorage({
  required Future<SakugaDatabase?> Function() databaseProvider,
}) => createDefaultDownloadStorage();
