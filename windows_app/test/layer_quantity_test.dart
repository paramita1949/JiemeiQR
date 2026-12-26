import 'package:flutter_test/flutter_test.dart';
import 'package:qrscan_windows/shared/utils/board_calculator.dart';

void main() {
  final cases = <(int, int, int, String)>[
    (56, 40, 8, '1板＋16箱（2层）'),
    (57, 40, 8, '1板＋17箱（2层+1箱）'),
    (100, 40, 8, '2板＋20箱（2层+4箱）'),
    (96, 40, 8, '2板＋16箱（2层）'),
    (80, 40, 8, '2板'),
    (80, 80, 13, '1板'),
    (158, 80, 13, '1板＋78箱（6层）'),
    (20, 40, 8, '20箱（2层+4箱）'),
    (4, 40, 8, '4箱'),
    (0, 40, 8, '0箱'),
  ];
  for (final c in cases) {
    test('layer breakdown for ${c.$1} boxes, board ${c.$2}, layer ${c.$3}', () {
      final actual = Function.apply(BoardCalculator.format, [], {
        #boxes: c.$1,
        #boxesPerBoard: c.$2,
        #boxesPerLayer: c.$3,
      });
      // ignore: avoid_print
      print('LAYER_FORMAT=${c.$1}箱＝$actual');
      expect(actual, c.$4);
    });
  }
  test('unconfigured layer preserves original format', () {
    expect(BoardCalculator.format(boxes: 57, boxesPerBoard: 40), '1板+17箱');
  });
}
