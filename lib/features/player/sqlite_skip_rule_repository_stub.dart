import '../../core/database/sakuga_database.dart';
import 'skip_rule_repository.dart';

SkipRuleRepository? createSqliteSkipRuleRepository(
  Future<SakugaDatabase?> Function() databaseProvider,
) => null;

void disposeSqliteSkipRuleRepository(SkipRuleRepository repo) {}

Stream<String>? localSkipRuleChangesOf(SkipRuleRepository repo) => null;
