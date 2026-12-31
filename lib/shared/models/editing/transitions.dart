// 职责: 定义剪辑与 Compose 共用的转场能力、着色器编号和弹簧默认参数。
// 关联文件:
//   lib/shared/models/editing/visuals.dart
//   lib/shared/models/editing/keyframes.dart
//   lib/shared/services/compose/motion.dart
//   lib/shared/services/compose/prelude.dart
//   shaders/compose/transition.frag

const springMass = 1.0;
const springStiffness = 180.0;
const springDamping = 18.0;

const transitionEffects = {
  'motionBlur',
  'radialBlur',
  'rgbSplit',
  'flash',
  'shake',
};

class TransitionPreset {
  const TransitionPreset({
    this.direction = false,
    this.focus = false,
    this.params = const {},
    this.shaderMode,
  });

  final bool direction;
  final bool focus;
  final Set<String> params;

  /// 与 transition.frag 的 mode_* 对应，和预设排列顺序无关。
  final int? shaderMode;
}

const transitionPresets = <String, TransitionPreset>{
  'fade': TransitionPreset(),
  'push': TransitionPreset(direction: true),
  'whipPan': TransitionPreset(direction: true),
  'wipe': TransitionPreset(direction: true),
  'mask': TransitionPreset(params: {'mask'}),
  'zoom': TransitionPreset(focus: true, params: {'zoom', 'toFocus'}),
  'matchZoom': TransitionPreset(focus: true, params: {'zoom', 'toFocus'}),
  'glitch': TransitionPreset(),
  'lightLeak': TransitionPreset(params: {'color'}),
  'defocus': TransitionPreset(params: {'blur'}),
  'flashWhite': TransitionPreset(),
  'flashBlack': TransitionPreset(),
  'dipColor': TransitionPreset(params: {'color'}),
  'zoomIn': TransitionPreset(focus: true, params: {'zoom'}),
  'zoomOut': TransitionPreset(focus: true, params: {'zoom', 'toFocus'}),
  'spin': TransitionPreset(direction: true, focus: true, shaderMode: 0),
  'radialBlur': TransitionPreset(focus: true),
  'impact': TransitionPreset(),
  'lumaDissolve': TransitionPreset(shaderMode: 9),
  'rgbSplit': TransitionPreset(),
  'tunnel': TransitionPreset(direction: true, focus: true, shaderMode: 1),
  'swirl': TransitionPreset(direction: true, focus: true, shaderMode: 2),
  'ripple': TransitionPreset(focus: true, shaderMode: 3),
  'stretch': TransitionPreset(direction: true, focus: true, shaderMode: 4),
  'cube': TransitionPreset(direction: true, shaderMode: 5),
  'flip': TransitionPreset(direction: true, shaderMode: 6),
  'split': TransitionPreset(direction: true, shaderMode: 7),
  'iris': TransitionPreset(focus: true, shaderMode: 10),
  'filmBurn': TransitionPreset(direction: true, shaderMode: 11),
  'shutter': TransitionPreset(direction: true, focus: true, shaderMode: 8),
  'inkSpread': TransitionPreset(focus: true, shaderMode: 12),
  'paperTear': TransitionPreset(direction: true, shaderMode: 13),
  'brushReveal': TransitionPreset(direction: true, shaderMode: 14),
  'particleDissolve': TransitionPreset(direction: true, shaderMode: 15),
};
