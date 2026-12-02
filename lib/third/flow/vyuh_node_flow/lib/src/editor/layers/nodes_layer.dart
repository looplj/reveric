import 'package:material_ui/material_ui.dart';
import 'package:flutter_mobx/flutter_mobx.dart';

import '../../graph/coordinates.dart';
import '../../nodes/node.dart';
import '../../nodes/node_container.dart';
import '../../nodes/node_widget.dart';
import '../../plugins/lod/lod_plugin.dart';
import '../../ports/port_widget.dart';
import '../controller/node_flow_controller.dart';
import '../node_flow_editor.dart';
import '../themes/node_flow_theme.dart';
import '../unbounded_widgets.dart';
import 'nodes_thumbnail_layer.dart';

/// Nodes layer widget that renders all nodes with optimized reactivity.
///
/// This layer handles rendering of all nodes and wires gesture callbacks
/// from the editor to individual [NodeWidget] instances.
///
/// ## Layer Architecture
///
/// The node flow editor uses layer-based rendering to control z-order:
/// - **Background layer**: Renders nodes with [NodeRenderLayer.background]
/// - **Middle layer**: Renders regular nodes with [NodeRenderLayer.middle] (default)
/// - **Foreground layer**: Renders nodes with [NodeRenderLayer.foreground]
///
/// Use the factory constructors to create filtered layers:
/// ```dart
/// NodesLayer.background(controller, nodeBuilder)  // Groups
/// NodesLayer.middle(controller, nodeBuilder)      // Regular nodes
/// NodesLayer.foreground(controller, nodeBuilder)  // Stickies, markers
/// ```
class NodesLayer<T> extends StatefulWidget {
  const NodesLayer({
    super.key,
    required this.controller,
    required this.nodeBuilder,
    this.portBuilder,
    this.layerFilter,
    this.onNodeTap,
    this.onNodeDoubleTap,
    this.onNodeContextMenu,
    this.onNodeMouseEnter,
    this.onNodeMouseLeave,
    this.onPortContextMenu,
    this.portSnapDistance = 8.0,
    this.thumbnailBuilder,
  });

  /// Creates a background nodes layer.
  ///
  /// Renders nodes with [NodeRenderLayer.background] behind all other nodes,
  /// typically used for group containers.
  static NodesLayer<T> background<T>(
    NodeFlowController<T, dynamic> controller,
    Widget Function(BuildContext context, Node<T> node) nodeBuilder, {
    PortBuilder<T>? portBuilder,
    ThumbnailBuilder<T>? thumbnailBuilder,
    void Function(Node<T> node)? onNodeTap,
    void Function(Node<T> node)? onNodeDoubleTap,
    void Function(Node<T> node, ScreenPosition screenPosition)?
    onNodeContextMenu,
    void Function(Node<T> node)? onNodeMouseEnter,
    void Function(Node<T> node)? onNodeMouseLeave,
    void Function(String nodeId, String portId, ScreenPosition screenPosition)?
    onPortContextMenu,
    double portSnapDistance = 8.0,
  }) {
    return NodesLayer<T>(
      controller: controller,
      nodeBuilder: nodeBuilder,
      portBuilder: portBuilder,
      thumbnailBuilder: thumbnailBuilder,
      layerFilter: NodeRenderLayer.background,
      onNodeTap: onNodeTap,
      onNodeDoubleTap: onNodeDoubleTap,
      onNodeContextMenu: onNodeContextMenu,
      onNodeMouseEnter: onNodeMouseEnter,
      onNodeMouseLeave: onNodeMouseLeave,
      onPortContextMenu: onPortContextMenu,
      portSnapDistance: portSnapDistance,
    );
  }

  /// Creates a middle nodes layer.
  ///
  /// Renders nodes with [NodeRenderLayer.middle] at the standard layer,
  /// used for regular nodes.
  static NodesLayer<T> middle<T>(
    NodeFlowController<T, dynamic> controller,
    Widget Function(BuildContext context, Node<T> node) nodeBuilder, {
    PortBuilder<T>? portBuilder,
    ThumbnailBuilder<T>? thumbnailBuilder,
    void Function(Node<T> node)? onNodeTap,
    void Function(Node<T> node)? onNodeDoubleTap,
    void Function(Node<T> node, ScreenPosition screenPosition)?
    onNodeContextMenu,
    void Function(Node<T> node)? onNodeMouseEnter,
    void Function(Node<T> node)? onNodeMouseLeave,
    void Function(String nodeId, String portId, ScreenPosition screenPosition)?
    onPortContextMenu,
    double portSnapDistance = 8.0,
  }) {
    return NodesLayer<T>(
      controller: controller,
      nodeBuilder: nodeBuilder,
      portBuilder: portBuilder,
      thumbnailBuilder: thumbnailBuilder,
      layerFilter: NodeRenderLayer.middle,
      onNodeTap: onNodeTap,
      onNodeDoubleTap: onNodeDoubleTap,
      onNodeContextMenu: onNodeContextMenu,
      onNodeMouseEnter: onNodeMouseEnter,
      onNodeMouseLeave: onNodeMouseLeave,
      onPortContextMenu: onPortContextMenu,
      portSnapDistance: portSnapDistance,
    );
  }

