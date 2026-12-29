// 职责: 确认已下线的建议工具不再注册或下发。
// 关联文件:
//   lib/shared/services/ai/tools.dart
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/services/ai/tools.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/working_overlay.dart';
import '../../../helpers/novel_write_fixture.dart';

void main() {
  test('主 Agent、子 Agent 和已注册工具均不包含 SuggestNextAction', () {
    final manager = _buildManager();
    addTearDown(manager.dispose);
    for (final names in [
      aiToolCatalog.map((e) => e.name),
      defaultAgentToolNames(),
      defaultSubAgentToolNames(),
      manager.allToolNames(),
      manager.allToolDefs().map((tool) => tool.name),
    ]) {
      expect(names, isNot(contains('SuggestNextAction')));
    }
  });
}

AiToolManager _buildManager() {
  final db = NovelContentDatabase.forTest(NativeDatabase.memory());
  final appDb = AppDatabase.forTest(NativeDatabase.memory());
  final contentService = NovelContentService(db);
  addTearDown(() async {
    await db.close();
    await appDb.close();
  });
  return AiToolManager(
    contentService,
    workingOverlayService: WorkingOverlayService(
      db,
      contentService,
      novelWriteService: buildNovelWriteService(appDb),
      readNovel: appDb.novelDao.get,
    ),
  )..registerAllTools();
}
