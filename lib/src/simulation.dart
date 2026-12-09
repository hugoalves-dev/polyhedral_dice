import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_scene_rapier/flutter_scene_rapier.dart';
import 'package:scene/physics.dart';
import 'package:vector_math/vector_math.dart';

import 'die_model.dart';

/// Physics steps per simulated second; playback runs at the same rate.
const diceStepsPerSecond = 60;

/// Everything a background isolate needs to simulate one roll.
///
/// Only plain data, so it crosses isolate boundaries.
@immutable
class DiceSimulationRequest {
  DiceSimulationRequest({
    required this.bodies,
    required this.launches,
    this.values,
    this.halfWidth = 6,
    this.halfDepth = 4.5,
    this.maxSteps = 1200,
    this.settleSteps = 24,
  }) {
    if (launches.length != bodies.length * 9) {
      throw ArgumentError.value(launches.length, 'launches', 'Need 9 per body');
    }
    if (values != null && values!.length != bodies.length) {
      throw ArgumentError.value(values, 'values', 'Need one value per body');
    }
  }

  /// [DieBody] of each die.
  final List<DieBody> bodies;

  /// Position, linear velocity and angular velocity of each die, 9 doubles.
  final Float64List launches;

  /// The value each die must show, or null to keep what physics lands on.
  final List<int>? values;

  /// Half extents of the walled table the dice land on.
  final double halfWidth;
  final double halfDepth;

  /// Upper bound on simulated steps; piles that never settle stop here.
  final int maxSteps;

  /// Consecutive calm steps that count as settled.
  final int settleSteps;
}

/// A finished roll: one pose per die per physics step, ready to play back.
@immutable
class DiceRecording {
  const DiceRecording({
    required this.bodies,
    required this.frameCount,
    required this.poses,
    required this.alignments,
    required this.values,
    required this.settled,
    required this.simulationTime,
  });

  final List<DieBody> bodies;

  /// Recorded frames, the launch pose included.
  final int frameCount;

  /// `frameCount * bodies.length * 7` floats: translation xyz then rotation
  /// quaternion xyzw, frame by frame.
  final Float32List poses;

  /// Mesh-only rotation per die (xyzw) that relabels its landed face.
  final Float32List alignments;

  /// The value each die shows at rest.
  final List<int> values;

  /// Whether every die came to rest before [DiceSimulationRequest.maxSteps].
  final bool settled;

  /// Time spent simulating, measured inside the worker.
  final Duration simulationTime;

  /// Physics steps simulated.
  int get steps => frameCount - 1;

  /// Pose of [body] at [frame].
  (Vector3, Quaternion) poseAt(int frame, int body) {
    final i = (frame * bodies.length + body) * 7;
    return (
      Vector3(poses[i], poses[i + 1], poses[i + 2]),
      Quaternion(poses[i + 3], poses[i + 4], poses[i + 5], poses[i + 6]),
    );
  }

  /// The mesh rotation of [body].
  Quaternion alignmentOf(int body) => Quaternion(
    alignments[body * 4],
    alignments[body * 4 + 1],
    alignments[body * 4 + 2],
    alignments[body * 4 + 3],
  );
}

/// How long the web simulation runs before letting the browser draw a frame.
const _webYieldInterval = Duration(milliseconds: 8);

/// Simulates [request] off the UI thread.
///
/// Native platforms use a background isolate. The web has no isolates, so
/// the simulation runs on the UI thread in slices of a few milliseconds,
/// letting the page keep rendering between them.
Future<DiceRecording> simulateDice(DiceSimulationRequest request) => kIsWeb
    ? runDiceSimulation(request, yieldInterval: _webYieldInterval)
    : compute(runDiceSimulation, request, debugLabel: 'polyhedral_dice');

