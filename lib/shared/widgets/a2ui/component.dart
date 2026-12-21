// 职责: 为 Reveric 组件目录和 builder 统一使用官方 Flutter 渲染器的节点与属性类型。
// 关联文件:
//   lib/shared/widgets/a2ui/catalog.dart
//   lib/shared/widgets/a2ui/session.dart
//   lib/shared/widgets/a2ui/surface_view.dart

import 'package:a2ui_core/a2ui_core.dart';
import 'package:a2ui_flutter/a2ui_flutter.dart';

typedef A2uiNode = ComponentNode<ComponentImplementation>;
typedef A2uiChildBuilder = ChildWidgetBuilder;
typedef A2uiComponentBuilder = ComponentWidgetBuilder;
typedef A2uiCatalog = CatalogImplementation;
typedef A2uiComponent = ComponentImplementation;
typedef A2uiProps = ComponentProps;
