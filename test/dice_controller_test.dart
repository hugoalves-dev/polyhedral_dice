import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:polyhedral_dice/polyhedral_dice.dart';

void main() {
  test('rollPool lands a mixed pool on the requested results', () async {
    final controller = DiceController(random: math.Random(1));
    const dice = [DieType.d6, DieType.d6, DieType.d20, DieType.d100];
    final result = await controller.rollPool(dice, results: [6, 1, 17, 100]);
    expect(result.dice, dice);
    expect(result.results, [6, 1, 17, 100]);
    expect(result.stats.bodyCount, 5);
    expect(controller.isRolling, isFalse);
    expect(controller.lastResult, same(result));
  });

  test('the throw origin never changes the requested results', () async {
    const dice = [DieType.d6, DieType.d20, DieType.d10];
    for (final launch in [null, DiceThrow.left, DiceThrow.top]) {
      final controller = DiceController(random: math.Random(4), launch: launch);
      final result = await controller.rollPool(dice, results: [2, 19, 7]);
      expect(result.results, [2, 19, 7]);
      expect(result.stats.settled, isTrue);
    }
  });

  test('roll rejects results that do not match the dice', () {
    final controller = DiceController();
    expect(
      () => controller.roll(DieType.d6, count: 2, results: [1]),
      throwsArgumentError,
    );
    expect(() => controller.rollPool(const []), throwsArgumentError);
  });

  testWidgets('a view without Flutter GPU fails rolls instead of crashing', (
    tester,
  ) async {
    final controller = DiceController(random: math.Random(2));
    final error = await tester.runAsync(() async {
      // Real async, so asset loading can fail or time out for real.
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: DiceView(controller: controller),
        ),
      );
      try {
        await controller.roll(DieType.d8, results: [3]);
        return null;
      } catch (error) {
        return error;
      }
    });
    expect(error, isA<DiceRendererUnavailableException>());
    expect(controller.isRolling, isFalse);
    expect(tester.takeException(), isNull);
  });
}
