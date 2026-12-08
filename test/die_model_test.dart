import 'package:flutter_test/flutter_test.dart';
import 'package:polyhedral_dice/polyhedral_dice.dart';
import 'package:vector_math/vector_math.dart';

void main() {
  const faceCounts = {
    DieBody.d4: (4, 3),
    DieBody.d6: (6, 4),
    DieBody.d8: (8, 3),
    DieBody.d10: (10, 4),
    DieBody.d12: (12, 5),
    DieBody.d20: (20, 3),
    DieBody.d100Tens: (10, 4),
    DieBody.d100Units: (10, 4),
  };

  for (final body in DieBody.values) {
    group('$body', () {
      final model = DieModel.of(body);

      test('has planar, outward, counter-clockwise faces', () {
        final (count, corners) = faceCounts[body]!;
        expect(model.faces, hasLength(count));
        for (final face in model.faces) {
          expect(face.points, hasLength(corners));
          expect(face.normal.length, closeTo(1, 1e-5));
          final offset = face.points.first.dot(face.normal);
          expect(offset, greaterThan(0));
          for (final point in face.points) {
            expect(point.dot(face.normal), closeTo(offset, 1e-5));
          }
          final winding = (face.points[1] - face.points[0]).cross(
            face.points[2] - face.points[0],
          );
          expect(winding.dot(face.normal), greaterThan(0));
        }
      });

      test('prints every value exactly once', () {
        final expected = switch (body) {
          DieBody.d100Tens => [for (var i = 0; i < 10; i++) i * 10],
          DieBody.d100Units => [for (var i = 0; i < 10; i++) i],
          _ => [for (var i = 1; i <= model.featureCount; i++) i],
        };
        expect(model.values.toList()..sort(), expected);
      });

      test('alignment is a symmetry that shows any value on top', () {
        for (var landed = 0; landed < model.featureCount; landed++) {
          final pose = Quaternion.fromTwoVectors(
            model.axis(landed),
            Vector3(0, 1, 0),
          );
          expect(model.topIndex(pose), landed);
          for (final value in model.values) {
            final alignment = model.alignment(value, landed);
            expect(model.valueAt(pose * alignment), value);
            final matrix = alignment.asRotationMatrix();
            for (final vertex in model.vertices) {
              final moved = matrix.transformed(vertex);
              expect(
                model.vertices.any((v) => (v - moved).length < 1e-4),
                isTrue,
                reason: 'value $value onto feature $landed breaks the shape',
              );
            }
          }
        }
      });
    });
  }

  test('opposite faces of non-d4 dice add up to the same total', () {
    for (final body in DieBody.values.where((b) => b != DieBody.d4)) {
      final model = DieModel.of(body);
      final totals = <int>{};
      for (var i = 0; i < model.featureCount; i++) {
        final opposite = List.generate(
          model.featureCount,
          (j) => j,
        ).firstWhere((j) => (model.axis(j) + model.axis(i)).length < 1e-4);
        totals.add(model.valueOf(i) + model.valueOf(opposite));
      }
      expect(totals, hasLength(1), reason: '$body');
    }
  });

  test('d100 splits into tens and units and joins back', () {
    for (var result = 1; result <= 100; result++) {
      final parts = DieType.d100.bodyValues(result);
      expect(DieType.d100.resultOf(parts), result);
    }
    expect(DieType.d100.bodyValues(100), [0, 0]);
    expect(DieType.d100.bodyValues(7), [0, 7]);
    expect(DieType.d100.bodyValues(70), [70, 0]);
  });

  test('d4 faces print the values of their own corners', () {
    final model = DieModel.of(DieBody.d4);
    for (final face in model.faces) {
      expect(face.labels, hasLength(3));
      for (var i = 0; i < 3; i++) {
        final corner = model.vertices.indexWhere(
          (v) => (v - face.points[i]).length < 1e-9,
        );
        expect(face.labels[i], '${corner + 1}');
      }
    }
  });
}
