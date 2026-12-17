// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'map_studio_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(MapStudioController)
final mapStudioControllerProvider = MapStudioControllerFamily._();

final class MapStudioControllerProvider
    extends $NotifierProvider<MapStudioController, MapStudioState> {
  MapStudioControllerProvider._({
    required MapStudioControllerFamily super.from,
    required MapRef super.argument,
  }) : super(
         retry: null,
         name: r'mapStudioControllerProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$mapStudioControllerHash();

  @override
  String toString() {
    return r'mapStudioControllerProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  MapStudioController create() => MapStudioController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(MapStudioState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<MapStudioState>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MapStudioControllerProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$mapStudioControllerHash() =>
    r'bfcc5063670e963d28d9de1fd9bc712346eb09ab';

final class MapStudioControllerFamily extends $Family
    with
        $ClassFamilyOverride<
          MapStudioController,
          MapStudioState,
          MapStudioState,
          MapStudioState,
          MapRef
        > {
  MapStudioControllerFamily._()
    : super(
        retry: null,
        name: r'mapStudioControllerProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  MapStudioControllerProvider call(MapRef target) =>
      MapStudioControllerProvider._(argument: target, from: this);

  @override
  String toString() => r'mapStudioControllerProvider';
}

abstract class _$MapStudioController extends $Notifier<MapStudioState> {
  late final _$args = ref.$arg as MapRef;
  MapRef get target => _$args;

  MapStudioState build(MapRef target);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<MapStudioState, MapStudioState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<MapStudioState, MapStudioState>,
              MapStudioState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}
