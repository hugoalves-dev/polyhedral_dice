import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'dice_textures.dart';
import 'die_model.dart';
import 'simulation.dart';

/// Timing of one roll, for showing or measuring performance.
@immutable
class DiceRollStats {
  const DiceRollStats({
    required this.simulationTime,
    required this.waitTime,
    required this.steps,
    required this.settled,
    required this.bodyCount,
    required this.totalTime,
  });

  /// Time the worker spent simulating.
  final Duration simulationTime;

  /// Time from [DiceController.roll] until playback could start, isolate
  /// hand-off included. The UI keeps rendering during it.
  final Duration waitTime;

  /// Physics steps simulated, one per played-back frame.
  final int steps;

  /// Whether every die came to rest before the step limit.
  final bool settled;

  /// Physical dice rolled; a d100 result takes two.
  final int bodyCount;

  /// Time from [DiceController.roll] until the dice stopped on screen.
  final Duration totalTime;
}

/// The outcome of [DiceController.roll].
@immutable
class DiceRollResult {
  const DiceRollResult({
    required this.type,
    required this.results,
    required this.stats,
  });

  final DieType type;

  /// One 1-based result per die, in roll order.
  final List<int> results;

  final DiceRollStats stats;

  /// Sum of [results].
  int get total => results.fold(0, (sum, value) => sum + value);
}

/// Starts rolls on a [DiceView] and reports their results.
///
/// Physics runs on a background isolate before the dice appear, so the UI
/// never stalls; [DiceView] then plays the recorded roll back.
class DiceController extends ChangeNotifier {
  DiceController({math.Random? random})
    : _random = random ?? math.Random.secure();

  final math.Random _random;
  _DiceViewState? _view;
  DiceRollResult? _lastResult;
  int _rolls = 0;
  bool _rolling = false;

  /// Whether a roll is simulating or playing back.
  bool get isRolling => _rolling;

  /// The most recent completed roll.
  DiceRollResult? get lastResult => _lastResult;

  /// Rolls [count] dice of [type].
  ///
  /// With [results], each die lands on the given 1-based value, like values
  /// fetched from a true random source; without them, physics decides. A
  /// new roll replaces one still playing.
  Future<DiceRollResult> roll(
    DieType type, {
    int count = 1,
    List<int>? results,
  }) async {
    if (count < 1) throw RangeError.value(count, 'count', 'Must be positive');
    if (results != null && results.length != count) {
      throw ArgumentError.value(results, 'results', 'Need one per die');
    }
    final watch = Stopwatch()..start();
    final roll = ++_rolls;
    _rolling = true;
    notifyListeners();

    final bodies = [for (var i = 0; i < count; i++) ...type.bodies];
    final (halfWidth, halfDepth) = _view?._arena ?? (6.0, 4.5);
    final recording = await simulateDice(
      DiceSimulationRequest(
        bodies: bodies,
        launches: scatterDice(
          bodies.length,
          _random,
          halfWidth: halfWidth,
          halfDepth: halfDepth,
        ),
        values: results == null
            ? null
            : [for (final result in results) ...type.bodyValues(result)],
        halfWidth: halfWidth,
        halfDepth: halfDepth,
      ),
    );
    final waitTime = watch.elapsed;
    await _view?._play(recording);

    final perResult = type.bodies.length;
    final result = DiceRollResult(
      type: type,
      results: [
        for (var i = 0; i < count; i++)
          type.resultOf(
            recording.values.sublist(i * perResult, (i + 1) * perResult),
          ),
      ],
      stats: DiceRollStats(
        simulationTime: recording.simulationTime,
        waitTime: waitTime,
        steps: recording.steps,
        settled: recording.settled,
        bodyCount: bodies.length,
        totalTime: watch.elapsed,
      ),
    );
    if (roll == _rolls) {
      _rolling = false;
      _lastResult = result;
      notifyListeners();
    }
    return result;
  }
}

/// Renders the dice a [DiceController] rolls, on a table that fills the
/// widget.
///
/// Needs Flutter GPU: on Android set the
/// `io.flutter.embedding.android.EnableFlutterGPU` manifest flag, and on iOS
/// `FLTEnableFlutterGPU` in Info.plist.
class DiceView extends StatefulWidget {
  const DiceView({
    super.key,
    required this.controller,
    this.style = const DiceStyle(),
    this.tableColor = const Color(0xFF1A1229),
    this.onFrame,
  });

  final DiceController controller;
  final DiceStyle style;
  final Color tableColor;

  /// Called every rendered frame with the time since the previous one.
  final void Function(Duration elapsed, double deltaSeconds)? onFrame;

  @override
  State<DiceView> createState() => _DiceViewState();
}

class _DiceViewState extends State<DiceView> {
  static const _halfDepth = 3.6;

  final _scene = Scene();
  final _meshes = <DieBody, Future<Mesh>>{};
  final _dice = <Node>[];
  Node? _table;
  bool _ready = false;
  (double, double) _arena = (6, _halfDepth);
  DiceRecording? _recording;
  Duration? _start;
  Completer<void>? _playing;

  @override
  void initState() {
    super.initState();
    widget.controller._view = this;
    Scene.initializeStaticResources().then((_) {
      if (mounted) setState(() => _ready = true);
    });
  }

