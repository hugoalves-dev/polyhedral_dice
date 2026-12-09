import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:polyhedral_dice/polyhedral_dice.dart';

void main() {
  DiceSimulationRequest request(
    List<DieBody> bodies, {
    List<int>? values,
    int seed = 7,
  }) => DiceSimulationRequest(
    bodies: bodies,
    launches: scatterDice(bodies.length, math.Random(seed)),
    values: values,
  );

  void expectShows(DiceRecording recording, List<int> values) {
    final last = recording.frameCount - 1;
    for (var i = 0; i < recording.bodies.length; i++) {
      final model = DieModel.of(recording.bodies[i]);
      final rotation = recording.poseAt(last, i).$2;
      expect(
        model.valueAt(rotation * recording.alignmentOf(i)),
        values[i],
        reason: 'die $i (${recording.bodies[i]})',
      );
    }
    expect(recording.values, values);
  }

  test('forced rolls land every die type on the requested value', () async {
    final random = math.Random(3);
    for (final body in DieBody.values) {
      final bodies = List.filled(12, body);
      final model = DieModel.of(body);
      final values = [
        for (final _ in bodies)
          model.values[random.nextInt(model.featureCount)],
      ];
      final recording = await runDiceSimulation(
        request(bodies, values: values),
      );
      expect(recording.steps, greaterThan(10));
      expectShows(recording, values);
    }
  });

  test('natural rolls report what physics landed on', () async {
    final recording = await runDiceSimulation(
      request(List.filled(10, DieBody.d20)),
    );
    final last = recording.frameCount - 1;
    for (var i = 0; i < 10; i++) {
      expect(recording.alignmentOf(i).w.abs(), closeTo(1, 1e-6));
      expect(
        recording.values[i],
        DieModel.of(DieBody.d20).valueAt(recording.poseAt(last, i).$2),
      );
    }
  });

  test('the same launch always records the same roll', () async {
    final a = await runDiceSimulation(request(List.filled(30, DieBody.d6)));
    final b = await runDiceSimulation(request(List.filled(30, DieBody.d6)));
    expect(b.frameCount, a.frameCount);
    expect(b.poses, a.poses);
  });

  test('yielding to the event loop records the very same roll', () async {
    final bodies = List.filled(40, DieBody.d20);
    final plain = await runDiceSimulation(request(bodies));
    var ticks = 0;
    final ticker = Stream.periodic(Duration.zero).listen((_) => ticks++);
    final yielding = await runDiceSimulation(
      request(bodies),
      yieldInterval: Duration.zero,
    );
    await ticker.cancel();
    expect(yielding.poses, plain.poses);
    expect(yielding.values, plain.values);
    expect(ticks, greaterThan(0), reason: 'other work ran mid-simulation');
  });

  test('large piles still land on the requested values', () async {
    final values = [for (var i = 0; i < 200; i++) 1 + i % 6];
    final recording = await runDiceSimulation(
      request(List.filled(200, DieBody.d6), values: values),
    );
    expectShows(recording, values);
  });

  test('crowded narrow tables keep every die inside the walls', () async {
    // 99 d100 on the table a phone-sized DiceView sets up: the launch
    // layers stack far above the walls.
    final (halfWidth, halfDepth) = visibleTable(1.27);
    final bodies = [
      for (var i = 0; i < 99; i++) ...[DieBody.d100Tens, DieBody.d100Units],
    ];
    final recording = await runDiceSimulation(
      DiceSimulationRequest(
        bodies: bodies,
        launches: scatterDice(
          bodies.length,
          math.Random(3),
          halfWidth: halfWidth,
          halfDepth: halfDepth,
        ),
        halfWidth: halfWidth,
        halfDepth: halfDepth,
      ),
    );
    final last = recording.frameCount - 1;
    for (var i = 0; i < bodies.length; i++) {
      final (position, _) = recording.poseAt(last, i);
      expect(position.y, greaterThan(0), reason: 'die $i fell through');
      expect(position.x.abs(), lessThan(halfWidth), reason: 'die $i x');
      expect(position.z.abs(), lessThan(halfDepth), reason: 'die $i z');
    }
    expect(recording.settled, isTrue);
  });

  test('simulateDice runs off the calling isolate', () async {
    final recording = await simulateDice(
      request(List.filled(5, DieBody.d8), values: [1, 2, 3, 4, 5]),
    );
    expectShows(recording, [1, 2, 3, 4, 5]);
  });
}
