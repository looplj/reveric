// 职责: 展示音频生成节点的采用结果（可就地播放）、提示词。
// 关联文件:
//   lib/shared/widgets/production/node_card.dart
//   lib/shared/widgets/production/board_source.dart
import 'package:material_ui/material_ui.dart';
import '../../database/novel_content_database.dart';
import '../../models/storyboard/prompt.dart';
import '../../theme/theme.dart';
import 'board_source.dart';
import 'node_card.dart';

class ProductionAudioNode extends StatelessWidget {
  const ProductionAudioNode({
    super.key,
    required this.source,
    required this.node,
    required this.clip,
    required this.selected,
  });
  final ProductionBoardSource source;
  final CanvasNode node;
  final ProductionClipRow? clip;
  final bool selected;
  @override
  Widget build(BuildContext context) => ProductionAdoptedFrame(
    source: source,
    node: node,
    assetId: clip?.adoptedAssetId,
    emptyIcon: RevericIcons.waveform,
    hint: StoryboardPrompt.parse(clip?.prompt ?? '').plainText,
    well: true,
    borderRadius: 0,
    playing: selected,
  );
}