  /// Creates a foreground nodes layer.
  ///
  /// Renders nodes with [NodeRenderLayer.foreground] above all other content,
  /// typically used for sticky notes and markers.
  static NodesLayer<T> foreground<T>(
    NodeFlowController<T, dynamic> controller,
    Widget Function(BuildContext context, Node<T> node) nodeBuilder, {
    PortBuilder<T>? portBuilder,
    ThumbnailBuilder<T>? thumbnailBuilder,
    void Function(Node<T> node)? onNodeTap,
    void Function(Node<T> node)? onNodeDoubleTap,
    void Function(Node<T> node, ScreenPosition screenPosition)?
    onNodeContextMenu,
    void Function(Node<T> node)? onNodeMouseEnter,
    void Function(Node<T> node)? onNodeMouseLeave,
    void Function(String nodeId, String portId, ScreenPosition screenPosition)?
    onPortContextMenu,
    double portSnapDistance = 8.0,
  }) {
    return NodesLayer<T>(
      controller: controller,
      nodeBuilder: nodeBuilder,
      portBuilder: portBuilder,
      thumbnailBuilder: thumbnailBuilder,
      layerFilter: NodeRenderLayer.foreground,
      onNodeTap: onNodeTap,
      onNodeDoubleTap: onNodeDoubleTap,
      onNodeContextMenu: onNodeContextMenu,
      onNodeMouseEnter: onNodeMouseEnter,
      onNodeMouseLeave: onNodeMouseLeave,
      onPortContextMenu: onPortContextMenu,
      portSnapDistance: portSnapDistance,
    );
  }

  final NodeFlowController<T, dynamic> controller;
  final Widget Function(BuildContext context, Node<T> node) nodeBuilder;

  /// Optional builder for customizing individual port widgets.
  /// When not provided, uses the default PortWidget implementation.
  final PortBuilder<T>? portBuilder;

  /// Optional filter to only render nodes in a specific layer.
  ///
  /// When null, all nodes are rendered. When set, only nodes with matching
  /// [Node.layer] are displayed. Use the factory constructors for convenience:
  /// - [NodesLayer.background] for background layer nodes
  /// - [NodesLayer.middle] for middle layer nodes (default for regular nodes)
  /// - [NodesLayer.foreground] for foreground layer nodes
  final NodeRenderLayer? layerFilter;

  /// Callback invoked when a node is tapped.
  final void Function(Node<T> node)? onNodeTap;

  /// Callback invoked when a node is double-tapped.
  final void Function(Node<T> node)? onNodeDoubleTap;

  /// Callback invoked when a node is right-clicked (context menu).
  /// The [screenPosition] is in screen/global coordinates for menu positioning.
  final void Function(Node<T> node, ScreenPosition screenPosition)?
  onNodeContextMenu;

  /// Callback invoked when mouse enters a node.
  final void Function(Node<T> node)? onNodeMouseEnter;

  /// Callback invoked when mouse leaves a node.
  final void Function(Node<T> node)? onNodeMouseLeave;

  /// Callback invoked when a port is right-clicked (context menu).
  /// The [screenPosition] is in screen/global coordinates for menu positioning.
  final void Function(
    String nodeId,
    String portId,
    ScreenPosition screenPosition,
  )?
  onPortContextMenu;

  /// Distance around ports that expands the hit area for easier targeting.
  final double portSnapDistance;

  /// Optional custom thumbnail painter for nodes.
  final ThumbnailBuilder<T>? thumbnailBuilder;

  @override
  State<NodesLayer<T>> createState() => _NodesLayerState<T>();
}

