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
