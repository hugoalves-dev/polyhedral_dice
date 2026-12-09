import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:polyhedral_dice/polyhedral_dice.dart';
import 'package:vector_math/vector_math.dart';

void main() {
  const halfWidth = 4.0;
  const halfDepth = 5.0;

  List<(Vector3, Vector3)> launchesOf(
    DiceThrow launch,
    int count, {
    int seed = 1,
  }) {
    final data = throwDice(
      count,
      math.Random(seed),
      launch,
      halfWidth: halfWidth,
      halfDepth: halfDepth,
    );
    return [
      for (var i = 0; i < count; i++)
        (
          Vector3(data[i * 9], data[i * 9 + 1], data[i * 9 + 2]),
          Vector3(data[i * 9 + 3], data[i * 9 + 4], data[i * 9 + 5]),
        ),
    ];
  }

  void expectInside(Vector3 position) {
    expect(position.x.abs(), lessThan(halfWidth));
    expect(position.z.abs(), lessThan(halfDepth));
    expect(position.y, greaterThan(0));
  }

  // Where a point on the table shows up in the view, -1 to 1 on each axis.
  final view = diceCamera().getViewTransform(
    const Size(halfWidth * 100, halfDepth * 100),
  );
  Vector2 onScreen(Vector3 point) {
    final clip = view.transform(Vector4(point.x, 0.5, point.z, 1));
    return Vector2(clip.x / clip.w, clip.y / clip.w);
  }

  // Screen direction of travel over the first tenth of a second.
  Vector2 heading((Vector3, Vector3) launch) =>
      onScreen(launch.$1 + launch.$2 * 0.1) - onScreen(launch.$1);

  test('each edge throws from its own side of the view toward the middle', () {
    for (final (launch, axis, sign) in [
      (DiceThrow.left, 0, -1.0),
      (DiceThrow.right, 0, 1.0),
      (DiceThrow.top, 1, 1.0),
      (DiceThrow.bottom, 1, -1.0),
    ]) {
      for (final die in launchesOf(launch, 6)) {
        expectInside(die.$1);
        expect(onScreen(die.$1)[axis] * sign, greaterThan(0.3));
        expect(heading(die)[axis] * sign, lessThan(0));
      }
    }
  });

  test('a custom origin and target set where dice enter and head', () {
    const launch = DiceThrow(originX: -1, originZ: -1, targetX: 1, targetZ: 1);
    for (final die in launchesOf(launch, 4)) {
      expectInside(die.$1);
      final start = onScreen(die.$1);
      expect(start.x, lessThan(0));
      expect(start.y, greaterThan(0));
      expect(heading(die).x, greaterThan(0));
      expect(heading(die).y, lessThan(0));
    }
  });

  test('thrown dice neither overlap nor move alike', () {
    final launches = launchesOf(DiceThrow.left, 40);
    for (var i = 0; i < launches.length; i++) {
      expectInside(launches[i].$1);
      for (var j = i + 1; j < launches.length; j++) {
        expect(
          launches[i].$1.distanceTo(launches[j].$1),
          greaterThan(1.2),
          reason: 'dice $i and $j spawn on top of each other',
        );
        expect(
          launches[i].$2.distanceTo(launches[j].$2),
          greaterThan(0.01),
          reason: 'dice $i and $j share a velocity',
        );
      }
    }
  });

  Future<DiceRecording> simulate(
    List<DieBody> bodies,
    DiceThrow launch, {
    List<int>? values,
    int seed = 5,
  }) => runDiceSimulation(
    DiceSimulationRequest(
      bodies: bodies,
      launches: throwDice(
        bodies.length,
        math.Random(seed),
        launch,
        halfWidth: halfWidth,
        halfDepth: halfDepth,
      ),
      values: values,
      halfWidth: halfWidth,
      halfDepth: halfDepth,
    ),
  );

  void expectSettledInside(DiceRecording recording) {
    expect(recording.settled, isTrue);
    final last = recording.frameCount - 1;
    for (var i = 0; i < recording.bodies.length; i++) {
      expectInside(recording.poseAt(last, i).$1);
    }
  }

  test('thrown dice travel across the table and settle on the '
      'requested faces', () async {
    const bodies = [DieBody.d6, DieBody.d20, DieBody.d8, DieBody.d100Tens];
    final values = [4, 17, 2, 30];
    final recording = await simulate(bodies, DiceThrow.left, values: values);
    expectSettledInside(recording);
    final last = recording.frameCount - 1;
    for (var i = 0; i < bodies.length; i++) {
      final model = DieModel.of(bodies[i]);
      final (start, _) = recording.poseAt(0, i);
      final (end, rotation) = recording.poseAt(last, i);
      expect(
        onScreen(end).x - onScreen(start).x,
        greaterThan(0.3),
        reason: 'die $i barely moved',
      );
      expect(model.valueAt(rotation * recording.alignmentOf(i)), values[i]);
    }
    expect(recording.values, values);
  });

  test('a single thrown die settles in a few seconds', () async {
    final recording = await simulate(const [DieBody.d20], DiceThrow.right);
    expectSettledInside(recording);
    expect(recording.steps, lessThan(360));
  });

  test('a crowded throw keeps every die inside and settles', () async {
    final bodies = [
      for (var i = 0; i < 99; i++) ...[DieBody.d100Tens, DieBody.d100Units],
      for (var i = 0; i < 99; i++) DieBody.d20,
    ];
    final recording = await simulate(bodies, DiceThrow.left, seed: 3);
    expectSettledInside(recording);
  });
}