class _NodesLayerState<T> extends State<NodesLayer<T>> {
  /// Last built container per node id, with the inputs it was built from.
  ///
  /// Selection, drag start and z-order changes re-run the layer Observer for
  /// every visible node. Handing back the identical [NodeContainer] instance
  /// lets Flutter skip the unchanged subtrees (and only move them on reorder),
  /// so only nodes whose inputs actually changed rebuild.
  final _containers = <String, ({Object inputs, Widget widget})>{};

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return Observer(
      builder: (_) {
        // Check if we should use thumbnail mode
        final useThumbnailMode = controller.lod?.useThumbnailMode ?? false;

        if (useThumbnailMode) {
          _containers.clear();
          // Paint mode: single CustomPaint for all nodes
          return NodesThumbnailLayer<T>(
            controller: controller,
            thumbnailBuilder: widget.thumbnailBuilder,
            layerFilter: widget.layerFilter,
          );
        }

        // Widget mode: individual widgets per node
        return _buildWidgetLayer(context);
      },
    );
  }

  Widget _buildWidgetLayer(BuildContext context) {
    return UnboundedPositioned.fill(
      child: UnboundedRepaintBoundary(
        child: Observer(
          builder: (_) {
            // Use cached sorted visible nodes - huge performance optimization
            var nodesList = widget.controller.visibleNodes;

            if (widget.layerFilter != null) {
              nodesList = nodesList
                  .where((node) => node.layer == widget.layerFilter)
                  .toList();
            }

            final children = [
              for (final node in nodesList) _buildNodeContainer(context, node),
            ];
            if (_containers.length > nodesList.length) {
              final ids = {for (final node in nodesList) node.id};
              _containers.removeWhere((id, _) => !ids.contains(id));
            }

            return UnboundedStack(clipBehavior: Clip.none, children: children);
          },
        ),
      ),
    );
  }

  /// Builds the node container with its visual content.
  ///
  /// This method:
  /// 1. Builds the visual content using [NodesLayer.nodeBuilder]
  /// 2. Wraps it in [NodeContainer] which handles positioning, gestures, ports, etc.
  ///
  /// Returns the cached container when none of its inputs changed.
  Widget _buildNodeContainer(BuildContext context, Node<T> node) {
    final controller = widget.controller;
    // Build the node content first
    final content = widget.nodeBuilder(context, node);

    // Get the shape for this node (if any) from the controller
    final shape = controller.nodeShapeBuilder?.call(node);

    // Get theme for NodeWidget
    final theme = controller.theme ?? NodeFlowTheme.light;
    final nodeTheme = node.theme ?? theme.nodeTheme;

    // Check LOD visibility for node content
    // If LOD extension is not configured, default to showing node content
    final showNodeContent = controller.lod?.showNodeContent ?? true;

    final inputs = (
      controller,
      node,
      content,
      shape,
      theme,
      nodeTheme,
      showNodeContent,
      widget.portBuilder,
      widget.onNodeTap,
      widget.onNodeDoubleTap,
      widget.onNodeContextMenu,
      widget.onNodeMouseEnter,
      widget.onNodeMouseLeave,
      widget.onPortContextMenu,
      widget.portSnapDistance,
    );
    final cached = _containers[node.id];
    if (cached != null && cached.inputs == inputs) {
      return cached.widget;
    }

    final onNodeTap = widget.onNodeTap;
    final onNodeDoubleTap = widget.onNodeDoubleTap;
    final onNodeContextMenu = widget.onNodeContextMenu;
    final onNodeMouseEnter = widget.onNodeMouseEnter;
    final onNodeMouseLeave = widget.onNodeMouseLeave;

    // Wrap in NodeContainer which handles positioning, gestures, ports, etc.
    final container = NodeContainer<T>(
      key: ValueKey(node.id),
      node: node,
      controller: controller,
      shape: shape,
      portBuilder: widget.portBuilder,
      // Event callbacks
      onTap: onNodeTap != null ? () => onNodeTap(node) : null,
      onDoubleTap: onNodeDoubleTap != null ? () => onNodeDoubleTap(node) : null,
      onContextMenu: onNodeContextMenu != null
          ? (pos) => onNodeContextMenu(node, pos)
          : null,
      onMouseEnter: onNodeMouseEnter != null
          ? () => onNodeMouseEnter(node)
          : null,
      onMouseLeave: onNodeMouseLeave != null
          ? () => onNodeMouseLeave(node)
          : null,
      onPortContextMenu: widget.onPortContextMenu,
      portSnapDistance: widget.portSnapDistance,
      child: NodeWidget<T>(
        node: node,
        theme: nodeTheme,
        shape: shape,
        showContent: showNodeContent,
        child: content,
      ),
    );
    _containers[node.id] = (inputs: inputs, widget: container);
    return container;
  }
}
