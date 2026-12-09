import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:polyhedral_dice/polyhedral_dice.dart';
import 'package:vector_math/vector_math.dart';

void main() {
  for (final aspect in [0.6, 1.0, 1.27, 1.8]) {
    test('the table fills a view of aspect $aspect without leaving it', () {
      final (halfWidth, halfDepth) = visibleTable(aspect);
      final view = diceCamera().getViewTransform(Size(aspect * 100, 100));
      Vector2 project(double x, double z) {
        final clip = view.transform(Vector4(x, 0.5, z, 1));
        return Vector2(clip.x / clip.w, clip.y / clip.w);
      }

      var lowest = 0.0;
      for (final x in [-halfWidth, halfWidth]) {
        for (final z in [-halfDepth, halfDepth]) {
          final point = project(x, z);
          expect(point.x.abs(), lessThan(1), reason: 'corner ($x, $z) x');
          expect(point.y.abs(), lessThan(1), reason: 'corner ($x, $z) y');
          lowest = point.y.abs() > lowest ? point.y.abs() : lowest;
        }
      }
      // Both the near and the far wall sit close to the view's edges.
      expect(lowest, greaterThan(0.8));
    });
  }
}
