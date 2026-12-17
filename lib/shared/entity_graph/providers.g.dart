// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(allRelations)
final allRelationsProvider = AllRelationsFamily._();

final class AllRelationsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<RelationSummary>>,
          List<RelationSummary>,
          Stream<List<RelationSummary>>
        >
    with
        $FutureModifier<List<RelationSummary>>,
        $StreamProvider<List<RelationSummary>> {
  AllRelationsProvider._({
    required AllRelationsFamily super.from,
    required WorkRef super.argument,
  }) : super(
         retry: null,
         name: r'allRelationsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$allRelationsHash();

  @override
  String toString() {
    return r'allRelationsProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $StreamProviderElement<List<RelationSummary>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<RelationSummary>> create(Ref ref) {
    final argument = this.argument as WorkRef;
    return allRelations(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is AllRelationsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$allRelationsHash() => r'efa52c3ae32d2d960f6d44a17b75414a4af8aef9';

final class AllRelationsFamily extends $Family
    with $FunctionalFamilyOverride<Stream<List<RelationSummary>>, WorkRef> {
  AllRelationsFamily._()
    : super(
        retry: null,
        name: r'allRelationsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  AllRelationsProvider call(WorkRef work) =>
      AllRelationsProvider._(argument: work, from: this);

  @override
  String toString() => r'allRelationsProvider';
}

@ProviderFor(characterNetwork)
final characterNetworkProvider = CharacterNetworkFamily._();

final class CharacterNetworkProvider
    extends
        $FunctionalProvider<
          AsyncValue<Map<String, List<RelationSummary>>>,
          Map<String, List<RelationSummary>>,
          FutureOr<Map<String, List<RelationSummary>>>
        >
    with
        $FutureModifier<Map<String, List<RelationSummary>>>,
        $FutureProvider<Map<String, List<RelationSummary>>> {
  CharacterNetworkProvider._({
    required CharacterNetworkFamily super.from,
    required CharacterRef super.argument,
  }) : super(
         retry: null,
         name: r'characterNetworkProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$characterNetworkHash();

  @override
  String toString() {
    return r'characterNetworkProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<Map<String, List<RelationSummary>>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<Map<String, List<RelationSummary>>> create(Ref ref) {
    final argument = this.argument as CharacterRef;
    return characterNetwork(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is CharacterNetworkProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$characterNetworkHash() => r'7f3aa2821ce4a00076aa409c67983a40f78670ce';

final class CharacterNetworkFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<Map<String, List<RelationSummary>>>,
          CharacterRef
        > {
  CharacterNetworkFamily._()
    : super(
        retry: null,
        name: r'characterNetworkProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  CharacterNetworkProvider call(CharacterRef target) =>
      CharacterNetworkProvider._(argument: target, from: this);

  @override
  String toString() => r'characterNetworkProvider';
}

@ProviderFor(entityGraphNodeDetail)
final entityGraphNodeDetailProvider = EntityGraphNodeDetailFamily._();

final class EntityGraphNodeDetailProvider
    extends
        $FunctionalProvider<
          AsyncValue<EntityGraphNodeDetail?>,
          EntityGraphNodeDetail?,
          FutureOr<EntityGraphNodeDetail?>
        >
    with
        $FutureModifier<EntityGraphNodeDetail?>,
        $FutureProvider<EntityGraphNodeDetail?> {
  EntityGraphNodeDetailProvider._({
    required EntityGraphNodeDetailFamily super.from,
    required ({WorkRef work, String entityType, String entityId})
    super.argument,
  }) : super(
         retry: null,
         name: r'entityGraphNodeDetailProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$entityGraphNodeDetailHash();

  @override
  String toString() {
    return r'entityGraphNodeDetailProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<EntityGraphNodeDetail?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<EntityGraphNodeDetail?> create(Ref ref) {
    final argument =
        this.argument as ({WorkRef work, String entityType, String entityId});
    return entityGraphNodeDetail(
      ref,
      work: argument.work,
      entityType: argument.entityType,
      entityId: argument.entityId,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is EntityGraphNodeDetailProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$entityGraphNodeDetailHash() =>
    r'946f0b438e242ef448676d7bb757f6d94de8cf6e';

final class EntityGraphNodeDetailFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<EntityGraphNodeDetail?>,
          ({WorkRef work, String entityType, String entityId})
        > {
  EntityGraphNodeDetailFamily._()
    : super(
        retry: null,
        name: r'entityGraphNodeDetailProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  EntityGraphNodeDetailProvider call({
    required WorkRef work,
    required String entityType,
    required String entityId,
  }) => EntityGraphNodeDetailProvider._(
    argument: (work: work, entityType: entityType, entityId: entityId),
    from: this,
  );

  @override
  String toString() => r'entityGraphNodeDetailProvider';
}
