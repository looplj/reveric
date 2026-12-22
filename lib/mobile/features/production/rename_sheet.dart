// 职责: 在移动弹层中校验并提交独立画布的作品名称。
// 关联文件:
//   lib/mobile/features/production/workspace_header.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/library.json
//   assets/translations/zh-CN/library.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/form.md
//   .agents/rules/state-management.md

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/form/form.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/models/novel_form_fields.dart';
import '../../../shared/models/optional.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/services/novel_write.dart'
    show NovelTitleConflictException;
import '../../../shared/theme/theme.dart';
import '../../widgets/sheet.dart';

final _log = AppLogger.forModule('Production');

class MobileCanvasRenameSheet extends HookConsumerWidget {
  const MobileCanvasRenameSheet({
    super.key,
    required this.work,
    required this.title,
  });

  final WorkRef work;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const field = NovelFormField.title;
    final form = useForm<NovelFormField>(initialValues: {field: title});
    final saving = useState(false);

    Future<void> save() async {
      if (saving.value || !form.validate()) {
        return;
      }
      final next = form.getValue<String>(field)!.trim();
      if (next == title) {
        Navigator.of(context).pop();
        return;
      }
      saving.value = true;
      try {
        await ref
            .read(novelCommandsProvider(work.source))
            .updateNovel(work: work, title: Optional.present(next));
        if (context.mounted) {
          Navigator.of(context).pop();
        }
      } on NovelTitleConflictException catch (error) {
        if (context.mounted) {
          form.setError(
            field,
            context.t(
              LocaleKeys.libraryDuplicateName,
              namedArgs: {'name': error.title},
            ),
          );
        }
      } catch (error, stackTrace) {
        _log.error(
          '[DB][novels][UPDATE] rename failed id=${work.workId}',
          error: error,
          stackTrace: stackTrace,
        );
        if (context.mounted) {
          form.setError(field, context.t(LocaleKeys.commonSaveFailed));
        }
      } finally {
        if (context.mounted) {
          saving.value = false;
        }
      }
    }

    return PopScope(
      canPop: !saving.value,
      child: MobileSheetScaffold(
        header: MobileSheetHeader.closable(
          title: context.t(LocaleKeys.commonRename),
          onClose: saving.value ? null : () => Navigator.of(context).pop(),
          actions: [
            RevericButton.text(
              label: context.t(LocaleKeys.commonSave),
              loading: saving.value,
              onPressed: save,
            ),
          ],
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(RevericSpacing.lg),
          child: HookedForm<NovelFormField>(
            form: form,
            child: HookedTextFormField<NovelFormField>(
              fieldHook: field,
              label: context.t(LocaleKeys.libraryWorkName),
              autofocus: true,
              enabled: !saving.value,
              validator: (value) => value == null || value.trim().isEmpty
                  ? context.t(LocaleKeys.commonRequired)
                  : null,
              onChanged: (_) {
                if (form.getFieldForcedError(field) != null) {
                  form.clearForcedErrors();
                }
              },
              onFieldSubmitted: (_) => save(),
            ),
          ),
        ),
      ),
    );
  }
}
