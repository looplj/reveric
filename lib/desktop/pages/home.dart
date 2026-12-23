// 职责: 桌面端首页 — 分别展示小说库与剧本库、最近 AI 会话与全局智能体入口。
// 关联文件:
//   lib/shared/components/reveric_dialog.dart
//   lib/shared/widgets/confirm_dialog.dart
//   lib/desktop/pages/workspace_editor_page.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/providers/subagent_providers.dart
//   lib/shared/providers/agent_skill_providers.dart
//   lib/shared/providers/novel_agent_skill_providers.dart
//   lib/shared/database/app_database.dart
//   lib/shared/services/novel_import.dart
//   lib/shared/widgets/home/home_activity.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/library.json
//   assets/translations/zh-CN/library.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/agent_shortcut.json
//   assets/translations/zh-CN/agent_shortcut.json
//   lib/desktop/features/reading/reading_page.dart
//   assets/translations/en/reading.json
//   assets/translations/zh-CN/reading.json
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
//   assets/translations/en/agent_skill.json
//   assets/translations/zh-CN/agent_skill.json
//   assets/translations/en/agent_studio.json
//   assets/translations/zh-CN/agent_studio.json
//   assets/translations/en/editor.json
//   assets/translations/zh-CN/editor.json
//   assets/translations/en/settings.json
//   assets/translations/en/provider.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/zh-CN/provider.json
//   lib/shared/widgets/unsaved_changes_dialog.dart
//   lib/shared/widgets/settings/leave_guard.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
import 'dart:async';

import '../../shared/widgets/plugin_view/navigation.dart';
import '../../shared/widgets/plugin_view/page.dart';
import '../../shared/models/plugin/view.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../shared/components/dialog_feedback.dart';
import '../../shared/localization/app_localization.dart';
import '../../shared/localization/locale_keys.dart';
import '../../shared/services/home_quick_create.dart';
import '../../shared/widgets/home/mode_switcher.dart';
import '../../shared/models/ai_provider.dart' show AiModelOption;
import '../../shared/models/content_kind.dart';
import '../../shared/models/production/media.dart' show MediaException;
import '../../shared/models/novel_agent_skill.dart';
import '../../shared/models/subagent.dart';
import '../../shared/models/novel.dart';
import '../../shared/models/novel_cover_input.dart';
import '../../shared/models/optional.dart';
import '../../shared/models/work_ref.dart';
import '../../shared/providers/novel_providers.dart';
import '../../shared/providers/workspace_capabilities.dart';
import '../../shared/providers/novel_agent_skill_providers.dart';
import '../../shared/providers/production_media.dart';
import '../../shared/services/novel_import.dart';
import '../../shared/services/novel_write.dart'
    show NovelTitleConflictException;
import '../../shared/theme/theme.dart';
import '../../shared/logger/app_logger.dart';
import '../../shared/widgets/app_background.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/guide/tour.dart';
import '../../shared/widgets/guide/trigger.dart';
import '../../shared/widgets/settings/leave_guard.dart';
import '../../shared/widgets/unsaved_changes_dialog.dart';
import '../../shared/widgets/home/home_activity.dart';
import '../../shared/services/demo_novel.dart';
import '../widgets/agent_management/plugins_page.dart';
import '../widgets/agent_management/ai_assistant_page.dart';
import '../widgets/agent_management/ai_providers_page.dart';
import '../widgets/agent_management/mcp_page.dart';
import '../widgets/agent_management/expert_team_page.dart';
import '../features/agent_skills/setup_panel.dart';
import '../features/agent_skills/setup_edit_panel.dart';
import '../widgets/desktop_window_frame.dart';
import '../widgets/desktop_save_shortcut.dart';
import '../widgets/novel_create_submitter.dart';
import '../widgets/novel_form_dialog.dart';
import '../widgets/novel_import_dialog.dart';
import '../../shared/services/screenplay_import.dart';
import '../../shared/widgets/screenplay/import_dialog.dart';
import '../features/asset/asset_library_view.dart';
import '../features/production/package_actions.dart';
import '../features/canvas_gallery/page.dart';
import '../features/remote_access/titlebar_chip.dart';
import '../widgets/home/library_home_panel.dart';
import '../widgets/home/start_panel.dart';
import '../widgets/settings/settings_dialog.dart';
import '../widgets/agent_management/subagent_edit_panel.dart';
import '../widgets/agent_management/subagent_prompt_edit_panel.dart';
import '../widgets/community_row.dart';
import '../widgets/user_profile_bar.dart';
import '../widgets/update_entry.dart';
import '../features/reading/reading_page.dart';
import 'settings/usage_page.dart';
import 'workspace_editor_page.dart';
import '../../shared/components/reveric_dialog.dart';

final _log = AppLogger.forModule('Home');

sealed class _HomeContentSelection {
  const _HomeContentSelection();
}

final class _HomeStartSelection extends _HomeContentSelection {
  const _HomeStartSelection();
}

final class _HomeLibrarySelection extends _HomeContentSelection {
  const _HomeLibrarySelection(this.contentKind);

  /// 小说库与剧本库各是一个独立入口。
  final String contentKind;
}

final class _HomeAssetLibrarySelection extends _HomeContentSelection {
  const _HomeAssetLibrarySelection();
}

final class _HomeSubAgentSelection extends _HomeContentSelection {
  const _HomeSubAgentSelection(this.agent);

  final SubAgent agent;
}

final class _HomeSubAgentPromptSelection extends _HomeContentSelection {
  const _HomeSubAgentPromptSelection(this.agent);

  final SubAgent agent;
}

final class _HomeExpertTeamSelection extends _HomeContentSelection {
  const _HomeExpertTeamSelection();
}

final class _HomeAiProvidersSelection extends _HomeContentSelection {
  const _HomeAiProvidersSelection();
}

final class _HomeAiAssistantSelection extends _HomeContentSelection {
  const _HomeAiAssistantSelection();
}

final class _HomeMcpSelection extends _HomeContentSelection {
  const _HomeMcpSelection();
}

final class _HomePluginsSelection extends _HomeContentSelection {
  const _HomePluginsSelection();
}

final class _HomeSettingsSelection extends _HomeContentSelection {
  const _HomeSettingsSelection();
}

final class _HomeUsageSelection extends _HomeContentSelection {
  const _HomeUsageSelection();
}

final class _HomeSkillListSelection extends _HomeContentSelection {
  const _HomeSkillListSelection();
}

final class _HomeGlobalSkillSelection extends _HomeContentSelection {
  const _HomeGlobalSkillSelection(this.skill);

  final NovelAgentSkillModel? skill;
}

final class _HomePluginPageSelection extends _HomeContentSelection {
  const _HomePluginPageSelection(this.view);

  final PluginView view;
}

