// 职责: 验证地图 Agent 草稿在制图师关闭期间可保留，并按世界独立应用或忽略。
// 关联文件:
//   lib/shared/providers/map_agent_providers.dart
//   lib/shared/models/map_agent.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/models/map_agent.dart';
import 'package:reveric/shared/models/novel_workspace.dart';
import 'package:reveric/shared/providers/map_agent_providers.dart';
import 'package:reveric/shared/providers/workspace_navigation_provider.dart';

const WorkRef _work = (source: localSource, workId: 'novel');

void main() {
  test('retains drafts per world until explicitly discarded', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    const first = MapDesignDraft(worldId: 'world_1', prompt: 'First map');
    const second = MapDesignDraft(worldId: 'world_2', prompt: 'Second map');

    container
        .read(mapDesignDraftsProvider.notifier)
        .submit(work: _work, draft: first);
    container
        .read(mapDesignDraftsProvider.notifier)
        .submit(work: _work, draft: second);

    expect(
      container.read(mapDesignDraftProvider(work: _work, worldId: 'world_1')),
      same(first),
    );
    expect(
      container.read(mapDesignDraftProvider(work: _work, worldId: 'world_2')),
      same(second),
    );

    container
        .read(mapDesignDraftsProvider.notifier)
        .discard(work: _work, worldId: 'world_1');

    expect(
      container.read(mapDesignDraftProvider(work: _work, worldId: 'world_1')),
      isNull,
    );
    expect(
      container.read(mapDesignDraftProvider(work: _work, worldId: 'world_2')),
      same(second),
    );
  });

  test('same world id is isolated across works and sources', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final drafts = container.read(mapDesignDraftsProvider.notifier);
    const foreign = (source: (sourceId: 'remote'), workId: 'novel');
    final other = localWorkRef('other');
    for (final work in [_work, foreign, other]) {
      drafts.submit(
        work: work,
        draft: MapDesignDraft(worldId: 'world', prompt: '$work'),
      );
    }
    final request = container.read(workspaceNavigationProvider)!;
    expect(request.appliesTo(other), isTrue);
    expect(request.appliesTo(_work), isFalse);
    drafts.discard(work: _work, worldId: 'world');
    for (final work in [foreign, other]) {
      expect(
        container
            .read(mapDesignDraftProvider(work: work, worldId: 'world'))
            ?.prompt,
        '$work',
      );
    }
  });

  test('rejects an empty image parameter in a draft', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(
      () => container
          .read(mapDesignDraftsProvider.notifier)
          .submit(
            work: _work,
            draft: const MapDesignDraft(
              worldId: 'world_1',
              prompt: 'Map',
              resolutionId: '',
            ),
          ),
      throwsArgumentError,
    );
  });

  test(
    'preserves arbitrary declared image parameters until generation validation',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      const draft = MapDesignDraft(
        worldId: 'world',
        prompt: 'Map',
        resolutionId: 'workflow-large',
        qualityId: 'studio',
      );
      container
          .read(mapDesignDraftsProvider.notifier)
          .submit(work: _work, draft: draft);
      final saved = container.read(
        mapDesignDraftProvider(work: _work, worldId: 'world'),
      )!;
      expect(saved.resolutionId, 'workflow-large');
      expect(saved.qualityId, 'studio');
    },
  );
  test('custom draft style requires a non-empty description', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(
      () => container
          .read(mapDesignDraftsProvider.notifier)
          .submit(
            work: _work,
            draft: const MapDesignDraft(
              worldId: 'world_1',
              prompt: 'Map',
              styleId: mapCustomStyleId,
            ),
          ),
      throwsArgumentError,
    );
    expect(
      () => container
          .read(mapDesignDraftsProvider.notifier)
          .submit(
            work: _work,
            draft: const MapDesignDraft(
              worldId: 'world_1',
              prompt: 'Map',
              styleId: mapCustomStyleId,
              customStyleWord: '低多边形复古航海图',
            ),
          ),
      returnsNormally,
    );
  });

  test(
    'background submission stores a draft without redirecting the editor',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      const draft = MapDesignDraft(worldId: 'world_1', prompt: 'Map');
      const pending = WorkspaceNavigationRequest(
        section: NovelWorkspaceSection.chapters,
      );
      container.read(workspaceNavigationProvider.notifier).request(pending);
      container
          .read(mapDesignDraftsProvider.notifier)
          .submit(work: localWorkRef('other'), draft: draft, navigate: false);
      expect(container.read(workspaceNavigationProvider), same(pending));
      expect(
        container.read(
          mapDesignDraftProvider(
            work: localWorkRef('other'),
            worldId: draft.worldId,
          ),
        ),
        same(draft),
      );
    },
  );

  test('submitting a draft requests its world in the map workspace', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    container
        .read(mapDesignDraftsProvider.notifier)
        .submit(
          work: _work,
          draft: const MapDesignDraft(
            worldId: 'world_1',
            prompt: 'Agent-authored map prompt',
          ),
        );

    final request = container.read(workspaceNavigationProvider);
    expect(request, isNotNull);
    expect(request!.section, NovelWorkspaceSection.maps);
    expect(request.work, _work);
    expect(request.appliesTo(localWorkRef('other')), isFalse);
    expect(request.itemId, 'world_1');
  });
}
