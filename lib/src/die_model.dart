import 'dart:math' as math;

import 'package:vector_math/vector_math.dart';

/// A die a roll can ask for. [d100] is rolled as a pair of ten-sided dice,
/// a tens die (00–90) and a units die (0–9), like a physical percentile set.
enum DieType {
  d4(4),
  d6(6),
  d8(8),
  d10(10),
  d12(12),
  d20(20),
  d100(100);

  const DieType(this.sides);

  /// Number of possible results, from 1 to [sides].
  final int sides;

  /// The die type with [sides] sides.
  static DieType fromSides(int sides) => values.firstWhere(
    (type) => type.sides == sides,
    orElse: () => throw ArgumentError.value(sides, 'sides', 'Unsupported die'),
  );

  /// The physical bodies one result of this type is rolled with.
  List<DieBody> get bodies => switch (this) {
    d4 => const [DieBody.d4],
    d6 => const [DieBody.d6],
    d8 => const [DieBody.d8],
    d10 => const [DieBody.d10],
    d12 => const [DieBody.d12],
    d20 => const [DieBody.d20],
    d100 => const [DieBody.d100Tens, DieBody.d100Units],
  };

  /// Splits a 1-based [result] into the value each of [bodies] must show.
  List<int> bodyValues(int result) {
    if (result < 1 || result > sides) {
      throw RangeError.range(result, 1, sides, 'result');
    }
    if (this != d100) return [result];
    return [(result % 100) ~/ 10 * 10, result % 10];
  }

  /// Combines the values shown by [bodies] into a 1-based result.
  int resultOf(List<int> bodyValues) {
    if (this != d100) return bodyValues.single;
    final sum = bodyValues[0] + bodyValues[1];
    return sum == 0 ? 100 : sum;
  }
}

/// One physical die shape with its printed labels.
enum DieBody { d4, d6, d8, d10, d12, d20, d100Tens, d100Units }

/// A polygonal face of a die, wound counter-clockwise seen from outside.
class DieFace {
  const DieFace(this.points, this.normal, this.labels);

  final List<Vector3> points;

  /// Unit outward normal.
  final Vector3 normal;

  /// Text printed on the face. One label for most dice; a d4 prints the value
  /// of each of its three corners, in the order of [points].
  final List<String> labels;
}

/// Geometry, labels and result reading for one [DieBody].
///
/// A die's value is read from the feature that points most upward: a face
/// for every die except the d4, which is read from its top corner.
class DieModel {
  DieModel._(
    this.body,
    this.vertices,
    this.faces,
    this._axes,
    this._references,
    this._values,
  );

  /// The cached model for [body].
  factory DieModel.of(DieBody body) => _cache[body] ??= _build(body);

  static final _cache = <DieBody, DieModel>{};

  final DieBody body;
  final List<Vector3> vertices;
  final List<DieFace> faces;
  final List<Vector3> _axes;
  final List<Vector3> _references;
  final List<int> _values;

  /// Every value this die can show.
  List<int> get values => List.unmodifiable(_values);

  /// Number of features a result is read from: corners on a d4, faces
  /// otherwise.
  int get featureCount => _axes.length;

  /// Outward direction of reading feature [index].
  Vector3 axis(int index) => _axes[index].normalized();

  /// The value of reading feature [index].
  int valueOf(int index) => _values[index];

  /// Index of the reading feature pointing most upward under [rotation].
  int topIndex(Quaternion rotation) {
    final matrix = rotation.asRotationMatrix();
    var best = 0;
    var bestY = -double.infinity;
    for (var i = 0; i < _axes.length; i++) {
      final axis = _axes[i];
      final y =
          matrix.entry(1, 0) * axis.x +
          matrix.entry(1, 1) * axis.y +
          matrix.entry(1, 2) * axis.z;
      if (y > bestY) {
        bestY = y;
        best = i;
      }
    }
    return best;
  }

  /// The value shown on top when the die is rotated by [rotation].
  int valueAt(Quaternion rotation) => _values[topIndex(rotation)];

  /// Mesh-only rotation that shows [value] where the feature [landedIndex]
  /// ended up.
  ///
  /// It is a symmetry of the solid, so the rotated mesh still matches the
  /// collision shape that produced the landing.
  Quaternion alignment(int value, int landedIndex) {
    final wanted = _values.indexOf(value);
    if (wanted < 0) {
      throw ArgumentError.value(value, 'value', 'Not a face of $body');
    }
    final source = _frame(_axes[wanted], _references[wanted]);
    final target = _frame(_axes[landedIndex], _references[landedIndex]);
    return Quaternion.fromRotation(target * source.transposed());
  }

