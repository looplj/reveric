// 职责: 为制作界面提供本地化输入用途、统一错误提示与媒体选择。
// 关联文件:
//   lib/desktop/features/production/composer.dart
//   lib/desktop/features/production/storage_dialog.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json
import 'dart:io';
import 'package:cross_file/cross_file.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import '../../../shared/database/app_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/models/novel_workspace.dart';
import '../../../shared/models/video/request.dart';
import '../../../shared/services/ai/media/nodes.dart' show productionNodePath;
import '../../../shared/models/audio/exception.dart';
import '../../../shared/models/production/media.dart';
import '../../../shared/models/video/task_result.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/components/reveric_dialog.dart';
import '../asset/media_preview.dart';
import 'asset_picker.dart';
import 'certification.dart';
import 'storage_dialog.dart';
import '../../../shared/services/ai/assets/client.dart'
    show ProviderAssetException;
import '../../../shared/services/storyboard/service.dart';
import '../../../shared/services/working_overlay.dart';

final _log = AppLogger.forModule('Production');

/// 保存错误只按已知原因给出操作建议；原始异常和路径留在调用方日志中。
String productionDraftSaveErrorKey(Object error) => switch (error) {
  StoryboardException(code: 'invalid_config', field: 'model') =>
    LocaleKeys.productionDraftSaveModel,
  StoryboardException(code: 'invalid_config', field: 'ratio') =>
    LocaleKeys.productionDraftSaveRatio,
  StoryboardException(code: 'invalid_config', field: 'resolution') =>
    LocaleKeys.productionDraftSaveResolution,
  StoryboardException(code: 'invalid_config', field: 'duration') =>
    LocaleKeys.productionDraftSaveDuration,
  StoryboardException(code: 'invalid_config', field: 'reference_mode') =>
    LocaleKeys.productionDraftSaveMode,
  StoryboardException(code: 'invalid_config', field: 'duplicate') ||
  FormatException(
    message: 'Duplicate production input',
  ) => LocaleKeys.productionDraftSaveDuplicate,
  StoryboardException(code: 'invalid_config' || 'cross_episode_move') =>
    LocaleKeys.productionDraftSaveConfig,
  StoryboardException(code: 'invalid_reference', field: 'cycle') =>
    LocaleKeys.productionDraftSaveCycle,
  StoryboardException(code: 'invalid_reference', field: 'image_only') =>
    LocaleKeys.productionDraftSaveImageOnly,
  StoryboardException(code: 'invalid_reference') ||
  FormatException(
    message: 'Production input identity is required',
  ) => LocaleKeys.productionDraftSaveReference,
  StoryboardException(code: 'invalid_asset' || 'media_missing') =>
    LocaleKeys.productionDraftSaveAsset,
  StoryboardException(code: 'source_missing') =>
    LocaleKeys.productionDraftSaveSource,
  StoryboardException(code: 'audio_reference_format') ||
  AudioException(
    code: 'audio_reference_format',
  ) => LocaleKeys.productionDraftSaveAudioFormat,
  AudioException(code: 'invalid_config') =>
    LocaleKeys.productionDraftSaveAudioModel,
  AudioException(code: 'audio_reference_count') =>
    LocaleKeys.productionDraftSaveAudioCount,
  AudioException(code: 'audio_reference_mixed') =>
    LocaleKeys.productionAudioReferenceMixed,
  FormatException(message: 'Voice requires a character image input') =>
    LocaleKeys.productionDraftSaveVoice,
  FormatException(
    message: 'Invalid ref tag; use a self-closing ref with input_id, and label.' ||
        'Invalid or duplicate ref attribute.' ||
        'A ref requires exactly one input_id, and label.',
  ) =>
    LocaleKeys.productionDraftSavePrompt,
  WorkingOverlayConflictException() => LocaleKeys.productionDraftSaveConflict,
  FileSystemException() => LocaleKeys.productionDraftSaveFile,
  SqliteException(resultCode: SqlError.SQLITE_FULL) =>
    LocaleKeys.productionDraftSaveStorageFull,
  SqliteException(resultCode: SqlError.SQLITE_BUSY || SqlError.SQLITE_LOCKED) =>
    LocaleKeys.productionDraftSaveStorageBusy,
  SqliteException(
    resultCode: SqlError.SQLITE_READONLY || SqlError.SQLITE_PERM,
  ) =>
    LocaleKeys.productionDraftSaveStorageReadOnly,
  SqliteException() => LocaleKeys.productionDraftSaveStorage,
  _ => LocaleKeys.productionDraftSaveUnknown,
};

