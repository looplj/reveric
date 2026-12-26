import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/optional.dart';

String describe(Optional<String?> optional) => switch (optional) {
  Absent() => 'absent',
  Present(value: null) => 'null',
  Present(:final value?) => 'value:$value',
};

void main() {
  test('distinguishes absent, present null and a present value', () {
    expect(describe(const Optional.absent()), 'absent');
    expect(describe(const Optional.present(null)), 'null');
    expect(describe(const Optional.present('悬疑')), 'value:悬疑');
  });

  test('orElse falls back only when absent', () {
    expect(const Optional<String?>.absent().orElse('旧'), '旧');
    expect(const Optional<String?>.present(null).orElse('旧'), isNull);
    expect(const Optional<String?>.present('新').orElse('旧'), '新');
  });

  test('isPresent is false only for absent', () {
    expect(const Optional<String?>.absent().isPresent, isFalse);
    expect(const Optional<String?>.present(null).isPresent, isTrue);
    expect(const Optional<String>.present('标题').isPresent, isTrue);
  });

  test('equality follows state and value', () {
    expect(const Optional<String?>.absent(), const Optional<String?>.absent());
    expect(
      const Optional<String?>.present(null),
      isNot(const Optional<String?>.absent()),
    );
    expect(
      const Optional<String?>.present('a'),
      const Optional<String?>.present('a'),
    );
    expect(
      const Optional<String?>.present('a'),
      isNot(const Optional<String?>.present('b')),
    );
    expect(
      const Optional<String?>.present('a').hashCode,
      const Optional<String?>.present('a').hashCode,
    );
  });

  test('ofNullable treats null as absent', () {
    expect(Optional<String>.ofNullable(null), const Optional<String>.absent());
    expect(
      Optional<String>.ofNullable('标题'),
      const Optional<String>.present('标题'),
    );
  });

  test('can be used as a const default parameter', () {
    String update({Optional<String> title = const Optional.absent()}) =>
        title.orElse('原标题');

    expect(update(), '原标题');
    expect(update(title: const Optional.present('新标题')), '新标题');
  });
}
