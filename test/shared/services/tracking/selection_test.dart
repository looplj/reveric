// 职责: 验证主体跟踪锚点归一化、次序以及无效提示拒绝。
// 关联文件:
//   lib/shared/services/tracking/selection.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/services/tracking/selection.dart';

void main() {
  test(
    'subject prompts sort by frame and preserve positive and negative clicks',
    () {
      final keys = trackingKeys([
        {
          'frame': 3,
          'box': [0, .1, 1, .9],
        },
        {
          'frame': 1,
          'points': [
            [.3, .4, 1],
            [.5, .7, 0],
          ],
        },
      ], 4);
      expect(keys.first['frame'], 1);
      expect(keys.first['points'], [
        [.3, .4, 1],
        [.5, .7, 0],
      ]);
      expect(keys.last['box'], [0.0, .1, 1.0, .9]);
      expect(trackingKeys(keys, 4), keys);
    },
  );
  test('invalid anchors are rejected before a model download', () {
    final valid = <String, dynamic>{
      'frame': 0,
      'box': [0, 0, 1, 1],
    };
    expect(() => trackingKeys([valid, valid], 3), throwsFormatException);
    expect(() => trackingKeys([], 3), throwsFormatException);
    for (final key in <Map<String, dynamic>>[
      {...valid, 'frame': 3},
      {...valid, 'frame': -1},
      {...valid, 'frame': .5},
      {
        ...valid,
        'box': [.1, .6, .8, .4],
      },
      {
        ...valid,
        'box': [.1, .6, .1, .7],
      },
      {
        'frame': 0,
        'points': [
          [.4, .6, 0],
        ],
      },
      {
        'frame': 0,
        'points': [
          [.4, 1.1, 1],
        ],
      },
      {
        'frame': 0,
        'points': [
          [double.nan, .4, 1],
        ],
      },
      {
        'frame': 0,
        'points': [
          [.5, .6, 2],
        ],
      },
    ]) {
      expect(() => trackingKeys([key], 3), throwsFormatException);
    }
  });
}
