import 'package:flutter_test/flutter_test.dart';
import 'package:polyhedral_dice/polyhedral_dice.dart';
import 'package:polyhedral_dice/src/dice_textures.dart';
import 'package:vector_math/vector_math.dart';

void main() {
  test('every face maps inside its own cell at true shape', () {
    for (final body in DieBody.values) {
      final model = DieModel.of(body);
      for (var i = 0; i < model.faces.length; i++) {
        final face = model.faces[i];
        final cell = AtlasCell.of(i, model.faces.length);
        final uvs = faceUvs(face, cell);
        for (final uv in uvs) {
          expect(uv.x, inInclusiveRange(cell.left, cell.right));
          expect(uv.y, inInclusiveRange(cell.top, cell.bottom));
        }
        // Edge length ratios survive the mapping (no stretching).
        final (columns, rows) = atlasGrid(model.faces.length);
        double uvEdge(int a, int b) {
          final d = uvs[b] - uvs[a];
          return Vector2(d.x * columns, d.y * rows).length;
        }

        final scale = uvEdge(0, 1) / (face.points[1] - face.points[0]).length;
        for (var e = 1; e < uvs.length; e++) {
          final next = (e + 1) % uvs.length;
          expect(
            uvEdge(e, next) / (face.points[next] - face.points[e]).length,
            closeTo(scale, 1e-3),
          );
        }
      }
    }
  });

  test('labels read left to right in the left-handed scene view', () {
    for (final body in DieBody.values) {
      final model = DieModel.of(body);
      for (var i = 0; i < model.faces.length; i++) {
        final face = model.faces[i];
        final uvs = faceUvs(face, AtlasCell.of(i, model.faces.length));
        final center =
            face.points.reduce((a, b) => a + b) / face.points.length.toDouble();
        final toFirst = face.points.first - center;
        final up = (toFirst - face.normal * toFirst.dot(face.normal))
          ..normalize();
        // Looking along -normal, screen right is up x forward.
        final screenRight = up.cross(-face.normal);
        for (var a = 0; a < uvs.length; a++) {
          for (var b = 0; b < uvs.length; b++) {
            final d = face.points[b] - face.points[a];
            final du = uvs[b].x - uvs[a].x;
            final dv = uvs[b].y - uvs[a].y;
            if (d.dot(screenRight) > 1e-4) expect(du, greaterThan(0));
            if (d.dot(up) > 1e-4) expect(dv, lessThan(0));
          }
        }
      }
    }
  });
}