Widget _buildGlobalSkillEditor({
  required BuildContext context,
  required WidgetRef ref,
  required NovelAgentSkillModel? skill,
  required GlobalKey headerGestureExclusionKey,
  required VoidCallback onBack,
  required ValueChanged<NovelAgentSkillModel> onSaved,
  ValueChanged<bool>? onHasChangesChanged,
  ValueChanged<Future<bool> Function()?>? onRegisterSave,
  ValueChanged<bool Function()?>? onRegisterHasChanges,
  ValueChanged<bool Function()?>? onRegisterIsBlankCreateDraft,
}) {
  var activeSkill = skill;
  return AgentSkillSetupEditPanel(
    draft: activeSkill == null
        ? const AgentSkillSetupEditDraft.novel()
        : AgentSkillSetupEditDraft(
            name: activeSkill.name,
            whenToUse: activeSkill.whenToUse,
            description: activeSkill.description,
            prompt: activeSkill.prompt,
            category: activeSkill.category,
            tags: activeSkill.tags,
            references: activeSkill.references,
            enabled: activeSkill.enabled,
          ),
    createTitleKey: LocaleKeys.commonCreate,
    headerGestureExclusionKey: headerGestureExclusionKey,
    headerTrailingInset: DesktopWindowFrame.trailingInset,
    onBack: onBack,
    // 新建草稿还没有任何版本，保存后才出现历史入口。
    onHasChangesChanged: onHasChangesChanged,
    onRegisterSave: onRegisterSave,
    onRegisterHasChanges: onRegisterHasChanges,
    onRegisterIsBlankCreateDraft: onRegisterIsBlankCreateDraft,
    onSave: (draft) async {
      final notifier = ref.read(installedAgentSkillsProvider.notifier);
      late final NovelAgentSkillModel saved;
      if (activeSkill == null) {
        saved = await notifier.createNovelLocalSkill(
          InstallSkillInput(
            sourceKind: AgentSkillSourceKind.novelLocal,
            name: draft.name,
            whenToUse: draft.whenToUse,
            description: draft.description,
            prompt: draft.prompt,
            category: draft.category,
            tags: draft.tags,
            references: draft.references,
            enabled: draft.enabled,
          ),
        );
      } else {
        final updated = activeSkill!.copyWith(
          name: draft.name,
          whenToUse: draft.whenToUse,
          description: draft.description,
          prompt: draft.prompt,
          category: draft.category,
          tags: draft.tags,
          references: draft.references,
          enabled: draft.enabled,
        );
        await notifier.updateSnapshotFields(updated);
        saved = updated;
      }
      activeSkill = saved;
      return AgentSkillSetupEditDraft(
        name: saved.name,
        whenToUse: saved.whenToUse,
        description: saved.description,
        prompt: saved.prompt,
        category: saved.category,
        tags: saved.tags,
        references: saved.references,
        enabled: saved.enabled,
      );
    },
    onSaved: (_) {
      onSaved(activeSkill!);
    },
  );
}

class NovelHomePage extends HookConsumerWidget {
  const NovelHomePage({super.key, this.librarySource = localSource});

  final SourceRef librarySource;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final novelsAsync = ref.watch(novelsProvider(librarySource));
    bool mayImport() {
      final access = ref.read(shelfCapabilitiesProvider(librarySource));
      return access.canImport && access.online;
    }

    final selection = useState<_HomeContentSelection>(
      const _HomeStartSelection(),
    );
    final novelSerial = useState(1);
    final isDeletingNovel = useState(false);
    // 顶部问候栏按钮（新建作品、导入 TXT）和 DesktopWindowFrame 的标题栏拖拽层重叠；
    // 将它注册为排除区域，避免双击按钮时触发窗口最大化/还原。
    // 小说库和剧本库同时挂载，各用一个 key，只登记当前可见的那个。
    final greetingHeaderKeys = useMemoized(
      () => {
        contentKindNovel: GlobalKey(),
        contentKindScreenplay: GlobalKey(),
        contentKindCanvas: GlobalKey(),
      },
      [],
    );
    // 编辑面板标题栏按钮（Save / Cancel / Delete 等）同样在标题栏拖拽层内；
    // 共用一个 key，因为同一时刻只有一个面板可见。
    final editPanelHeaderKey = useMemoized(() => GlobalKey(), []);
    final remoteChipKey = useMemoized(() => GlobalKey(), []);
    final subAgentHasChanges = useState(false);
    final skillHasChanges = useState(false);
    final activeAgentPanelSave = useRef<Future<bool> Function()?>(null);
    final activeAgentPanelHasChanges = useRef<bool Function()?>(null);
    final activeAgentPanelIsBlankCreateDraft = useRef<bool Function()?>(null);
    final pluginPageHasChanges = useRef<bool Function()?>(null);
    // 供应商草稿、MCP 与快捷方式编辑表单沿用设置区的离开守卫，切换侧栏前由它们自行询问。
    final settingsLeave = useMemoized(SettingsLeaveController.new);
    // 首页一句话快速开始：按小说 / 短剧（剧本） / 图像（画布） / 视频（画布）建作品并进入编辑器启动 AI。
    Future<bool> startCreationFromHome(
      HomeCreationMode mode,
      String idea,
      List<HomeStartAttachment> attachments, {
      AiModelOption? model,
      String? reasoningEffort,
    }) async {
      final actions = ref.read(novelCommandsProvider(localSource));
      final queries = ref.read(novelQueriesProvider(localSource));
      final mediaLibrary = ref.read(mediaLibraryServiceProvider);
      final messenger = ScaffoldMessenger.of(context);
      final navigator = Navigator.of(context);
      final orchestrator = HomeQuickCreateOrchestrator(
        actions,
        importCanvasMedia: ({required novelId, required mediaFiles}) =>
            importHomeCanvasMedia(
              novelId: novelId,
              mediaFiles: mediaFiles,
              queries: queries,
              mediaLibrary: mediaLibrary,
            ),
      );
      final untitledNovelTitle = context.t(LocaleKeys.libraryUntitledNovel);
      final defaultScreenplayTitle = context.t(
        LocaleKeys.homeDefaultScreenplayTitle,
      );
      final defaultCanvasTitle = context.t(
        LocaleKeys.libraryDefaultCanvasTitle,
      );
      final kickoffTitle = homeCreationModeLabel(context, mode);
      final failedMessage = context.t(LocaleKeys.libraryCreateNovelFailed);
      final mediaFailedMessage = context.t(LocaleKeys.mediaImportFailed);
      try {
        final launch = await orchestrator.create(
          mode: mode,
          idea: idea,
          attachments: attachments,
          model: model,
          reasoningEffort: reasoningEffort,
          untitledNovelTitle: untitledNovelTitle,
          defaultScreenplayTitle: defaultScreenplayTitle,
          defaultCanvasTitle: defaultCanvasTitle,
          kickoffTitle: kickoffTitle,
        );
        if (!context.mounted) {
          return true;
        }
        novelSerial.value += 1;
        navigator.push(
          MaterialPageRoute(
            builder: (_) => WorkspaceEditorPage(
              novelId: launch.novelId,
              initialChatKickoffPrompt: launch.kickoffPrompt,
              initialChatKickoffTitle: launch.kickoffTitle,
              initialChatHandoff: launch.handoff,
              openChatOnEntry: launch.openChatOnEntry,
            ),
          ),
        );
        return true;
      } catch (error, stackTrace) {
        _log.error(
          'startCreationFromHome caught error=$error mode=${mode.name}',
          error: error,
          stackTrace: stackTrace,
        );
        if (!context.mounted) {
          return false;
        }
        final message = error is MediaException
            ? mediaFailedMessage
            : failedMessage;
        messenger.showSnackBar(SnackBar(content: Text(message)));
        return false;
      }
    }