/// Simulates [request] on the calling isolate.
///
/// Rapier runs to rest, every pose is recorded, and each die then gets the
/// mesh rotation that shows its requested value where its landed face is.
/// With [yieldInterval], the loop returns to the event loop whenever it has
/// run that long, so other work (such as rendering) can proceed; the
/// recording is identical either way.
Future<DiceRecording> runDiceSimulation(
  DiceSimulationRequest request, {
  Duration? yieldInterval,
}) async {
  await RapierWorld.ensureInitialized();
  final watch = Stopwatch()..start();
  final world = RapierWorld(gravity: Vector3(0, -9.81, 0));
  try {
    final count = request.bodies.length;
    var highest = 0.0;
    for (var i = 0; i < count; i++) {
      highest = math.max(highest, request.launches[i * 9 + 1]);
    }
    _addArena(
      world,
      request.halfWidth,
      request.halfDepth,
      // Enclose every launch with room to tumble, so no die leaves the table.
      math.max(_minArenaHeight, highest + _lidClearance),
    );
    final handles = [
      for (var i = 0; i < count; i++)
        _addDie(world, request.bodies[i], request.launches, i),
    ];

    final dt = 1 / diceStepsPerSecond;
    final poses = Float32List((request.maxSteps + 1) * count * 7);
    var frames = 0;
    void record() {
      var offset = frames * count * 7;
      for (final handle in handles) {
        final (t, q) = world.readBodyPose(handle);
        poses
          ..[offset++] = t.x
          ..[offset++] = t.y
          ..[offset++] = t.z
          ..[offset++] = q.x
          ..[offset++] = q.y
          ..[offset++] = q.z
          ..[offset++] = q.w;
      }
      frames++;
    }

    record();
    var calm = 0;
    final slice = Stopwatch()..start();
    while (frames <= request.maxSteps && calm < request.settleSteps) {
      if (yieldInterval != null && slice.elapsed >= yieldInterval) {
        await Future<void>.delayed(Duration.zero);
        slice.reset();
      }
      world.step(dt);
      record();
      calm = handles.every((h) => _isCalm(world, h)) ? calm + 1 : 0;
    }

    final alignments = Float32List(count * 4);
    final values = List<int>.filled(count, 0);
    for (var i = 0; i < count; i++) {
      final model = DieModel.of(request.bodies[i]);
      final rotation = world.readBodyPose(handles[i]).$2;
      final landed = model.topIndex(rotation);
      final wanted = request.values?[i];
      final alignment = wanted == null
          ? Quaternion.identity()
          : model.alignment(wanted, landed);
      values[i] = wanted ?? model.valueOf(landed);
      alignments.setAll(i * 4, [
        alignment.x,
        alignment.y,
        alignment.z,
        alignment.w,
      ]);
    }

    return DiceRecording(
      bodies: request.bodies,
      frameCount: frames,
      poses: Float32List.sublistView(poses, 0, frames * count * 7),
      alignments: alignments,
      values: values,
      settled: calm >= request.settleSteps,
      simulationTime: watch.elapsed,
    );
  } finally {
    world.dispose();
  }
}

bool _isCalm(RapierWorld world, int handle) =>
    world.isBodySleeping(handle) ||
    (world.readBodyLinearVelocity(handle).length2 < 0.04 &&
        world.readBodyAngularVelocity(handle).length2 < 0.3);

/// Wall height of a roll whose dice all start low.
const _minArenaHeight = 4.2;

/// Space between the highest launched die and the lid.
const _lidClearance = 2.0;

/// A floor, four walls and a lid: a closed box, so dice launched in tall
/// stacks or knocked upwards by the pile always come back to the floor.
void _addArena(
  RapierWorld world,
  double halfWidth,
  double halfDepth,
  double height,
) {
  void box(Vector3 center, Vector3 half, PhysicsMaterial material) {
    final body = world.createBody(
      target: SimplePoseTarget(translation: center),
      type: BodyType.fixed,
    );
    world.createColliders(
      body,
      BoxShape(halfExtents: half),
      material: material,
    );
  }

  const floor = PhysicsMaterial(friction: 0.55, restitution: 0.2);
  const wall = PhysicsMaterial(friction: 0.2, restitution: 0.3);
  final halfHeight = height / 2 + 0.2;
  box(Vector3(0, -0.1, 0), Vector3(halfWidth, 0.1, halfDepth), floor);
  box(
    Vector3(0, height + 0.1, 0),
    Vector3(halfWidth + 0.2, 0.1, halfDepth + 0.2),
    wall,
  );
  for (final side in [-1.0, 1.0]) {
    box(
      Vector3(side * (halfWidth + 0.1), height / 2, 0),
      Vector3(0.1, halfHeight, halfDepth + 0.2),
      wall,
    );
    box(
      Vector3(0, height / 2, side * (halfDepth + 0.1)),
      Vector3(halfWidth + 0.2, halfHeight, 0.1),
      wall,
    );
  }
}