  @override
  void didUpdateWidget(DiceView old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      if (old.controller._view == this) old.controller._view = null;
      widget.controller._view = this;
    }
  }

  @override
  void dispose() {
    if (widget.controller._view == this) widget.controller._view = null;
    _finishPlayback();
    super.dispose();
  }

  void _resize(Size size) {
    final aspect = size.height == 0 ? 1.0 : size.width / size.height;
    final halfWidth = (_halfDepth * aspect * 1.3).clamp(2.4, 8.0);
    if (_arena.$1 == halfWidth && _table != null) return;
    _arena = (halfWidth, _halfDepth);
    if (_table != null) _scene.remove(_table!);
    _table = Node(
      name: 'table',
      localTransform: vm.Matrix4.translation(vm.Vector3(0, -0.1, 0)),
      mesh: Mesh(
        CuboidGeometry(vm.Vector3(halfWidth * 2, 0.2, _halfDepth * 2)),
        UnlitMaterial()
          ..baseColorFactor = _rgba(widget.tableColor)
          ..vertexColorWeight = 0,
      ),
    );
    _scene.add(_table!);
  }

  Future<void> _play(DiceRecording recording) async {
    _finishPlayback();
    final meshes = await Future.wait([
      for (final body in recording.bodies) _meshFor(body),
    ]);
    if (!mounted) return;
    for (final node in _dice) {
      _scene.remove(node);
    }
    _dice.clear();
    for (var i = 0; i < recording.bodies.length; i++) {
      final node = Node(name: 'die-$i')
        ..add(
          Node(
            mesh: meshes[i],
            localTransform: vm.Matrix4.compose(
              vm.Vector3.zero(),
              recording.alignmentOf(i),
              vm.Vector3.all(1),
            ),
          ),
        );
      _dice.add(node);
      _scene.add(node);
    }
    _recording = recording;
    _start = null;
    _showFrame(0);
    final playing = _playing = Completer<void>();
    return playing.future;
  }

  void _finishPlayback() {
    final recording = _recording;
    if (recording != null) _showFrame((recording.frameCount - 1).toDouble());
    _recording = null;
    final playing = _playing;
    _playing = null;
    if (playing != null && !playing.isCompleted) playing.complete();
  }

  void _onTick(Duration elapsed, double deltaSeconds) {
    widget.onFrame?.call(elapsed, deltaSeconds);
    final recording = _recording;
    if (recording == null) return;
    final start = _start ??= elapsed;
    final frame = (elapsed - start).inMicroseconds / 1e6 * diceStepsPerSecond;
    if (frame >= recording.frameCount - 1) {
      _finishPlayback();
      return;
    }
    _showFrame(frame);
  }

  void _showFrame(double frame) {
    final recording = _recording;
    if (recording == null) return;
    final first = frame.floor().clamp(0, recording.frameCount - 1);
    final second = math.min(first + 1, recording.frameCount - 1);
    final t = frame - first;
    for (var i = 0; i < _dice.length; i++) {
      final (p0, q0) = recording.poseAt(first, i);
      final (p1, q1) = recording.poseAt(second, i);
      // Steps are 1/60 s apart, so a normalized lerp is as good as slerp.
      final sign = q0.dot(q1) < 0 ? -1.0 : 1.0;
      final rotation = vm.Quaternion(
        q0.x * (1 - t) + q1.x * t * sign,
        q0.y * (1 - t) + q1.y * t * sign,
        q0.z * (1 - t) + q1.z * t * sign,
        q0.w * (1 - t) + q1.w * t * sign,
      )..normalize();
      _dice[i].localTransform = vm.Matrix4.compose(
        p0 * (1 - t) + p1 * t,
        rotation,
        vm.Vector3.all(1),
      );
    }
  }

  Future<Mesh> _meshFor(DieBody body) =>
      _meshes[body] ??= _buildMesh(DieModel.of(body));

  Future<Mesh> _buildMesh(DieModel model) async {
    final image = await paintDiceAtlas(model, widget.style);
    final Texture2D texture;
    try {
      texture = await Texture2D.fromImage(
        image,
        sampling: const TextureSampling(
          mipmaps: true,
          maxMipmapLevels: 4,
          maxAnisotropy: 2,
        ),
      );
    } finally {
      image.dispose();
    }
    final builder = GeometryBuilder(deduplicate: false);
    for (var i = 0; i < model.faces.length; i++) {
      final face = model.faces[i];
      final uvs = faceUvs(face, AtlasCell.of(i, model.faces.length));
      int vertex(int corner) {
        builder
          ..normal(face.normal)
          ..texCoord(uvs[corner]);
        return builder.addVertex(face.points[corner]);
      }

      final first = vertex(0);
      for (var corner = 1; corner < face.points.length - 1; corner++) {
        builder.addTriangle(first, vertex(corner), vertex(corner + 1));
      }
    }
    return Mesh(
      builder.build(),
      PhysicallyBasedMaterial()
        ..baseColorTexture = texture
        ..baseColorFactor = vm.Vector4.all(1)
        ..vertexColorWeight = 0
        ..metallicFactor = 0.08
        ..roughnessFactor = 0.38
        ..specular = 0.72
        ..specularColor = vm.Vector4(0.62, 0.53, 0.8, 1),
    );
  }

  static vm.Vector4 _rgba(Color color) =>
      vm.Vector4(color.r, color.g, color.b, color.a);

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const SizedBox.expand();
    return LayoutBuilder(
      builder: (context, constraints) {
        _resize(constraints.biggest);
        return SceneView(
          _scene,
          camera: PerspectiveCamera(
            position: vm.Vector3(0, 10.5, 6.2),
            target: vm.Vector3(0, 0, 0.4),
          ),
          onTick: _onTick,
          warmUp: true,
        );
      },
    );
  }
}
