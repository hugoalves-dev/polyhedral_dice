import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:vector_math/vector_math.dart';

import 'die_model.dart';

/// A rectangle of a texture atlas in normalized UV space.
@immutable
class AtlasCell {
  const AtlasCell(this.left, this.top, this.right, this.bottom);

  /// Cell [index] of an atlas holding [count] cells in a near-square grid.
  factory AtlasCell.of(int index, int count) {
    final (columns, rows) = atlasGrid(count);
    final column = index % columns;
    final row = index ~/ columns;
    return AtlasCell(
      column / columns,
      row / rows,
      (column + 1) / columns,
      (row + 1) / rows,
    );
  }

  final double left;
  final double top;
  final double right;
  final double bottom;
}

/// Columns and rows of a near-square atlas grid for [count] cells.
(int, int) atlasGrid(int count) {
  final columns = math.sqrt(count).ceil();
  return (columns, (count / columns).ceil());
}

/// Maps [face] into [cell] at its true shape, centered, with the label's up
/// direction pointing toward the face's first corner.
///
/// flutter_scene views are left-handed: a viewer looking at the face along
/// `-normal` sees `normal x up` as screen right, so U grows that way.
List<Vector2> faceUvs(DieFace face, AtlasCell cell, {double margin = 0.07}) {
  final center = Vector3.zero();
  for (final point in face.points) {
    center.add(point);
  }
  center.scale(1 / face.points.length);
  final toFirst = face.points.first - center;
  final up = (toFirst - face.normal * toFirst.dot(face.normal))..normalize();
  final right = face.normal.cross(up)..normalize();
  final flat = [
    for (final p in face.points)
      Vector2((p - center).dot(right), (p - center).dot(up)),
  ];
  final minX = flat.map((p) => p.x).reduce(math.min);
  final maxX = flat.map((p) => p.x).reduce(math.max);
  final minY = flat.map((p) => p.y).reduce(math.min);
  final maxY = flat.map((p) => p.y).reduce(math.max);
  final scale = (1 - 2 * margin) / math.max(maxX - minX, maxY - minY);
  final midX = (minX + maxX) / 2;
  final midY = (minY + maxY) / 2;
  return [
    for (final p in flat)
      Vector2(
        cell.left + (0.5 + (p.x - midX) * scale) * (cell.right - cell.left),
        cell.top + (0.5 - (p.y - midY) * scale) * (cell.bottom - cell.top),
      ),
  ];
}

/// Colors of the generated dice texture.
@immutable
class DiceStyle {
  const DiceStyle({
    this.faceColors = const [
      Color(0xFF7057A8),
      Color(0xFF4B2F8C),
      Color(0xFF37215F),
    ],
    this.labelColor = const Color(0xFFFCE38A),
    this.edgeColor = const Color(0x668C72C5),
    this.shadowColor = const Color(0xCC1C1135),
  });

  final List<Color> faceColors;
  final Color labelColor;
  final Color edgeColor;
  final Color shadowColor;
}

/// Pixel size of one atlas cell.
const diceAtlasCellSize = 256;

/// Paints the texture atlas of [model]: one cell per face, in face order.
Future<ui.Image> paintDiceAtlas(DieModel model, DiceStyle style) {
  final count = model.faces.length;
  final (columns, rows) = atlasGrid(count);
  const size = diceAtlasCellSize;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  for (var i = 0; i < count; i++) {
    final face = model.faces[i];
    final cell = AtlasCell.of(i, count);
    final rect = Rect.fromLTWH(
      cell.left * columns * size,
      cell.top * rows * size,
      size.toDouble(),
      size.toDouble(),
    );
    final polygon = [
      for (final uv in faceUvs(face, cell))
        Offset(uv.x * columns * size, uv.y * rows * size),
    ];
    _paintCell(canvas, rect, polygon, face, style, i);
  }
  final picture = recorder.endRecording();
  return picture
      .toImage(columns * size, rows * size)
      .whenComplete(picture.dispose);
}

void _paintCell(
  Canvas canvas,
  Rect rect,
  List<Offset> polygon,
  DieFace face,
  DiceStyle style,
  int seed,
) {
  canvas.drawRect(
    rect,
    Paint()
      ..shader =
          ui.Gradient.linear(rect.topLeft, rect.bottomRight, style.faceColors, [
            for (var i = 0; i < style.faceColors.length; i++)
              i / (style.faceColors.length - 1),
          ]),
  );
  final grain = math.Random(seed * 101 + face.labels.length);
  for (var speck = 0; speck < 48; speck++) {
    canvas.drawCircle(
      Offset(
        rect.left + grain.nextDouble() * rect.width,
        rect.top + grain.nextDouble() * rect.height,
      ),
      0.6 + grain.nextDouble() * 2.1,
      Paint()
        ..color = grain.nextBool()
            ? const Color(0x1CF5E8FF)
            : const Color(0x1C1D1037),
    );
  }

  final centroid = polygon.reduce((a, b) => a + b) / polygon.length.toDouble();
  final inradius = [
    for (var i = 0; i < polygon.length; i++)
      _distanceToSegment(
        centroid,
        polygon[i],
        polygon[(i + 1) % polygon.length],
      ),
  ].reduce(math.min);
  final inset = [for (final p in polygon) centroid + (p - centroid) * 0.9];
  canvas.drawPath(
    Path()..addPolygon(inset, true),
    Paint()
      ..color = style.edgeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeJoin = StrokeJoin.round,
  );

  if (face.labels.length == 1) {
    _paintLabel(canvas, face.labels.single, centroid, 0, inradius * 1.5, style);
    return;
  }
  for (var i = 0; i < face.labels.length; i++) {
    final corner = polygon[i] - centroid;
    _paintLabel(
      canvas,
      face.labels[i],
      centroid + corner * 0.52,
      math.atan2(corner.dx, -corner.dy),
      inradius * 0.75,
      style,
    );
  }
}

void _paintLabel(
  Canvas canvas,
  String text,
  Offset center,
  double angle,
  double box,
  DiceStyle style,
) {
  TextPainter layout(double fontSize) => TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontSize: fontSize,
        fontWeight: FontWeight.w700,
        color: style.labelColor,
        shadows: [
          Shadow(
            color: style.shadowColor,
            blurRadius: fontSize / 22,
            offset: Offset(fontSize / 37, fontSize / 28),
          ),
        ],
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  final probe = layout(100);
  final fontSize =
      100.0 * math.min(box / probe.width, box * 0.95 / probe.height);
  probe.dispose();
  final label = layout(fontSize);
  canvas
    ..save()
    ..translate(center.dx, center.dy)
    ..rotate(angle);
  label.paint(canvas, Offset(-label.width / 2, -label.height / 2));
  if (text == '6' || text == '9') {
    // Mark the bottom so a lone 6 and 9 cannot be confused.
    final y = label.height * 0.42;
    canvas.drawLine(
      Offset(-label.width * 0.3, y),
      Offset(label.width * 0.3, y),
      Paint()
        ..color = style.labelColor
        ..strokeWidth = math.max(2.0, fontSize / 26),
    );
  }
  canvas.restore();
  label.dispose();
}

double _distanceToSegment(Offset p, Offset a, Offset b) {
  final ab = b - a;
  final t = ((p - a).dx * ab.dx + (p - a).dy * ab.dy) / ab.distanceSquared;
  return (p - (a + ab * t.clamp(0.0, 1.0))).distance;
}