/// 图片任务上游已受理、结果没取回时的提示与重试文案：有地址时重新下载，
/// 只有任务 ID 时重新获取；其他错误码返回 null。
({String error, String action})? productionImageRefetch(String? errorCode) =>
    switch (errorCode) {
      'download_failed' => (
        error: LocaleKeys.productionImageDownloadFailed,
        action: LocaleKeys.productionRetryDownload,
      ),
      'local_wait_cancelled' => (
        error: LocaleKeys.productionImageWaitCancelled,
        action: LocaleKeys.productionRetryFetch,
      ),
      'result_fetch_failed' => (
        error: LocaleKeys.productionImageFetchFailed,
        action: LocaleKeys.productionRetryFetch,
      ),
      _ => null,
    };

/// 视频任务暂停或待取回结果时的状态标签、原因说明与动作按钮。
typedef ProductionVideoRecovery = ({
  String statusKey,
  String errorKey,
  String actionKey,
  bool inlineAction,
});

ProductionVideoRecovery? productionVideoRecovery({
  required String status,
  String? errorCode,
  bool hasRemoteTask = false,
  bool hasLocalFile = false,
}) {
  if (status == 'saving' && errorCode != null) {
    return (
      statusKey: errorCode == 'download_failed'
          ? 'screenplay.production.task.download_failed'
          : LocaleKeys.productionResultSaveFailed,
      errorKey: errorCode == 'download_failed'
          ? LocaleKeys.productionVideoDownloadFailed
          : LocaleKeys.productionVideoSaveFailed,
      actionKey: errorCode == 'download_failed'
          ? LocaleKeys.productionRetryDownload
          : LocaleKeys.productionRetrySave,
      inlineAction: true,
    );
  }
  if (status == 'reconciliation_required') {
    return (
      statusKey: 'screenplay.production.task.reconciliation_required',
      errorKey: LocaleKeys.productionVideoReconciliation,
      actionKey: LocaleKeys.productionRetryFetch,
      inlineAction: false,
    );
  }
  if (status != 'action_required') {
    return null;
  }
  return switch (errorCode) {
    'local_wait_cancelled' => (
      statusKey: 'screenplay.production.task.local_wait_cancelled',
      errorKey: LocaleKeys.productionImageWaitCancelled,
      actionKey: LocaleKeys.productionRetryFetch,
      inlineAction: true,
    ),
    'asset_registration_failed' => (
      statusKey: LocaleKeys.productionResultSaveFailed,
      errorKey: LocaleKeys.productionVideoSaveFailed,
      actionKey: LocaleKeys.productionRetrySave,
      inlineAction: true,
    ),
    'provider_configuration_changed' => (
      statusKey: LocaleKeys.productionTaskConfigChanged,
      errorKey: LocaleKeys.productionVideoConfigChanged,
      actionKey: LocaleKeys.productionRetryFetch,
      inlineAction: false,
    ),
    'provider_configuration_changed_before_submission' => (
      statusKey: LocaleKeys.productionTaskConfigChanged,
      errorKey: LocaleKeys.productionVideoConfigChangedBeforeSubmit,
      actionKey: LocaleKeys.commonRetry,
      inlineAction: false,
    ),
    'authentication' || 'configuration_required' => (
      statusKey: LocaleKeys.productionTaskProviderUnavailable,
      errorKey: LocaleKeys.productionVideoProviderPaused,
      actionKey: LocaleKeys.productionRetryFetch,
      inlineAction: false,
    ),
    _ when hasLocalFile => (
      statusKey: LocaleKeys.productionResultSaveFailed,
      errorKey: LocaleKeys.productionVideoSaveFailed,
      actionKey: LocaleKeys.productionRetrySave,
      inlineAction: true,
    ),
    _ when hasRemoteTask => (
      statusKey: 'screenplay.production.task.result_fetch_failed',
      errorKey: LocaleKeys.productionVideoFetchPaused,
      actionKey: LocaleKeys.productionRetryFetch,
      inlineAction: false,
    ),
    _ => null,
  };
}

