import 'package:drift/drift.dart';

import '../../logger/app_logger.dart';
import '../app_database.dart';

part 'global_agent_dao.drift.dart';

final _log = AppLogger.forModule('DB');

@DriftAccessor(tables: [Agents])
class GlobalAgentDao extends DatabaseAccessor<AppDatabase>
    with _$GlobalAgentDaoMixin {
  GlobalAgentDao(super.db);

  Future<GlobalAgent?> getBySlug(String slug) async {
    final rows =
        await (select(agents)..where(
              (table) =>
                  table.slug.equals(slug) &
                  table.deletedAt.equals(notDeletedSentinel),
            ))
            .get();
    return rows.isEmpty ? null : rows.first;
  }

  Future<List<GlobalAgent>> getAll() async {
    final rows =
        await (select(agents)
              ..where((table) => table.deletedAt.equals(notDeletedSentinel))
              ..orderBy([
                (table) => OrderingTerm(
                  expression: table.sortOrder,
                  mode: OrderingMode.asc,
                ),
              ]))
            .get();
    return rows;
  }

  Stream<List<GlobalAgent>> watchAll() {
    return (select(agents)
          ..where((table) => table.deletedAt.equals(notDeletedSentinel))
          ..orderBy([
            (table) => OrderingTerm(
              expression: table.sortOrder,
              mode: OrderingMode.asc,
            ),
          ]))
        .watch();
  }

  Future<List<GlobalAgent>> getByScope(String scope, {String? novelId}) async {
    final rows =
        await (select(agents)
              ..where((table) {
                final scopeFilter = table.scope.equals(scope);
                if (novelId != null) {
                  return scopeFilter & table.novelId.equals(novelId);
                }
                return scopeFilter;
              })
              ..where((table) => table.deletedAt.equals(notDeletedSentinel))
              ..orderBy([
                (table) => OrderingTerm(
                  expression: table.sortOrder,
                  mode: OrderingMode.asc,
                ),
              ]))
            .get();
    return rows;
  }

  Stream<List<GlobalAgent>> watchByScope(String scope, {String? novelId}) {
    return (select(agents)
          ..where((table) {
            final scopeFilter = table.scope.equals(scope);
            if (novelId != null) {
              return scopeFilter & table.novelId.equals(novelId);
            }
            return scopeFilter;
          })
          ..where((table) => table.deletedAt.equals(notDeletedSentinel))
          ..orderBy([
            (table) => OrderingTerm(
              expression: table.sortOrder,
              mode: OrderingMode.asc,
            ),
          ]))
        .watch();
  }

  Future<void> upsert(GlobalAgent agent) async {
    try {
      await into(agents).insertOnConflictUpdate(agent);
    } catch (error, stackTrace) {
      _log.error(
        '[DB] agents UPSERT id=${agent.id}',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<int> softDelete(String id, {DateTime? deletedAt}) async {
    final now = deletedAt ?? DateTime.now();
    try {
      return await transaction(() async {
        final agent =
            await (select(agents)..where(
                  (table) =>
                      table.id.equals(id) &
                      table.deletedAt.equals(notDeletedSentinel),
                ))
                .getSingleOrNull();
        if (agent == null) {
          return 0;
        }
        final deletionTimes = selectOnly(agents)
          ..addColumns([agents.deletedAt])
          ..where(
            agents.scope.equals(agent.scope) &
                agents.novelId.equals(agent.novelId) &
                agents.slug.equals(agent.slug),
          )
          ..orderBy([OrderingTerm.desc(agents.deletedAt)])
          ..limit(1);
        final latest = (await deletionTimes.getSingle()).read(
          agents.deletedAt,
        )!;
        // 相同作用域和 slug 在同一秒内重复删除时仍须保留两条记录。
        final stamp =
            latest.millisecondsSinceEpoch ~/ 1000 >=
                now.millisecondsSinceEpoch ~/ 1000
            ? latest.add(const Duration(seconds: 1))
            : now;
        return (update(agents)..where((table) => table.id.equals(id))).write(
          AgentsCompanion(deletedAt: Value(stamp), updatedAt: Value(now)),
        );
      });
    } catch (error, stackTrace) {
      _log.error(
        '[DB] UPDATE agents soft delete id=$id error=$error',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<int> hardDelete(String id) {
    return (delete(agents)..where((table) => table.id.equals(id))).go();
  }

  Future<void> reorder(List<String> ids) async {
    await transaction(() async {
      for (var i = 0; i < ids.length; i++) {
        await (update(agents)..where((table) => table.id.equals(ids[i]))).write(
          AgentsCompanion(sortOrder: Value(i)),
        );
      }
    });
  }
}
