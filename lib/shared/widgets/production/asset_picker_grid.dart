// 职责: 按当前来源和类型分页监听素材，滚动接近底部时加载下一批。
// 关联文件:
//   lib/shared/widgets/production/asset_picker.dart
//   lib/shared/services/production/asset_queries.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/assets.json
//   assets/translations/zh-CN/assets.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/performance.md

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../models/production/library_asset.dart';
import '../../models/work_ref.dart';
import '../../providers/production_media.dart';
import '../../theme/theme.dart';

final _log = AppLogger.forModule('Production');

class AssetPickerGrid extends HookConsumerWidget {
  const AssetPickerGrid({
    required super.key,
    required this.source,
    required this.filter,
    required this.adaptiveColumns,
    required this.itemBuilder,
  });

  final SourceRef source;
  final AssetQueryFilter filter;
  final bool adaptiveColumns;
  final Widget Function(LibraryAsset asset) itemBuilder;

  static const _pageSize = 60;
  static const _cardHeight = 164.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queries = ref.watch(assetQueriesProvider(source));
    final limit = useState(_pageSize);
    final size = limit.value;
    // 多取一条判断是否还有下一页，订阅切换期间保留原网格和滚动位置。
    final assets = useStream(
      useMemoized(() => queries.watchPage(source, filter, limit: size + 1), [
        queries,
        source,
        filter,
        size,
      ]),
    );
    final lastRows = useRef<List<LibraryAsset>?>(null);
    if (assets.hasData) {
      lastRows.value = assets.data;
    }
    useEffect(() {
      if (assets.hasError) {
        _log.error(
          'asset picker page failed limit=$size',
          error: assets.error,
          stackTrace: assets.stackTrace,
        );
      }
      return null;
    }, [assets.error, size]);
    final rows = lastRows.value;
    if (rows == null) {
      return assets.hasError
          ? Center(child: Text(context.t(LocaleKeys.productionAssetLoadFailed)))
          : const Center(child: CircularProgressIndicator());
    }
    if (rows.isEmpty) {
      return Center(
        child: Text(
          context.t(LocaleKeys.mediaEmpty),
          style: RevericTheme.typographyOf(
            context,
          ).ui.copyWith(color: RevericTheme.colorsOf(context).textMuted),
        ),
      );
    }
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.depth == 0 &&
            rows.length > limit.value &&
            notification.metrics.extentAfter < _cardHeight * 2) {
          limit.value += _pageSize;
        }
        return false;
      },
      child: GridView.builder(
        gridDelegate: adaptiveColumns
            ? const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 160,
                mainAxisExtent: _cardHeight,
                mainAxisSpacing: RevericSpacing.md,
                crossAxisSpacing: RevericSpacing.md,
              )
            : const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 5,
                mainAxisExtent: _cardHeight,
                mainAxisSpacing: RevericSpacing.md,
                crossAxisSpacing: RevericSpacing.md,
              ),
        itemCount: rows.length.clamp(0, size),
        itemBuilder: (_, index) => itemBuilder(rows[index]),
      ),
    );
  }
}