    Future<void> deleteNovel(Novel novel) async {
      if (isDeletingNovel.value) {
        return;
      }

      final shouldDelete = await _showDeleteConfirm(context, novel);
      if (!context.mounted || !shouldDelete) {
        return;
      }

      final actions = ref.read(novelCommandsProvider(librarySource));
      final messenger = ScaffoldMessenger.of(context);
      isDeletingNovel.value = true;

      try {
        await actions.deleteNovel((source: librarySource, workId: novel.id));
        if (!context.mounted) {
          return;
        }
        isDeletingNovel.value = false;
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              context.t(
                LocaleKeys.libraryDeleteNovelSuccess,
                namedArgs: {'title': novel.title},
              ),
            ),
          ),
        );
      } catch (error) {
        if (!context.mounted) {
          return;
        }
        isDeletingNovel.value = false;
        messenger.showSnackBar(
          SnackBar(
            content: Text(context.t(LocaleKeys.libraryDeleteNovelFailed)),
          ),
        );
      }
    }

    void openEditNovelDialog(Novel novel) {
      showRevericDialog<void>(
        context: context,
        builder: (_) => DialogFeedback.scope(
          builder: (dialogContext) => NovelFormDialog.edit(
            novel: novel,
            onSubmit:
                ({
                  required title,
                  required authorName,
                  required description,
                  required category,
                  required type,
                  required contentKind,
                  required plannedEpisodeCount,
                  required sourceNovelId,
                  required coverSourcePath,
                  required removeCover,
                  required tags,
                }) async {
                  final actions = ref.read(
                    novelCommandsProvider(librarySource),
                  );
                  final messenger = ScaffoldMessenger.of(dialogContext);
                  try {
                    await actions.updateNovel(
                      work: (source: librarySource, workId: novel.id),
                      title: Optional.present(title),
                      authorName: Optional.present(authorName),
                      description: Optional.present(description),
                      category: Optional.present(category),
                      type: Optional.present(type),
                      sourceNovelId: Optional.present(sourceNovelId),
                      cover: removeCover
                          ? const Optional.present(null)
                          : coverSourcePath == null
                          ? const Optional.absent()
                          : Optional.present(NovelCoverFile(coverSourcePath)),
                      tags: Optional.present(tags),
                    );
                    if (!dialogContext.mounted) {
                      return true;
                    }
                    DialogFeedback.hostMessengerOf(dialogContext).showSnackBar(
                      SnackBar(
                        content: Text(context.t(LocaleKeys.commonSaved)),
                      ),
                    );
                    return true;
                  } on NovelTitleConflictException catch (error) {
                    if (!dialogContext.mounted) {
                      return false;
                    }
                    messenger.showSnackBar(
                      SnackBar(
                        content: Text(
                          context.t(
                            LocaleKeys.libraryDuplicateName,
                            namedArgs: {'name': error.title},
                          ),
                        ),
                      ),
                    );
                    return false;
                  } catch (_) {
                    if (!dialogContext.mounted) {
                      return false;
                    }
                    messenger.showSnackBar(
                      SnackBar(
                        content: Text(
                          context.t(LocaleKeys.editorSaveNovelFailed),
                        ),
                      ),
                    );
                    return false;
                  }
                },
          ),
        ),
      );
    }

    Future<void> createCanvas() async {
      queueWorkCreate(context, contentKindCanvas);
      try {
        final id = await ref
            .read(novelCommandsProvider(librarySource))
            .createCanvas(
              defaultTitle: context.t(LocaleKeys.libraryDefaultCanvasTitle),
            );
        if (context.mounted) {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => WorkspaceEditorPage(novelId: id),
            ),
          );
        }
      } catch (error, stack) {
        _log.error('Create canvas failed', error: error, stackTrace: stack);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(context.t(LocaleKeys.editorSaveNovelFailed)),
            ),
          );
        }
      }
    }

    void openCreateNovelDialog(String contentKind) {
      if (contentKind == contentKindCanvas) {
        createCanvas();
        return;
      }

      final isNovel = contentKind == contentKindNovel;
      final novels = novelsAsync.maybeWhen(
        data: (list) => list,
        orElse: () => <Novel>[],
      );
      final hasDemo = novels.any((n) => n.tags.contains('demo'));

      showRevericDialog<void>(
        context: context,
        builder: (_) => DialogFeedback.scope(
          builder: (dialogContext) => NovelFormDialog.create(
            initialContentKind: contentKind,
            onSubmit: createWorkSubmitter(
              context,
              ref,
              feedbackContext: dialogContext,
            ),
            onCreateDemoNovel: !isNovel || hasDemo
                ? null
                : () => createDemoNovelWithNavigation(
                    context,
                    ref,
                    feedbackContext: dialogContext,
                  ),
          ),
        ),
      );
    }

    // 导入剧本：以文件名建剧本并把原文存为资料，进编辑器后由 AI 按提示词分段读取改编。
    Future<void> importScreenplay() async {
      if (!mayImport()) {
        return;
      }
      final request = await showScreenplayImport(context, mobile: false);
      if (!context.mounted || request == null || !mayImport()) {
        return;
      }
      final novelWriteService = ref.read(novelWriteServiceProvider);
      final messenger = ScaffoldMessenger.of(context);
      final navigator = Navigator.of(context);
      final kickoffTitle = context.t(LocaleKeys.libraryImportScreenplay);
      try {
        final title = request.source.title.isEmpty
            ? context.t(LocaleKeys.libraryUntitledNovel)
            : request.source.title;
        final screenplayId = await novelWriteService.createImportedScreenplay(
          title: title,
          sourceContent: request.source.content,
        );
        if (!context.mounted) {
          return;
        }
        novelSerial.value += 1;
        navigator.push(
          MaterialPageRoute(
            builder: (_) => WorkspaceEditorPage(
              novelId: screenplayId,
              initialChatKickoffPrompt: buildScreenplayImportKickoffPrompt(
                prompt: request.prompt,
                materialTitle: title,
                lineCount: request.source.lineCount,
              ),
              initialChatKickoffTitle: kickoffTitle,
            ),
          ),
        );
      } catch (error) {
        _log.error('importScreenplay caught error=$error', error: error);
        if (!context.mounted) {
          return;
        }
        messenger.showSnackBar(
          SnackBar(
            content: Text(context.t(LocaleKeys.libraryCreateNovelFailed)),
          ),
        );
      }
    }

    /// 从一本小说出发新建改编剧本：类型、来源与原著信息预填，其余交给用户确认。
    void adaptNovel(Novel novel) {
      showNovelAdaptationDialog(context, ref, novel);
    }

    Future<void> openImportNovelDialog({bool distill = false}) async {
      if (!mayImport()) {
        return;
      }
      final file = await openFile(
        acceptedTypeGroups: [
          const XTypeGroup(label: 'text', extensions: ['txt']),
        ],
      );
      if (!context.mounted || file == null) {
        return;
      }
      final filePath = file.path;

      final novelWriteService = ref.read(novelWriteServiceProvider);
      final importService = NovelImportService(
        novelWriteService: novelWriteService,
      );
      final messenger = ScaffoldMessenger.of(context);
      final navigator = Navigator.of(context);
      final NovelImportResult? importResult;
      try {
        final parsed = await importService.parseTxtFile(filePath);
        if (!context.mounted || !mayImport()) {
          return;
        }
        if (parsed.chapters.isEmpty) {
          // 提示里带了章节标题的格式要求，多留些时间读完。
          messenger.showSnackBar(
            SnackBar(
              content: Text(context.t(LocaleKeys.libraryImportTxtEmpty)),
              duration: const Duration(seconds: 8),
            ),
          );
          return;
        }
        importResult = distill
            ? await importService.importParsed(parsed)
            : await showRevericDialog<NovelImportResult>(
                context: context,
                builder: (_) => NovelImportDialog(
                  filePath: filePath,
                  parsed: parsed,
                  onSubmit:
                      ({
                        required title,
                        required description,
                        required category,
                        required type,
                        required tags,
                      }) {
                        if (!context.mounted || !mayImport()) {
                          throw StateError('workspace.read_only');
                        }
                        return importService.importParsed(
                          parsed,
                          title: title,
                          description: description,
                          category: category,
                          type: type,
                          tags: tags,
                        );
                      },
                ),
              );
      } catch (error, stackTrace) {
        _log.error('Import novel failed', error: error, stackTrace: stackTrace);
        if (context.mounted) {
          messenger.showSnackBar(
            SnackBar(
              content: Text(context.t(LocaleKeys.libraryImportTxtFailed)),
            ),
          );
        }
        return;
      }
      if (!context.mounted || importResult == null) {
        return;
      }
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            context.t(
              LocaleKeys.libraryImportTxtSuccess,
              namedArgs: {
                'chapters': '${importResult.chapterCount}',
                'volumes': '${importResult.volumeCount}',
              },
            ),
          ),
        ),
      );

      final importedNovelId = importResult.novelId;
      final kickoffTitle = distill
          ? context.t(LocaleKeys.libraryDistill)
          : null;
      navigator.push(
        MaterialPageRoute(
          builder: (_) => WorkspaceEditorPage(
            novelId: importedNovelId,
            openChatOnEntry: true,
            initialChatKickoffPrompt: distill
                ? novelDistillationKickoffPrompt
                : null,
            initialChatKickoffTitle: kickoffTitle,
          ),
        ),
      );
    }

    Future<void> updateNovelStatus(Novel novel, String status) async {
      final actions = ref.read(novelCommandsProvider(librarySource));
      final messenger = ScaffoldMessenger.of(context);

      try {
        await actions.updateNovelStatus(
          work: (source: librarySource, workId: novel.id),
          status: status,
        );
        if (!context.mounted) return;
        messenger.showSnackBar(
          SnackBar(content: Text(context.t(LocaleKeys.commonSaved))),
        );
      } catch (error) {
        messenger.showSnackBar(
          SnackBar(content: Text(context.t(LocaleKeys.homeUpdateStatusFailed))),
        );
      }
    }

    bool isSameSelection(
      _HomeContentSelection currentSelection,
      _HomeContentSelection nextSelection,
    ) {
      return switch ((currentSelection, nextSelection)) {
        (_HomeStartSelection(), _HomeStartSelection()) => true,
        (
          _HomeLibrarySelection(contentKind: final currentKind),
          _HomeLibrarySelection(contentKind: final nextKind),
        ) =>
          currentKind == nextKind,
        (
          _HomeSubAgentSelection(agent: final currentAgent),
          _HomeSubAgentSelection(agent: final nextAgent),
        ) =>
          currentAgent.id == nextAgent.id,
        (
          _HomeSubAgentPromptSelection(agent: final currentAgent),
          _HomeSubAgentPromptSelection(agent: final nextAgent),
        ) =>
          currentAgent.id == nextAgent.id,
        (_HomeExpertTeamSelection(), _HomeExpertTeamSelection()) => true,
        (_HomeAiProvidersSelection(), _HomeAiProvidersSelection()) => true,
        (_HomeAiAssistantSelection(), _HomeAiAssistantSelection()) => true,
        (_HomeMcpSelection(), _HomeMcpSelection()) => true,
        (_HomePluginsSelection(), _HomePluginsSelection()) => true,
        (_HomeSettingsSelection(), _HomeSettingsSelection()) => true,
        (_HomeAssetLibrarySelection(), _HomeAssetLibrarySelection()) => true,
        (_HomeUsageSelection(), _HomeUsageSelection()) => true,
        (_HomeSkillListSelection(), _HomeSkillListSelection()) => true,
        (
          _HomeGlobalSkillSelection(skill: final currentSkill),
          _HomeGlobalSkillSelection(skill: final nextSkill),
        ) =>
          currentSkill?.id == nextSkill?.id,
        (
          _HomePluginPageSelection(view: final currentView),
          _HomePluginPageSelection(view: final nextView),
        ) =>
          currentView.pluginId == nextView.pluginId &&
              currentView.id == nextView.id,
        _ => false,
      };
    }

    bool hasUnsavedChanges() {
      return switch (selection.value) {
        _HomeSubAgentSelection() ||
        _HomeSubAgentPromptSelection() => subAgentHasChanges.value,
        _HomeGlobalSkillSelection() =>
          activeAgentPanelHasChanges.value?.call() ?? skillHasChanges.value,
        _HomePluginPageSelection() =>
          pluginPageHasChanges.value?.call() ?? false,
        _ => false,
      };
    }

    bool isBlankCreateDraftSelection() {
      return switch (selection.value) {
        _HomeGlobalSkillSelection(:final skill) =>
          skill == null &&
              (activeAgentPanelIsBlankCreateDraft.value?.call() ?? false),
        _ => false,
      };
    }

    void clearActiveAgentHasChanges() {
      switch (selection.value) {
        case _HomeSubAgentSelection() || _HomeSubAgentPromptSelection():
          subAgentHasChanges.value = false;
        case _HomeGlobalSkillSelection():
          skillHasChanges.value = false;
        default:
          break;
      }
    }

    Future<UnsavedChangesDecision?> showAgentUnsavedChangesDialog() {
      return showUnsavedChangesDialog(
        context: context,
        titleKey: LocaleKeys.editorUnsavedChangesTitle,
        messageKey: LocaleKeys.editorUnsavedChangesMessage,
        // 插件页面的草稿由插件自己保存，宿主只能放弃或留下。
        showSave: selection.value is! _HomePluginPageSelection,
      );
    }

    /// 返回 true 表示「拦截」（不允许离开）；false 表示放行。
    Future<bool> guardUnsavedChanges() async {
      if (!await settingsLeave.confirmLeave()) {
        return true;
      }
      if (isBlankCreateDraftSelection()) {
        clearActiveAgentHasChanges();
        return false;
      }
      if (!hasUnsavedChanges()) {
        return false;
      }
      final decision = await showAgentUnsavedChangesDialog();
      switch (decision) {
        case null:
          return true;
        case UnsavedChangesDecision.discard:
          clearActiveAgentHasChanges();
          return false;
        case UnsavedChangesDecision.save:
          final save = activeAgentPanelSave.value;
          final saved = save != null && await save();
          if (!saved) {
            return true;
          }
          clearActiveAgentHasChanges();
          return false;
      }
    }

    Future<void> selectContent(_HomeContentSelection nextSelection) async {
      if (isSameSelection(selection.value, nextSelection)) {
        return;
      }
      if (await guardUnsavedChanges()) {
        return;
      }
      selection.value = nextSelection;
    }

    void showSavedToast() {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.t(LocaleKeys.commonSaved))),
      );
    }

    _HomeContentSelection listSelectionForCurrentEdit() {
      return switch (selection.value) {
        _HomeSubAgentSelection() ||
        _HomeSubAgentPromptSelection() => const _HomeExpertTeamSelection(),
        _HomeGlobalSkillSelection() => const _HomeSkillListSelection(),
        _ => const _HomeLibrarySelection(contentKindNovel),
      };
    }

    void handleEntitySaved() {
      clearActiveAgentHasChanges();
      selection.value = listSelectionForCurrentEdit();
      showSavedToast();
    }

    SubAgent newSubAgentDraft() {
      return SubAgent(
        id: '__new__${DateTime.now().microsecondsSinceEpoch}',
        slug: '',
        name: '',
        description: '',
        prompt: '',
        scope: SubAgentScope.global,
        sortOrder: 0,
      );
    }

    final contentSelection = selection.value;
    final homeGuideKeys = useMemoized(
      () => (
        novel: GlobalKey(),
        screenplay: GlobalKey(),
        canvas: GlobalKey(),
        models: GlobalKey(),
        skills: GlobalKey(),
        subagents: GlobalKey(),
        plugins: GlobalKey(),
        usage: GlobalKey(),
      ),
    );
    final galleryGuideKey = useMemoized(GlobalKey.new);
    useAutoGuideTour(
      ref: ref,
      tourId: GuideTourId.home,
      buildSteps: (ctx) => [
        GuideStep(
          id: 'home_novel',
          targetKey: homeGuideKeys.novel,
          icon: RevericIcons.menu_book_rounded,
          title: ctx.t(LocaleKeys.onboardingGuideHomeNovelTitle),
          description: ctx.t(LocaleKeys.onboardingGuideHomeNovelBody),
          onBeforeEnter: () {
            unawaited(
              selectContent(const _HomeLibrarySelection(contentKindNovel)),
            );
          },
        ),
        GuideStep(
          id: 'home_screenplay',
          targetKey: homeGuideKeys.screenplay,
          icon: RevericIcons.movie_outlined,
          title: ctx.t(LocaleKeys.onboardingGuideHomeScreenplayTitle),
          description: ctx.t(LocaleKeys.onboardingGuideHomeScreenplayBody),
          onBeforeEnter: () {
            unawaited(
              selectContent(const _HomeLibrarySelection(contentKindScreenplay)),
            );
          },
        ),
        GuideStep(
          id: 'home_canvas',
          targetKey: homeGuideKeys.canvas,
          icon: RevericIcons.flow_arrow,
          title: ctx.t(LocaleKeys.onboardingGuideHomeCanvasTitle),
          description: ctx.t(LocaleKeys.onboardingGuideHomeCanvasBody),
          onBeforeEnter: () {
            unawaited(
              selectContent(const _HomeLibrarySelection(contentKindCanvas)),
            );
          },
        ),
        GuideStep(
          id: 'home_gallery',
          targetKey: galleryGuideKey,
          icon: RevericIcons.public,
          title: ctx.t(LocaleKeys.onboardingGuideHomeGalleryTitle),
          description: ctx.t(LocaleKeys.onboardingGuideHomeGalleryBody),
          onBeforeEnter: () {
            unawaited(
              selectContent(const _HomeLibrarySelection(contentKindCanvas)),
            );
          },
        ),
        GuideStep(
          id: 'home_models',
          targetKey: homeGuideKeys.models,
          icon: RevericIcons.hub_outlined,
          title: ctx.t(LocaleKeys.onboardingGuideHomeModelsTitle),
          description: ctx.t(LocaleKeys.onboardingGuideHomeModelsBody),
          onBeforeEnter: () {
            unawaited(selectContent(const _HomeAiProvidersSelection()));
          },
          childTours: const [GuideTourId.aiProviders],
        ),
        GuideStep(
          id: 'home_usage',
          targetKey: homeGuideKeys.usage,
          icon: RevericIcons.bar_chart_outlined,
          title: ctx.t(LocaleKeys.onboardingGuideHomeUsageTitle),
          description: ctx.t(LocaleKeys.onboardingGuideHomeUsageBody),
          onBeforeEnter: () {
            unawaited(selectContent(const _HomeUsageSelection()));
          },
        ),
        GuideStep(
          id: 'home_skills',
          targetKey: homeGuideKeys.skills,
          icon: RevericIcons.auto_awesome_outlined,
          title: ctx.t(LocaleKeys.onboardingGuideHomeSkillsTitle),
          description: ctx.t(LocaleKeys.onboardingGuideHomeSkillsBody),
          onBeforeEnter: () {
            unawaited(selectContent(const _HomeSkillListSelection()));
          },
          childTours: const [GuideTourId.skills],
        ),
        GuideStep(
          id: 'home_subagents',
          targetKey: homeGuideKeys.subagents,
          icon: RevericIcons.groups_outlined,
          title: ctx.t(LocaleKeys.onboardingGuideHomeSubagentsTitle),
          description: ctx.t(LocaleKeys.onboardingGuideHomeSubagentsBody),
          onBeforeEnter: () {
            unawaited(selectContent(const _HomeExpertTeamSelection()));
          },
          childTours: const [GuideTourId.subagents],
        ),
        GuideStep(
          id: 'home_plugins',
          targetKey: homeGuideKeys.plugins,
          icon: RevericIcons.layers_outlined,
          title: ctx.t(LocaleKeys.onboardingGuideHomePluginsTitle),
          description: ctx.t(LocaleKeys.onboardingGuideHomePluginsBody),
          onBeforeEnter: () {
            unawaited(selectContent(const _HomePluginsSelection()));
          },
        ),
      ],
      onClosed: (completed) {
        if (!completed) {
          return;
        }
        unawaited(selectContent(const _HomeStartSelection()));
      },
    );
    useOnListenableChange(guideTourChain.current, () {
      switch (guideTourChain.current.value) {
        case GuideTourId.aiProviders:
          unawaited(selectContent(const _HomeAiProvidersSelection()));
        case GuideTourId.skills:
          unawaited(selectContent(const _HomeSkillListSelection()));
        case GuideTourId.subagents:
          unawaited(selectContent(const _HomeExpertTeamSelection()));
        case GuideTourId.home || null:
          break;
      }
    });

    HomeLibraryPanel buildLibraryPanel(String contentKind) {
      return HomeLibraryPanel(
        key: ValueKey((librarySource, contentKind)),
        source: librarySource,
        contentKind: contentKind,
        novelsAsync: novelsAsync,
        headerGestureExclusionKey: greetingHeaderKeys[contentKind]!,
        onDistill: () => openImportNovelDialog(distill: true),
        onCreateNovel: () => openCreateNovelDialog(contentKind),
        onImportNovel: contentKind == contentKindCanvas
            ? () => importCanvasFromShelf(context, source: librarySource)
            : openImportNovelDialog,
        onOpenCanvasGallery: contentKind == contentKindCanvas
            ? () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const CanvasGalleryPage(),
                ),
              )
            : null,
        galleryGuideKey: contentKind == contentKindCanvas
            ? galleryGuideKey
            : null,
        onImportScreenplay: importScreenplay,
        onCreateDemoNovel: () => createDemoNovelWithNavigation(context, ref),
        onDeleteNovel: (novel) => deleteNovel(novel),
        onAdaptNovel: adaptNovel,
        onEditNovel: (novel) => openEditNovelDialog(novel),
        onOpenNovel: (novel) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => WorkspaceEditorPage(novelId: novel.id),
            ),
          );
        },
        onReadNovel: (novel) {
          if (!novel.hasContentDatabase) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  context.t(LocaleKeys.readingNoChaptersDescription),
                ),
              ),
            );
            return;
          }
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => DesktopReadingPage(
                novelId: novel.id,
                novelTitle: novel.title,
                databasePath: novel.contentDatabasePath!,
              ),
            ),
          );
        },
        onUpdateStatus: updateNovelStatus,
      );
    }

    final mainContent = switch (contentSelection) {
      _HomeStartSelection() => HomeStartPanel(
        novelsAsync: ref.watch(novelsProvider(localSource)),
        onStartCreate: startCreationFromHome,
        onOpenNovel: (novel) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => WorkspaceEditorPage(novelId: novel.id),
            ),
          );
        },
        onOpenLibrary: (contentKind) {
          selectContent(_HomeLibrarySelection(contentKind));
        },
        onOpenModelSettings: () {
          selectContent(const _HomeAiProvidersSelection());
        },
      ),
      _HomeAiProvidersSelection() => AiProvidersPage(
        headerGestureExclusionKey: editPanelHeaderKey,
        headerTrailingInset: DesktopWindowFrame.trailingInset,
      ),
      _HomeAiAssistantSelection() => AiAssistantPage(
        headerGestureExclusionKey: editPanelHeaderKey,
        headerTrailingInset: DesktopWindowFrame.trailingInset,
      ),
      _HomeMcpSelection() => McpPage(
        headerGestureExclusionKey: editPanelHeaderKey,
        headerTrailingInset: DesktopWindowFrame.trailingInset,
      ),
      _HomePluginsSelection() => PluginsPage(
        headerGestureExclusionKey: editPanelHeaderKey,
        headerTrailingInset: DesktopWindowFrame.trailingInset,
      ),
      _HomeSettingsSelection() => DesktopSettingsPage(
        headerGestureExclusionKey: editPanelHeaderKey,
        headerTrailingInset: DesktopWindowFrame.trailingInset,
      ),
      _HomeUsageSelection() => UsagePage(
        headerGestureExclusionKey: editPanelHeaderKey,
        headerTrailingInset: DesktopWindowFrame.trailingInset,
      ),
      _HomeExpertTeamSelection() => AgentExpertTeamPage(
        headerGestureExclusionKey: editPanelHeaderKey,
        headerTrailingInset: DesktopWindowFrame.trailingInset,
        onOpen: (agent) {
          selectContent(_HomeSubAgentSelection(agent));
        },
        onEditPrompt: (agent) {
          selectContent(_HomeSubAgentPromptSelection(agent));
        },
        onCreate: () {
          selectContent(_HomeSubAgentSelection(newSubAgentDraft()));
        },
      ),
      _HomeSubAgentSelection(:final agent) => SubAgentEditPanel(
        agent: agent,
        headerGestureExclusionKey: editPanelHeaderKey,
        headerTrailingInset: DesktopWindowFrame.trailingInset,
        onBack: () {
          selectContent(const _HomeExpertTeamSelection());
        },
        onSaved: handleEntitySaved,
        onHasChangesChanged: (hasChanges) {
          subAgentHasChanges.value = hasChanges;
        },
        onRegisterSave: (save) => activeAgentPanelSave.value = save,
      ),
      _HomeSubAgentPromptSelection(:final agent) => SubAgentPromptEditPanel(
        agent: agent,
        headerGestureExclusionKey: editPanelHeaderKey,
        headerTrailingInset: DesktopWindowFrame.trailingInset,
        onBack: () {
          selectContent(const _HomeExpertTeamSelection());
        },
        onSaved: handleEntitySaved,
        onHasChangesChanged: (hasChanges) {
          subAgentHasChanges.value = hasChanges;
        },
        onRegisterSave: (save) => activeAgentPanelSave.value = save,
      ),
      _HomeSkillListSelection() => SkillSetupPanel(
        headerTrailingInset: DesktopWindowFrame.trailingInset,
        headerGestureExclusionKey: editPanelHeaderKey,
        onCreateInstalledSkill: () {
          selectContent(const _HomeGlobalSkillSelection(null));
        },
        onOpenInstalledSkill: (skill) {
          if (skill.sourceKind != AgentSkillSourceKind.novelLocal) {
            return;
          }
          selectContent(_HomeGlobalSkillSelection(skill));
        },
      ),
      _HomeGlobalSkillSelection(:final skill) => _buildGlobalSkillEditor(
        context: context,
        ref: ref,
        skill: skill,
        headerGestureExclusionKey: editPanelHeaderKey,
        onBack: () {
          selectContent(const _HomeSkillListSelection());
        },
        onSaved: (_) {
          handleEntitySaved();
        },
        onHasChangesChanged: (hasChanges) {
          skillHasChanges.value = hasChanges;
        },
        onRegisterSave: (save) => activeAgentPanelSave.value = save,
        onRegisterHasChanges: (hasChanges) =>
            activeAgentPanelHasChanges.value = hasChanges,
        onRegisterIsBlankCreateDraft: (isBlank) =>
            activeAgentPanelIsBlankCreateDraft.value = isBlank,
      ),
      _HomePluginPageSelection(:final view) => PluginPageRegion(
        key: ValueKey('plugin-page:${view.pluginId}/${view.id}'),
        view: view,
        headerTrailingInset: DesktopWindowFrame.trailingInset,
        onOpenView: (target) {
          selectContent(_HomePluginPageSelection(target));
        },
        onUnavailable: () {
          selection.value = const _HomeLibrarySelection(contentKindNovel);
        },
        onRegisterHasChanges: (hasChanges) =>
            pluginPageHasChanges.value = hasChanges,
      ),
      _HomeAssetLibrarySelection() => AssetLibraryView(
        headerGestureExclusionKey: editPanelHeaderKey,
        headerTrailingInset: DesktopWindowFrame.trailingInset,
        onOpenWork: (novelId) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => WorkspaceEditorPage(novelId: novelId),
            ),
          );
        },
      ),
      // 两个库同时挂载、只切换可见的那个：集合作品流不会随切换被释放重查，
      // 切换时不再先闪加载态再出内容；搜索、筛选和滚动位置也各自保留。
      _HomeLibrarySelection(:final contentKind) => IndexedStack(
        index: contentKind == contentKindCanvas
            ? 2
            : contentKind == contentKindScreenplay
            ? 1
            : 0,
        children: [
          buildLibraryPanel(contentKindNovel),
          buildLibraryPanel(contentKindScreenplay),
          buildLibraryPanel(contentKindCanvas),
        ],
      ),
    };

    final appBackgroundActive = ref.watch(appBackgroundActiveProvider);

    return DesktopSaveShortcut(
      onSave: () async {
        await activeAgentPanelSave.value?.call();
      },
      child: Scaffold(
        backgroundColor: appScaffoldBackgroundColor(
          colors,
          appBackgroundActive,
        ),
        body: DesktopWindowFrame(
          titleBarGestureExclusionKeys: [
            if (contentSelection case _HomeLibrarySelection(:final contentKind))
              greetingHeaderKeys[contentKind]!,
            editPanelHeaderKey,
            remoteChipKey,
          ],
          child: Row(
            children: [
              _buildSidebar(
                context,
                ref,
                contentSelection,
                selectContent,
                homeGuideKeys: homeGuideKeys,
                remoteChipKey: remoteChipKey,
              ),
              Container(
                width: RevericSizes.dividerThickness,
                color: colors.border,
              ),
              Expanded(
                child: SettingsLeaveScope(
                  controller: settingsLeave,
                  child: mainContent,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<bool> _showDeleteConfirm(BuildContext context, Novel novel) {
    return showConfirmDialog(
      context,
      title: context.t(LocaleKeys.commonDelete),
      message: context.t(
        LocaleKeys.libraryDeleteNovelConfirm,
        namedArgs: {'title': novel.title},
      ),
      confirmLabel: context.t(LocaleKeys.commonDelete),
      variant: ConfirmDialogVariant.error,
    );
  }

  Widget _buildSidebar(
    BuildContext context,
    WidgetRef ref,
    _HomeContentSelection selection,
    ValueSetter<_HomeContentSelection> onContentSelected, {
    required ({
      GlobalKey novel,
      GlobalKey screenplay,
      GlobalKey canvas,
      GlobalKey models,
      GlobalKey skills,
      GlobalKey subagents,
      GlobalKey plugins,
      GlobalKey usage,
    })
    homeGuideKeys,
    required GlobalKey remoteChipKey,
  }) {
    final colors = RevericTheme.colorsOf(context);
    final libraryKind = selection is _HomeLibrarySelection
        ? selection.contentKind
        : null;
    final expertTeamSelected =
        selection is _HomeExpertTeamSelection ||
        selection is _HomeSubAgentSelection ||
        selection is _HomeSubAgentPromptSelection;
    final skillsSelected =
        selection is _HomeSkillListSelection ||
        selection is _HomeGlobalSkillSelection;
    return Container(
      width: RevericSizes.sidebarWidth,
      color: appSidebarBackgroundColor(
        colors,
        ref.watch(appBackgroundActiveProvider),
      ),
      child: Column(
        children: [
          // 有手机连接时在侧栏标题栏右侧显示连接状态，红绿灯在左侧，不会重叠。
          SizedBox(
            height: DesktopWindowFrame.sidebarTopInset,
            child: Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: RevericSpacing.lg),
                child: RemoteTitlebarChip(key: remoteChipKey),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                const SizedBox(height: RevericSpacing.sm),
                _buildLeafNavItem(
                  context,
                  icon: RevericIcons.home,
                  title: context.t(LocaleKeys.homeNavHome),
                  isSelected: selection is _HomeStartSelection,
                  onTap: () {
                    onContentSelected(const _HomeStartSelection());
                  },
                ),
                const SizedBox(height: RevericSpacing.xs),
                _buildSectionGroupHeader(
                  context,
                  title: context.t(LocaleKeys.homeSectionWorks),
                ),
                // 小说和剧本各是一个独立的库，不在同一个作品区里混排。
                _buildLeafNavItem(
                  context,
                  itemKey: homeGuideKeys.novel,
                  icon: RevericIcons.menu_book_rounded,
                  title: context.t(LocaleKeys.libraryContentKindNovel),
                  isSelected: libraryKind == contentKindNovel,
                  onTap: () {
                    onContentSelected(
                      const _HomeLibrarySelection(contentKindNovel),
                    );
                  },
                ),
                _buildLeafNavItem(
                  context,
                  itemKey: homeGuideKeys.screenplay,
                  icon: RevericIcons.movie_outlined,
                  title: context.t(LocaleKeys.libraryContentKindScreenplay),
                  isSelected: libraryKind == contentKindScreenplay,
                  onTap: () {
                    onContentSelected(
                      const _HomeLibrarySelection(contentKindScreenplay),
                    );
                  },
                ),
                _buildLeafNavItem(
                  context,
                  itemKey: homeGuideKeys.canvas,
                  icon: RevericIcons.flow_arrow,
                  title: context.t(LocaleKeys.libraryContentKindCanvas),
                  isSelected: libraryKind == contentKindCanvas,
                  onTap: () => onContentSelected(
                    const _HomeLibrarySelection(contentKindCanvas),
                  ),
                ),
                _buildLeafNavItem(
                  context,
                  icon: RevericIcons.folder_outlined,
                  title: context.t(LocaleKeys.homeNavAssets),
                  isSelected: selection is _HomeAssetLibrarySelection,
                  onTap: () =>
                      onContentSelected(const _HomeAssetLibrarySelection()),
                ),
                const SizedBox(height: RevericSpacing.md),
                // Section 2: 模型
                _buildSectionGroupHeader(
                  context,
                  title: context.t(LocaleKeys.homeSectionModel),
                ),
                _buildLeafNavItem(
                  context,
                  itemKey: homeGuideKeys.models,
                  icon: RevericIcons.hub_outlined,
                  title: context.t(LocaleKeys.providerTitle),
                  isSelected: selection is _HomeAiProvidersSelection,
                  onTap: () {
                    onContentSelected(const _HomeAiProvidersSelection());
                  },
                ),
                _buildLeafNavItem(
                  context,
                  itemKey: homeGuideKeys.usage,
                  icon: RevericIcons.bar_chart_outlined,
                  title: context.t(LocaleKeys.homeUsage),
                  isSelected: selection is _HomeUsageSelection,
                  onTap: () => onContentSelected(const _HomeUsageSelection()),
                ),
                const SizedBox(height: RevericSpacing.md),
                // Section 3: 智能体
                _buildSectionGroupHeader(
                  context,
                  title: context.t(LocaleKeys.homeSectionAgent),
                ),
                _buildLeafNavItem(
                  context,
                  icon: RevericIcons.smart_toy_outlined,
                  title: context.t(LocaleKeys.settingsAiAgents),
                  isSelected: selection is _HomeAiAssistantSelection,
                  onTap: () {
                    onContentSelected(const _HomeAiAssistantSelection());
                  },
                ),
                _buildLeafNavItem(
                  context,
                  itemKey: homeGuideKeys.skills,
                  icon: RevericIcons.auto_awesome_outlined,
                  title: context.t(LocaleKeys.agentSkillTitle),
                  isSelected: skillsSelected,
                  onTap: () {
                    onContentSelected(const _HomeSkillListSelection());
                  },
                ),
                _buildLeafNavItem(
                  context,
                  itemKey: homeGuideKeys.subagents,
                  icon: RevericIcons.groups_outlined,
                  title: context.t(LocaleKeys.agentStudioExpertTeam),
                  isSelected: expertTeamSelected,
                  onTap: () {
                    onContentSelected(const _HomeExpertTeamSelection());
                  },
                ),
                _buildLeafNavItem(
                  context,
                  icon: RevericIcons.link,
                  title: context.t(LocaleKeys.settingsMcp),
                  isSelected: selection is _HomeMcpSelection,
                  onTap: () {
                    onContentSelected(const _HomeMcpSelection());
                  },
                ),
                // 插件页面：仅在已安装提供视图的插件时展示。
                PluginPageNavigation(
                  builder: (context, views, badgeOf) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: RevericSpacing.md),
                      _buildSectionGroupHeader(
                        context,
                        title: context.t(LocaleKeys.settingsPlugins),
                      ),
                      for (final view in views)
                        _buildLeafNavItem(
                          context,
                          icon: pluginPageIcon,
                          title: view.title.resolve(
                            Localizations.localeOf(context),
                          ),
                          isSelected:
                              selection is _HomePluginPageSelection &&
                              selection.view.pluginId == view.pluginId &&
                              selection.view.id == view.id,
                          trailing: badgeOf(view) == null
                              ? null
                              : PluginPageBadgeIndicator(badge: badgeOf(view)!),
                          onTap: () {
                            onContentSelected(_HomePluginPageSelection(view));
                          },
                        ),
                    ],
                  ),
                ),
                // Section 5: 系统
                const SizedBox(height: RevericSpacing.md),
                _buildSectionGroupHeader(
                  context,
                  title: context.t(LocaleKeys.settingsGroupSystem),
                ),
                _buildLeafNavItem(
                  context,
                  icon: RevericIcons.settings_outlined,
                  title: context.t(LocaleKeys.librarySettings),
                  isSelected: selection is _HomeSettingsSelection,
                  onTap: () {
                    onContentSelected(const _HomeSettingsSelection());
                  },
                ),
                _buildLeafNavItem(
                  context,
                  itemKey: homeGuideKeys.plugins,
                  icon: RevericIcons.layers_outlined,
                  title: context.t(LocaleKeys.settingsPlugins),
                  isSelected: selection is _HomePluginsSelection,
                  onTap: () {
                    onContentSelected(const _HomePluginsSelection());
                  },
                ),
              ],
            ),
          ),
          const DesktopUpdateEntry(),
          Divider(height: 1, thickness: 1, color: colors.border),
          const Padding(
            padding: EdgeInsets.fromLTRB(
              RevericSpacing.x2l,
              RevericSpacing.md,
              RevericSpacing.x2l,
              0,
            ),
            child: CommunityRow(),
          ),
          const UserProfileBar(),
        ],
      ),
    );
  }

  Widget _buildSectionGroupHeader(
    BuildContext context, {
    required String title,
  }) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        RevericSpacing.x2l,
        RevericSpacing.lg,
        RevericSpacing.md,
        RevericSpacing.xxs,
      ),
      child: Text(
        title,
        style: typo.uiTinySemibold.copyWith(
          color: colors.textMuted,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  Widget _buildLeafNavItem(
    BuildContext context, {
    Key? itemKey,
    required String icon,
    required String title,
    bool isSelected = false,
    Widget? trailing,
    required VoidCallback onTap,
  }) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Padding(
      key: itemKey,
      padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.sm),
      child: Material(
        color: isSelected ? colors.selected : Colors.transparent,
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        child: InkWell(
          onTap: onTap,
          hoverColor: colors.hover,
          borderRadius: BorderRadius.circular(RevericRadius.medium),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: RevericSpacing.lg,
              vertical: RevericSpacing.md,
            ),
            child: Row(
              children: [
                RevericIcon(
                  icon,
                  size: 16,
                  color: isSelected ? colors.accent : colors.textMuted,
                ),
                const SizedBox(width: RevericSpacing.sm),
                Expanded(
                  child: Text(
                    title,
                    style: (isSelected ? typo.uiSemibold : typo.ui).copyWith(
                      color: isSelected
                          ? colors.textPrimary
                          : colors.textSecondary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: RevericSpacing.xs),
                  trailing,
                  const SizedBox(width: RevericSpacing.xs),
                ],
                RevericIcon(
                  RevericIcons.keyboard_arrow_right,
                  size: 18,
                  color: isSelected ? colors.accent : colors.textSubtle,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> createDemoNovelWithNavigation(
    BuildContext context,
    WidgetRef ref, {
    BuildContext? feedbackContext,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final errorContext = feedbackContext ?? context;
    final errorMessenger = ScaffoldMessenger.of(errorContext);
    final navigator = Navigator.of(context);
    try {
      final database = ref.read(appDatabaseProvider);
      final novelId = await createDemoNovel(database);
      if (!context.mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(context.t(LocaleKeys.libraryCreateDemoNovelSuccess)),
        ),
      );
      navigator.push(
        MaterialPageRoute(
          builder: (_) => WorkspaceEditorPage(novelId: novelId),
        ),
      );
    } catch (error) {
      if (!errorContext.mounted) {
        return;
      }
      errorMessenger.showSnackBar(
        SnackBar(
          content: Text(context.t(LocaleKeys.libraryCreateDemoNovelFailed)),
        ),
      );
    }
  }
}
