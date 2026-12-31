// 职责: 按报告年份记住本机首页横幅的关闭状态。
// 关联文件:
//   lib/shared/widgets/annual_report/entry.dart
//   lib/shared/database/daos/app_settings_dao.dart
//   lib/shared/providers/novel_providers.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
//   .agents/rules/error-handling.md

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/app_database.dart';
import '../logger/app_logger.dart';
import 'novel_providers.dart';

final _log = AppLogger.forModule('AnnualReport');
String _dismissalKey(int year) => 'annual_report.home.dismissed.$year';

final annualReportDismissedProvider = StreamProvider.autoDispose
    .family<bool, int>(
      (ref, year) =>
          _watchDismissal(ref.watch(appDatabaseProvider), _dismissalKey(year)),
    );

Stream<bool> _watchDismissal(AppDatabase db, String key) async* {
  try {
    yield* db.appSettingsDao.watch(key).map((value) => value == '1').distinct();
  } catch (error, stack) {
    _log.error(
      '[DB] table=app_settings op=SELECT id=$key',
      error: error,
      stackTrace: stack,
    );
    rethrow;
  }
}

Future<void> dismissAnnualReportBanner(AppDatabase db, int year) async {
  final key = _dismissalKey(year);
  try {
    await db.appSettingsDao.set(key: key, value: '1');
  } catch (error, stack) {
    _log.error(
      '[DB] table=app_settings op=UPSERT id=$key',
      error: error,
      stackTrace: stack,
    );
    rethrow;
  }
}