/// 画布上的指针拖拽手势：排除触摸板，双指滑动始终交给画布平移。
const productionPointerDragDevices = {
  PointerDeviceKind.mouse,
  PointerDeviceKind.touch,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
};

String productionRole(
  BuildContext context,
  VideoInputRole role, {
  VideoMode? mode,
  int? middleFrameIndex,
}) => role == VideoInputRole.middle_frame && middleFrameIndex != null
    ? context.t(
        mode == VideoMode.reference
            ? LocaleKeys.productionMiddleFrameReferenceNumber
            : LocaleKeys.productionMiddleFrameNumber,
        namedArgs: {'n': '$middleFrameIndex'},
      )
    : context.t(switch (role) {
        VideoInputRole.first_frame when mode == VideoMode.reference =>
          LocaleKeys.productionFirstFrameReference,
        VideoInputRole.last_frame when mode == VideoMode.reference =>
          LocaleKeys.productionLastFrameReference,
        VideoInputRole.first_frame => LocaleKeys.productionFirstFrame,
        VideoInputRole.last_frame => LocaleKeys.productionLastFrame,
        VideoInputRole.middle_frame when mode == VideoMode.reference =>
          LocaleKeys.productionMiddleFrameReference,
        VideoInputRole.middle_frame => LocaleKeys.productionMiddleFrame,
        VideoInputRole.reference_image => LocaleKeys.productionReferenceImage,
        VideoInputRole.reference_video => LocaleKeys.productionReferenceVideo,
        VideoInputRole.reference_audio => LocaleKeys.productionReferenceAudio,
      });
Future<void> productionRun(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (error, stack) {
    if (error is! VideoException && error is! AudioException) {
      _log.error('UI operation failed', error: error, stackTrace: stack);
    }
    if (context.mounted &&
        error is VideoException &&
        error.field == 'reference_storage') {
      // 生成前已拦截过；提交途中才发现未配置时同样就地配置，配置后在结果里重试。
      await showReferenceStorageDialog(context);
      return;
    }
    final providerMessage = switch (error) {
      VideoException(:final providerMessage) ||
      AudioException(:final providerMessage) => providerMessage,
      _ => null,
    };
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            providerMessage ??
                context.t(switch (error) {
                  VideoException(messageKey: final key?) ||
                  AudioException(messageKey: final key?) => key,
                  VideoException(field: 'voice_mode') =>
                    LocaleKeys.productionVoiceMode,
                  VideoException(field: 'draft_expired') =>
                    LocaleKeys.productionDraftExpiredHint,
                  VideoException(field: 'draft_active_task') =>
                    LocaleKeys.productionDraftPendingHint,
                  VideoException(field: 'draft') =>
                    LocaleKeys.productionDraftUnavailable,
                  AudioException(code: 'audio_voice_required') =>
                    LocaleKeys.productionSpeechVoiceRequired,
                  AudioException(code: 'audio_output_unavailable') =>
                    LocaleKeys.productionAudioOutputUnavailable,
                  AudioException(code: 'audio_prompt_length') =>
                    LocaleKeys.productionAudioPromptLength,
                  AudioException(code: 'audio_reference_mixed') =>
                    LocaleKeys.productionAudioReferenceMixed,
                  AudioException(code: 'audio_reference_count') =>
                    LocaleKeys.productionAudioReferenceCount,
                  AudioException(code: 'audio_reference_size') =>
                    LocaleKeys.productionAudioReferenceSize,
                  AudioException(code: 'audio_reference_duration') =>
                    LocaleKeys.productionAudioReferenceDuration,
                  StoryboardException(code: 'audio_reference_format') ||
                  AudioException(
                    code: 'audio_reference_format',
                  ) => LocaleKeys.productionAudioReferenceFormat,
                  StoryboardException(code: 'style_missing') =>
                    LocaleKeys.productionStyleMissing,
                  StoryboardException(code: 'media_missing') =>
                    LocaleKeys.productionFileMissing,
                  MediaException(reason: MediaFailure.no_audio) =>
                    LocaleKeys.productionVideoNoAudio,
                  ProviderAssetException(:final code) =>
                    productionCertifyErrorKey(code),
                  _ => LocaleKeys.productionFailed,
                }),
          ),
        ),
      );
    }
  }
}

