// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'maps_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(mapQueries)
final mapQueriesProvider = MapQueriesFamily._();

final class MapQueriesProvider
    extends
        $FunctionalProvider<
          AsyncValue<MapQueries>,
          MapQueries,
          FutureOr<MapQueries>
        >
    with $FutureModifier<MapQueries>, $FutureProvider<MapQueries> {
  MapQueriesProvider._({
    required MapQueriesFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'mapQueriesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$mapQueriesHash();

  @override
  String toString() {
    return r'mapQueriesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<MapQueries> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<MapQueries> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return mapQueries(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is MapQueriesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$mapQueriesHash() => r'eacc9ce9f7e9d7e8842c4543fc89e21e1f9bc978';

final class MapQueriesFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<MapQueries>, WorkRef> {
  MapQueriesFamily._()
    : super(
        retry: null,
        name: r'mapQueriesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  MapQueriesProvider call(WorkRef work) =>
      MapQueriesProvider._(argument: work, from: this);

  @override
  String toString() => r'mapQueriesProvider';
}

@ProviderFor(mapCommands)
final mapCommandsProvider = MapCommandsFamily._();

final class MapCommandsProvider
    extends
        $FunctionalProvider<
          AsyncValue<MapCommands>,
          MapCommands,
          FutureOr<MapCommands>
        >
    with $FutureModifier<MapCommands>, $FutureProvider<MapCommands> {
  MapCommandsProvider._({
    required MapCommandsFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'mapCommandsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$mapCommandsHash();

  @override
  String toString() {
    return r'mapCommandsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<MapCommands> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<MapCommands> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return mapCommands(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is MapCommandsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$mapCommandsHash() => r'feebb259aeb7302499cab99a4b859e78f1bc33b4';

final class MapCommandsFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<MapCommands>, WorkRef> {
  MapCommandsFamily._()
    : super(
        retry: null,
        name: r'mapCommandsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  MapCommandsProvider call(WorkRef work) =>
      MapCommandsProvider._(argument: work, from: this);

  @override
  String toString() => r'mapCommandsProvider';
}

@ProviderFor(locations)
final locationsProvider = LocationsFamily._();

final class LocationsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<Location>>,
          List<Location>,
          Stream<List<Location>>
        >
    with $FutureModifier<List<Location>>, $StreamProvider<List<Location>> {
  LocationsProvider._({
    required LocationsFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'locationsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$locationsHash();

  @override
  String toString() {
    return r'locationsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<List<Location>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<Location>> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return locations(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is LocationsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$locationsHash() => r'439abf857988184bf34aea7f8ddd15b1029a978f';

final class LocationsFamily extends $Family
    with $FunctionalFamilyOverride<Stream<List<Location>>, WorkRef> {
  LocationsFamily._()
    : super(
        retry: null,
        name: r'locationsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  LocationsProvider call(WorkRef work) =>
      LocationsProvider._(argument: work, from: this);

  @override
  String toString() => r'locationsProvider';
}

@ProviderFor(maps)
final mapsProvider = MapsFamily._();

final class MapsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<NovelMap>>,
          List<NovelMap>,
          Stream<List<NovelMap>>
        >
    with $FutureModifier<List<NovelMap>>, $StreamProvider<List<NovelMap>> {
  MapsProvider._({
    required MapsFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'mapsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$mapsHash();

  @override
  String toString() {
    return r'mapsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<List<NovelMap>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<NovelMap>> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return maps(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is MapsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$mapsHash() => r'119d81ae687064d7a990c0f9682512d50276771f';

final class MapsFamily extends $Family
    with $FunctionalFamilyOverride<Stream<List<NovelMap>>, WorkRef> {
  MapsFamily._()
    : super(
        retry: null,
        name: r'mapsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  MapsProvider call(WorkRef work) => MapsProvider._(argument: work, from: this);

  @override
  String toString() => r'mapsProvider';
}

@ProviderFor(mapLocations)
final mapLocationsProvider = MapLocationsFamily._();

final class MapLocationsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<MapLocation>>,
          List<MapLocation>,
          Stream<List<MapLocation>>
        >
    with
        $FutureModifier<List<MapLocation>>,
        $StreamProvider<List<MapLocation>> {
  MapLocationsProvider._({
    required MapLocationsFamily super.from,
    required MapRef super.argument,
  }) : super(
         retry: null,
         name: r'mapLocationsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$mapLocationsHash();

  @override
  String toString() {
    return r'mapLocationsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<List<MapLocation>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<MapLocation>> create(Ref ref) {
    final argument = this.argument as MapRef;
    return mapLocations(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is MapLocationsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$mapLocationsHash() => r'b416397f2b894a4be1f6ba9bb2d26b7d6d70e240';

final class MapLocationsFamily extends $Family
    with $FunctionalFamilyOverride<Stream<List<MapLocation>>, MapRef> {
  MapLocationsFamily._()
    : super(
        retry: null,
        name: r'mapLocationsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  MapLocationsProvider call(MapRef target) =>
      MapLocationsProvider._(argument: target, from: this);

  @override
  String toString() => r'mapLocationsProvider';
}
