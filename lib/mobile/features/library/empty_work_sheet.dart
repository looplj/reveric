// 职责: 在指定书架创建空作品，创建失败时保留输入的名称。
// 关联文件:
//   lib/mobile/pages/library_page.dart
//   lib/mobile/widgets/sheet.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/library.json
//   assets/translations/zh-CN/library.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/form.json
//   assets/translations/zh-CN/form.json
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
import '../../../shared/models/content_kind.dart';
import '../../../shared/models/novel_form_fields.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/providers/async_read.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/providers/workspace_capabilities.dart';
import '../../../shared/services/novel_write.dart'
    show NovelTitleConflictException;
import '../../../shared/theme/theme.dart';
import '../../widgets/sheet.dart';

final _log = AppLogger.forModule('EmptyWorkSheet');

class EmptyWorkSheet extends HookConsumerWidget {
  const EmptyWorkSheet({
    super.key,
    required this.source,
    required this.contentKind,
  });

  final SourceRef source;
  final String contentKind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final form = useForm<NovelFormField>(
      initialValues: {NovelFormField.title: ''},
    );
    final busy = useState(false);
    final access = ref.watch(shelfCapabilitiesProvider(source));
    final enabled = access.canCreate && access.online && !busy.value;
    Future<void> submit() async {
      if (!enabled || busy.value || !form.validate()) {
        return;
      }
      final title = form.getValue<String>(NovelFormField.title)!.trim();
      busy.value = true;
      try {
        final id = await ProviderScope.containerOf(context, listen: false)
            .withProvider(
              novelCommandsProvider(source),
              (commands) => commands.createNovel(
                title: title,
                description: '',
                contentKind: contentKind,
                setNovelOnboardingEligible: false,
              ),
            );
        if (context.mounted) {
          Navigator.of(context).pop((source: source, workId: id));
        }
      } on NovelTitleConflictException {
        if (context.mounted) {
          form.setError(
            NovelFormField.title,
            context.t(
              LocaleKeys.libraryDuplicateName,
              namedArgs: {'name': title},
            ),
          );
        }
      } catch (error, stackTrace) {
        _log.error(
          'Create work failed kind=$contentKind',
          error: error,
          stackTrace: stackTrace,
        );
        if (context.mounted) {
          form.setError(
            NovelFormField.title,
            context.t(LocaleKeys.libraryCreateWorkFailed),
          );
        }
      } finally {
        if (context.mounted) {
          busy.value = false;
        }
      }
    }

    return PopScope(
      canPop: !busy.value,
      child: MobileSheetScaffold(
        header: MobileSheetHeader.closable(
          title: context.t(
            contentKind == contentKindScreenplay
                ? LocaleKeys.libraryCreateScreenplay
                : LocaleKeys.libraryCreateNovel,
          ),
          onClose: busy.value ? null : () => Navigator.of(context).pop(),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(RevericSpacing.x2l),
          child: HookedForm(
            form: form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                HookedTextFormField<NovelFormField>(
                  fieldHook: NovelFormField.title,
                  label: context.t(LocaleKeys.libraryWorkName),
                  autofocus: true,
                  enabled: enabled,
                  validator: (value) => value == null || value.trim().isEmpty
                      ? context.t(LocaleKeys.formRequired)
                      : null,
                  onFieldSubmitted: (_) => submit(),
                ),
                const SizedBox(height: RevericSpacing.lg),
                RevericButton.primary(
                  label: context.t(LocaleKeys.commonCreate),
                  onPressed: enabled ? submit : null,
                  loading: busy.value,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