Future<AssetRow?> pickProductionAsset(
  BuildContext context,
  ProductionCanvasService service, {
  Set<String> types = const {'image', 'video', 'audio'},
  String? confirmLabel,
  Future<void> Function(AssetRow)? addToCanvas,
}) => showRevericDialog<AssetRow>(
  context: context,
  builder: (_) => ProductionAssetPicker(
    service: service,
    types: types,
    confirmLabel: confirmLabel,
    addToCanvas: addToCanvas,
  ),
);

/// 监听资产行；不存在或已删除时为 null。
AssetRow? useProductionAsset(
  ProductionCanvasService service,
  String? assetId,
) => useStream(
  useMemoized(
    () => assetId == null
        ? Stream<AssetRow?>.value(null)
        : service.library.database.assetDao.watchAsset(assetId),
    [service, assetId],
  ),
).data;

typedef AddProductionFrame =
    Future<void> Function(
      AiContextReference reference,
      String caption,
      XFile image,
    );

/// 同一份素材可以被多个节点复用，引用始终绑定打开预览的节点。
class ProductionFrameChatScope extends InheritedWidget {
  const ProductionFrameChatScope({
    super.key,
    required this.episodeId,
    required this.onAdd,
    required super.child,
  });

  final String episodeId;
  final AddProductionFrame onAdd;

  static AddVideoFrameToChat? forNode(
    BuildContext context,
    ProductionCanvasService service,
    String? nodeId,
  ) {
    final scope = context
        .getInheritedWidgetOfExactType<ProductionFrameChatScope>();
    if (scope == null || nodeId == null) {
      return null;
    }
    return (caption, image) async {
      final title = (await service.nodeTitle(nodeId))?.trim();
      if (!context.mounted) {
        throw StateError('Video preview source is no longer available');
      }
      await scope.onAdd(
        AiContextReference(
          section: NovelWorkspaceSection.storyboard,
          itemId: nodeId,
          label: title == null || title.isEmpty ? nodeId : title,
          path: productionNodePath(scope.episodeId, nodeId),
        ),
        caption,
        image,
      );
    };
  }

  @override
  bool updateShouldNotify(ProductionFrameChatScope oldWidget) =>
      episodeId != oldWidget.episodeId || onAdd != oldWidget.onAdd;
}

Future<void> previewProductionAsset(
  BuildContext context,
  ProductionCanvasService service,
  String assetId, {
  String? nodeId,
}) async {
  final asset = await service.requireAsset(assetId);
  final file = await service.requireFile(asset.path!, type: asset.type);
  if (context.mounted) {
    final onAddFrameToChat = ProductionFrameChatScope.forNode(
      context,
      service,
      nodeId,
    );
    await showDialog<void>(
      context: context,
      builder: (_) => MediaPreviewDialog.file(
        path: file.path,
        type: file.type,
        name: file.name,
        autoplay: file.type == 'video',
        pathResolver: service.library,
        onAddFrameToChat: onAddFrameToChat,
      ),
    );
  }
}
