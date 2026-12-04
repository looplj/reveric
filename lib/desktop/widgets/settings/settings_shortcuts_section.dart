// 职责: 桌面端设置页 — 承载 AI 快捷方式列表、编辑面板与未保存离开守卫。
// 关联文件:
//   lib/desktop/widgets/settings/settings_dialog.dart
//   lib/desktop/pages/home_management_lists.dart
//   lib/desktop/widgets/agent_management/ai_shortcut_action_edit_panel.dart
//   lib/shared/widgets/settings/leave_guard.dart
//   lib/shared/widgets/unsaved_changes_dialog.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/editor.json
//   assets/translations/zh-CN/editor.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/directory-structure.md
part of 'settings_dialog.dart';

class _ShortcutsSettingsSection extends HookConsumerWidget {
  const _ShortcutsSettingsSection();

  AiShortcutActionDefinition _newDraft() {
    return AiShortcutActionDefinition(
      id: '__new__${DateTime.now().microsecondsSinceEpoch}',
      name: '',
      prompt: '',
      locations: const <AiShortcutActionLocation>[],
      sortOrder: 0,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final editing = useState<AiShortcutActionDefinition?>(null);
    final hasChanges = useRef(false);
    final saveAction = useRef<Future<bool> Function()?>(null);
    final leave = SettingsLeaveScope.maybeOf(context);

    Future<bool> confirmDiscardOrSave() async {
      if (editing.value == null || !hasChanges.value) {
        return true;
      }
      final decision = await showUnsavedChangesDialog(
        context: context,
        titleKey: LocaleKeys.editorUnsavedChangesTitle,
        messageKey: LocaleKeys.editorUnsavedChangesMessage,
      );
      switch (decision) {
        case null:
          return false;
        case UnsavedChangesDecision.discard:
          hasChanges.value = false;
          return true;
        case UnsavedChangesDecision.save:
          final save = saveAction.value;
          final saved = save != null && await save();
          if (!saved) {
            return false;
          }
          hasChanges.value = false;
          return true;
      }
    }

    final confirmRef = useRef(confirmDiscardOrSave);
    confirmRef.value = confirmDiscardOrSave;

    useEffect(() {
      if (leave == null) {
        return null;
      }
      Future<bool> guard() => confirmRef.value();
      leave.register(guard);
      return () => leave.unregister(guard);
    }, [leave]);

    Future<void> closeEditor() async {
      if (!await confirmDiscardOrSave() || !context.mounted) {
        return;
      }
      editing.value = null;
    }

    void handleSaved() {
      hasChanges.value = false;
      editing.value = null;
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.t(LocaleKeys.commonSaved))),
        );
      }
    }

    final current = editing.value;
    if (current == null) {
      return ShortcutActionGridContent(
        onOpen: (action) {
          hasChanges.value = false;
          editing.value = action;
        },
        onCreate: () {
          hasChanges.value = false;
          editing.value = _newDraft();
        },
      );
    }

    return DesktopSaveShortcut(
      onSave: () async {
        await saveAction.value?.call();
      },
      child: AiShortcutActionEditPanel(
        action: current,
        onBack: closeEditor,
        onSaved: handleSaved,
        onHasChangesChanged: (dirty) {
          hasChanges.value = dirty;
        },
        onRegisterSave: (save) {
          saveAction.value = save;
        },
      ),
    );
  }
}