int _addDie(RapierWorld world, DieBody body, Float64List launches, int i) {
  final o = i * 9;
  final handle = world.createBody(
    target: SimplePoseTarget(
      translation: Vector3(launches[o], launches[o + 1], launches[o + 2]),
    ),
    type: BodyType.dynamic_,
    additionalMass: 1,
  );
  world
    ..setBodyLinearVelocity(
      handle,
      Vector3(launches[o + 3], launches[o + 4], launches[o + 5]),
    )
    ..setBodyAngularVelocity(
      handle,
      Vector3(launches[o + 6], launches[o + 7], launches[o + 8]),
    )
    ..setBodyLinearDamping(handle, 0.16)
    ..setBodyAngularDamping(handle, 0.2)
    ..setBodyCcdEnabled(handle, true);
  final model = DieModel.of(body);
  final shape = body == DieBody.d6
      ? BoxShape(halfExtents: Vector3.all(0.5))
      : ConvexHullShape(points: _pack(model.vertices));
  world.createColliders(
    handle,
    shape,
    material: const PhysicsMaterial(
      friction: 0.55,
      restitution: 0.08,
      density: 1,
    ),
  );
  return handle;
}

Float32List _pack(List<Vector3> points) {
  final data = Float32List(points.length * 3);
  for (var i = 0; i < points.length; i++) {
    data
      ..[i * 3] = points[i].x
      ..[i * 3 + 1] = points[i].y
      ..[i * 3 + 2] = points[i].z;
  }
  return data;
}

/// Scatters [count] dice over a [halfWidth] x [halfDepth] table in stacked
/// layers and gives each a random toss. Returns the 9-double launch layout
/// [DiceSimulationRequest.launches] expects.
Float64List scatterDice(
  int count,
  math.Random random, {
  double halfWidth = 6,
  double halfDepth = 4.5,
}) {
  const spacing = 1.5;
  final columns = math.max(
    1,
    math.min(count, (2 * halfWidth / spacing).floor()),
  );
  final rows = math.max(
    1,
    math.min((count / columns).ceil(), (2 * halfDepth / spacing).floor()),
  );
  final perLayer = columns * rows;
  double centered(double scale) => (random.nextDouble() - 0.5) * scale;
  final launches = Float64List(count * 9);
  for (var i = 0; i < count; i++) {
    final slot = i % perLayer;
    launches.setAll(i * 9, [
      (slot % columns - (columns - 1) / 2) * spacing,
      0.9 + i ~/ perLayer * 1.4,
      (slot ~/ columns - (rows - 1) / 2) * spacing,
      centered(2.4),
      0.7 + random.nextDouble() * 0.8,
      centered(2.4),
      centered(12),
      centered(12),
      centered(12),
    ]);
  }
  return launches;
}

/// Where dice enter the table and how hard they are thrown, for
/// [throwDice] and [DiceController].
///
/// Points are as the [DiceView] shows the table: `-1` and `1` are its left
/// and right edges for x, and its top (far) and bottom (near) edges for z.
/// Dice start just inside the edge nearest [originX], [originZ] and fly
/// toward [targetX], [targetZ].
@immutable
class DiceThrow {
  const DiceThrow({
    required this.originX,
    required this.originZ,
    this.targetX = 0,
    this.targetZ = 0,
    this.speed = 6,
    this.spin = 14,
    this.variation = 0.35,
  }) : assert(speed > 0),
       assert(spin >= 0),
       assert(variation >= 0 && variation < 1);

  /// Thrown from the left edge toward the middle.
  static const left = DiceThrow(originX: -1, originZ: 0);

  /// Thrown from the right edge toward the middle.
  static const right = DiceThrow(originX: 1, originZ: 0);

  /// Thrown from the far edge, the top of the view, toward the middle.
  static const top = DiceThrow(originX: 0, originZ: -1);

  /// Thrown from the near edge, the bottom of the view, toward the middle.
  static const bottom = DiceThrow(originX: 0, originZ: 1);

  final double originX;
  final double originZ;
  final double targetX;
  final double targetZ;

  /// Horizontal launch speed, in table units per second.
  final double speed;

  /// Largest random spin, in radians per second, on top of the forward
  /// tumble.
  final double spin;

  /// Share by which each die's speed and heading vary from the others.
  final double variation;
}

/// Distance kept between a thrown die's center and the walls.
const _throwInset = 0.8;