  static Matrix3 _frame(Vector3 axis, Vector3 reference) {
    final n = axis.normalized();
    final u = (reference - n * reference.dot(n))..normalize();
    return Matrix3.columns(n, u, n.cross(u));
  }

  static DieModel _build(DieBody body) {
    final (vertices, faces) = switch (body) {
      DieBody.d4 => _fromNormals(_tetrahedron(), [
        for (final v in _tetrahedron()) -v,
      ], 0.85),
      DieBody.d6 => _fromNormals(_cube(), _cubeNormals, null),
      DieBody.d8 => _fromNormals(_octahedron(), _octahedronNormals, 0.78),
      DieBody.d12 => _fromNormals(_dodecahedron(), _dodecahedronNormals, 0.74),
      DieBody.d20 => _fromNormals(_icosahedron(), _icosahedronNormals, 0.72),
      DieBody.d10 ||
      DieBody.d100Tens ||
      DieBody.d100Units => _trapezohedron(0.74),
    };
    final ranks = _antipodalRanks([for (final f in faces) f.normal]);

    if (body == DieBody.d4) {
      // Read from the top corner; each face prints its three corners.
      final labelled = [
        for (final face in faces)
          DieFace(face.points, face.normal, [
            for (final point in face.points)
              '${vertices.indexWhere((v) => (v - point).length2 < 1e-9) + 1}',
          ]),
      ];
      return DieModel._(
        body,
        vertices,
        labelled,
        vertices,
        [for (var i = 0; i < 4; i++) vertices[(i + 1) % 4]],
        [1, 2, 3, 4],
      );
    }

    final values = [for (final rank in ranks) _valueOfRank(body, rank)];
    final labelled = [
      for (var i = 0; i < faces.length; i++)
        DieFace(faces[i].points, faces[i].normal, [_label(body, values[i])]),
    ];
    return DieModel._(
      body,
      vertices,
      labelled,
      [for (final face in faces) face.normal],
      [for (final face in faces) face.points.first],
      values,
    );
  }

  static int _valueOfRank(DieBody body, int rank) => switch (body) {
    DieBody.d100Tens => rank * 10,
    DieBody.d100Units => rank,
    _ => rank + 1,
  };

  static String _label(DieBody body, int value) => switch (body) {
    DieBody.d100Tens => value == 0 ? '00' : '$value',
    DieBody.d10 => value == 10 ? '0' : '$value',
    _ => '$value',
  };

  /// Ranks 0..n-1 such that opposite faces add up to n-1.
  static List<int> _antipodalRanks(List<Vector3> normals) {
    final ranks = List<int>.filled(normals.length, -1);
    var next = 0;
    for (var i = 0; i < normals.length; i++) {
      if (ranks[i] >= 0) continue;
      final opposite = normals.indexWhere(
        (n) => (n + normals[i]).length2 < 1e-6,
      );
      ranks[i] = next;
      if (opposite >= 0) ranks[opposite] = normals.length - 1 - next;
      next++;
    }
    // Faces without an opposite (d4) keep consecutive ranks.
    return ranks;
  }

  static (List<Vector3>, List<DieFace>) _fromNormals(
    List<Vector3> vertices,
    List<Vector3> faceNormals,
    double? circumradius,
  ) {
    final scaled = circumradius == null
        ? vertices
        : [for (final v in vertices) v.normalized()..scale(circumradius)];
    final faces = <DieFace>[];
    for (final raw in faceNormals) {
      final n = raw.normalized();
      final top = scaled.map((v) => v.dot(n)).reduce(math.max);
      final points = [
        for (final v in scaled)
          if (v.dot(n) > top - 1e-4) v,
      ];
      faces.add(DieFace(_counterClockwise(points, n), n, const []));
    }
    return (scaled, faces);
  }

