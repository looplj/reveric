// 职责: 区分“未提供”与“提供了值（可为 null）”的通用三态封装，用于部分更新等场景
// 关联文件:
//   lib/shared/services/novel_write.dart
//   lib/shared/database/daos/novel_dao.dart

/// 一个值是否被提供。
///
/// 和 GraphQL 客户端、Guava 的 `Optional` 同一套说法：
/// - `const Optional.absent()`：未提供（undefined）；
/// - `Optional.present(null)`：提供了 `null`，只有 `T` 可空时才写得出来；
/// - `Optional.present(value)`：提供了值。
///
/// 不可空字段用 `Optional<String>`，编译期就无法传入 `null`；
/// 需要三态的可空字段用 `Optional<String?>`。
///
/// ```dart
/// switch (category) {
///   case Absent():
///     break;
///   case Present(:final value):
///     row = row.copyWith(category: value);
/// }
/// ```
sealed class Optional<T> {
  const Optional._();

  const factory Optional.present(T value) = Present<T>;

  const factory Optional.absent() = Absent<T>;

  /// `null` 视为未提供，其余视为提供了值；用于把“缺省即 null”的外部输入转成部分更新参数。
  factory Optional.ofNullable(T? value) =>
      value == null ? Absent<T>() : Present<T>(value as T);

  bool get isPresent;

  /// 提供了值时返回该值，否则返回 [other]。
  T orElse(T other);
}

/// 未提供。
final class Absent<T> extends Optional<T> {
  const Absent() : super._();

  @override
  bool get isPresent => false;

  @override
  T orElse(T other) => other;

  @override
  bool operator ==(Object other) => other is Absent<T>;

  @override
  int get hashCode => (Absent<T>).hashCode;

  @override
  String toString() => 'Optional.absent()';
}

/// 提供了 [value]；可空 `T` 下 `null` 也是一个被提供的值。
final class Present<T> extends Optional<T> {
  const Present(this.value) : super._();

  final T value;

  @override
  bool get isPresent => true;

  @override
  T orElse(T other) => value;

  @override
  bool operator ==(Object other) => other is Present<T> && other.value == value;

  @override
  int get hashCode => Object.hash(Present<T>, value);

  @override
  String toString() => 'Optional.present($value)';
}