/// Lines up [count] dice just inside the edge [launch] names and throws
/// them across a [halfWidth] x [halfDepth] table. Returns the 9-double launch
/// layout [DiceSimulationRequest.launches] expects.
///
/// Dice start in a loose handful: a few abreast, then up to three layers,
/// and only then rows further in, so a big pool never stacks into a tower.
Float64List throwDice(
  int count,
  math.Random random,
  DiceThrow launch, {
  double halfWidth = 6,
  double halfDepth = 4.5,
}) {
  const spacing = 1.5;
  const maxLayers = 3;
  final innerX = math.max(0.0, halfWidth - _throwInset);
  final innerZ = math.max(0.0, halfDepth - _throwInset);
  // The view looks at the table mirrored: world +x is the view's left.
  final startX = -launch.originX.clamp(-1.0, 1.0) * innerX;
  final startZ = launch.originZ.clamp(-1.0, 1.0) * innerZ;

  var dirX = -launch.targetX.clamp(-1.0, 1.0) * innerX - startX;
  var dirZ = launch.targetZ.clamp(-1.0, 1.0) * innerZ - startZ;
  final length = math.sqrt(dirX * dirX + dirZ * dirZ);
  if (length < 1e-6) {
    dirX = 1;
    dirZ = 0;
  } else {
    dirX /= length;
    dirZ /= length;
  }
  // Across the throw.
  final sideX = -dirZ;
  final sideZ = dirX;

  // How far a ray from the start runs inside the table.
  double reach(double x, double z, double dx, double dz) {
    var t = double.infinity;
    if (dx.abs() > 1e-9) {
      t = math.min(t, ((dx > 0 ? innerX : -innerX) - x) / dx);
    }
    if (dz.abs() > 1e-9) {
      t = math.min(t, ((dz > 0 ? innerZ : -innerZ) - z) / dz);
    }
    return math.max(0, t);
  }

  final sideMin = -reach(startX, startZ, -sideX, -sideZ);
  final sideMax = reach(startX, startZ, sideX, sideZ);
  final forward = reach(startX, startZ, dirX, dirZ);
  final maxColumns = ((sideMax - sideMin) / spacing).floor() + 1;
  final columns = math.max(
    1,
    math.min(maxColumns, math.sqrt(count / maxLayers).ceil() + 1),
  );
  // Room for the stagger and jitter, so the last row stays inside.
  final maxRows = math.max(1, ((forward - 0.9) / spacing).floor() + 1);
  final rows = math.min(
    maxRows,
    math.max(1, (count / (columns * maxLayers)).ceil()),
  );
  final perLayer = columns * rows;
  // A pool that fills the table and stacks past [maxLayers] has no room to
  // fly; throwing it gently keeps the pile from churning for seconds.
  final crowd = math.min(1.0, maxLayers / (count / perLayer).ceil());
  final sideStart = (sideMin + sideMax) / 2 - (columns - 1) / 2 * spacing;

  double centered(double scale) => (random.nextDouble() - 0.5) * scale;
  double vary() => 1 + centered(2 * launch.variation);
  final launches = Float64List(count * 9);
  for (var i = 0; i < count; i++) {
    final slot = i % perLayer;
    // Jitter breaks up the grid; it stays well below the spacing, so dice
    // never start overlapping.
    final across = sideStart + (slot % columns) * spacing + centered(0.24);
    // Every other column starts half a row ahead, so dice leave as a
    // handful rather than a straight line.
    final stagger = (slot % columns).isOdd ? spacing / 2 : 0.0;
    final along = (slot ~/ columns) * spacing + stagger + centered(0.24).abs();
    // Dice that start further in have less table ahead, so they go slower;
    // a crowded pool then spreads out instead of churning for seconds.
    final room = forward <= 0 ? 1.0 : 1 - along / forward;
    final speed = launch.speed * crowd * vary() * room.clamp(0.25, 1.0);
    final drift = centered(launch.variation) * speed;
    final tumble = speed * 1.6;
    launches.setAll(i * 9, [
      startX + sideX * across + dirX * along,
      0.9 + i ~/ perLayer * 1.4,
      startZ + sideZ * across + dirZ * along,
      dirX * speed + sideX * drift,
      1.5 + random.nextDouble() * 2,
      dirZ * speed + sideZ * drift,
      dirZ * tumble + centered(launch.spin),
      centered(launch.spin),
      -dirX * tumble + centered(launch.spin),
    ]);
  }
  return launches;
}
