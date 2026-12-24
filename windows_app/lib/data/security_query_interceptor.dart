import 'package:drift/drift.dart';
import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';

/// 每条SQL包括事务/批量操作都校验当前会话，旧连接不能绕过锁定和到期。
class SecurityQueryInterceptor extends QueryInterceptor {
  SecurityQueryInterceptor(this.session) : generation = session.generation;
  final VaultSession session;
  final int generation;
  bool _opened = false;

  void _checkGeneration() {
    if (generation != session.generation) throw StateError('旧会话连接已失效');
  }

  void _check() {
    _checkGeneration();
    if (!session.isUnlocked) throw StateError('资料已锁定');
  }

  @override
  Future<bool> ensureOpen(
      QueryExecutor executor, QueryExecutorUser user) async {
    // Drift calls ensureOpen before each statement. An already open executor
    // does no SQL here: the actual statement/commit still checks authorization.
    _checkGeneration();
    if (!_opened) {
      if (!session.isUnlocked) throw StateError('资料已锁定');
      session.requireUnlocked();
    }
    final opened = await executor.ensureOpen(user);
    _opened = opened;
    return opened;
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
      QueryExecutor executor, String statement, List<Object?> args) {
    _check();
    return executor.runSelect(statement, args);
  }

  @override
  Future<int> runInsert(
      QueryExecutor executor, String statement, List<Object?> args) {
    _check();
    return executor.runInsert(statement, args);
  }

  @override
  Future<int> runUpdate(
      QueryExecutor executor, String statement, List<Object?> args) {
    _check();
    return executor.runUpdate(statement, args);
  }

  @override
  Future<int> runDelete(
      QueryExecutor executor, String statement, List<Object?> args) {
    _check();
    return executor.runDelete(statement, args);
  }

  @override
  Future<void> runCustom(
      QueryExecutor executor, String statement, List<Object?> args) {
    _check();
    return executor.runCustom(statement, args);
  }

  @override
  Future<void> runBatched(
      QueryExecutor executor, BatchedStatements statements) {
    _check();
    return executor.runBatched(statements);
  }

  @override
  TransactionExecutor beginTransaction(QueryExecutor parent) {
    _check();
    return parent.beginTransaction();
  }

  @override
  QueryExecutor beginExclusive(QueryExecutor parent) {
    _check();
    return parent.beginExclusive();
  }

  @override
  Future<void> commitTransaction(TransactionExecutor inner) {
    _check();
    return inner.send();
  }
}