  static List<Vector3> _counterClockwise(List<Vector3> points, Vector3 n) {
    final center = Vector3.zero();
    for (final p in points) {
      center.add(p);
    }
    center.scale(1 / points.length);
    final e1 = (points.first - center)..normalize();
    final e2 = n.cross(e1);
    double angle(Vector3 p) {
      final d = p - center;
      final a = math.atan2(d.dot(e2), d.dot(e1));
      return a < -1e-9 ? a + 2 * math.pi : a;
    }

    return [...points]..sort((a, b) => angle(a).compareTo(angle(b)));
  }

  static List<Vector3> _tetrahedron() => [
    Vector3(1, 1, 1),
    Vector3(1, -1, -1),
    Vector3(-1, 1, -1),
    Vector3(-1, -1, 1),
  ];

  static List<Vector3> _cube() => [
    for (final x in [-0.5, 0.5])
      for (final y in [-0.5, 0.5])
        for (final z in [-0.5, 0.5]) Vector3(x, y, z),
  ];

  static final _cubeNormals = [
    Vector3(0, 1, 0),
    Vector3(1, 0, 0),
    Vector3(0, 0, 1),
    Vector3(0, -1, 0),
    Vector3(-1, 0, 0),
    Vector3(0, 0, -1),
  ];

  static List<Vector3> _octahedron() => [
    Vector3(1, 0, 0),
    Vector3(-1, 0, 0),
    Vector3(0, 1, 0),
    Vector3(0, -1, 0),
    Vector3(0, 0, 1),
    Vector3(0, 0, -1),
  ];

  static final _octahedronNormals = [
    for (final x in [1.0, -1.0])
      for (final y in [1.0, -1.0])
        for (final z in [1.0, -1.0]) Vector3(x, y, z),
  ];

  static final _phi = (1 + math.sqrt(5)) / 2;

  static List<Vector3> _icosahedron() => [
    for (final a in [-1.0, 1.0])
      for (final b in [-_phi, _phi]) ...[
        Vector3(a, b, 0),
        Vector3(0, a, b),
        Vector3(b, 0, a),
      ],
  ];

  static List<Vector3> _dodecahedron() => [
    for (final x in [-1.0, 1.0])
      for (final y in [-1.0, 1.0])
        for (final z in [-1.0, 1.0]) Vector3(x, y, z),
    for (final a in [-_phi, _phi])
      for (final b in [-1 / _phi, 1 / _phi]) ...[
        Vector3(0, a, b),
        Vector3(a, b, 0),
        Vector3(b, 0, a),
      ],
  ];

  // Face centres of each solid point at the vertices of its dual.
  static final _icosahedronNormals = _dodecahedron();
  static final _dodecahedronNormals = _icosahedron();

  /// Pentagonal trapezohedron: two apexes over a zig-zag ring of ten
  /// vertices. The apex height keeps every kite planar.
  static (List<Vector3>, List<DieFace>) _trapezohedron(double circumradius) {
    const ring = 0.105;
    final cos36 = math.cos(math.pi / 5);
    final apex = ring * (1 + cos36) / (1 - cos36);
    final scale = circumradius / math.max(apex, 1);
    Vector3 around(int k) {
      final angle = k * math.pi / 5;
      return Vector3(math.cos(angle), k.isEven ? ring : -ring, math.sin(angle))
        ..scale(scale);
    }

    final top = Vector3(0, apex * scale, 0);
    final bottom = Vector3(0, -apex * scale, 0);
    final vertices = [top, bottom, for (var k = 0; k < 10; k++) around(k)];
    final faces = <DieFace>[];
    for (var j = 0; j < 5; j++) {
      for (final (tip, first) in [(top, 2 * j), (bottom, 2 * j + 1)]) {
        final kite = [tip, around(first), around(first + 1), around(first + 2)];
        final normal = _outwardNormal(kite);
        final ordered = _counterClockwise(kite, normal);
        // Keep the apex first: it is the corner the label reads toward and
        // the reference the alignment frame uses.
        final start = ordered.indexWhere((p) => (p - tip).length2 < 1e-12);
        faces.add(
          DieFace(
            [...ordered.sublist(start), ...ordered.sublist(0, start)],
            normal,
            const [],
          ),
        );
      }
    }
    return (vertices, faces);
  }

  static Vector3 _outwardNormal(List<Vector3> points) {
    final n = (points[1] - points[0]).cross(points[2] - points[0])..normalize();
    final center = Vector3.zero();
    for (final p in points) {
      center.add(p);
    }
    return n.dot(center) < 0 ? -n : n;
  }
}
