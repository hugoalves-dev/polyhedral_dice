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
    required this.dice,
    required this.results,
    required this.stats,
  });

  /// The type of each die, in roll order.
  final List<DieType> dice;

  /// One 1-based result per die, in the order of [dice].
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
  /// With a [launch], dice are thrown in from that edge; without one they
  /// start scattered over the table.
  DiceController({math.Random? random, this.launch})
    : _random = random ?? math.Random.secure();

  final math.Random _random;

  /// Where dice enter and how hard they are thrown. Null scatters them over
  /// the table instead.
  final DiceThrow? launch;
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
  }) {
    if (count < 1) throw RangeError.value(count, 'count', 'Must be positive');
    return rollPool(List.filled(count, type), results: results);
  }

  /// Rolls a pool that may mix die types, such as two d6 and a d20.
  ///
  /// Works like [roll]; [results] holds one value per entry of [dice].
  /// Throws [DiceRendererUnavailableException] when an attached [DiceView]
  /// cannot render, for example on a device without Flutter GPU.
  Future<DiceRollResult> rollPool(
    List<DieType> dice, {
    List<int>? results,
  }) async {
    if (dice.isEmpty) throw ArgumentError.value(dice, 'dice', 'Is empty');
    if (results != null && results.length != dice.length) {
      throw ArgumentError.value(results, 'results', 'Need one per die');
    }
    final watch = Stopwatch()..start();
    final roll = ++_rolls;
    _rolling = true;
    notifyListeners();
    try {
      final bodies = [for (final type in dice) ...type.bodies];
      final (halfWidth, halfDepth) = _view?._arena ?? (6.0, 4.5);
      final recording = await simulateDice(
        DiceSimulationRequest(
          bodies: bodies,
          launches: launch == null
              ? scatterDice(
                  bodies.length,
                  _random,
                  halfWidth: halfWidth,
                  halfDepth: halfDepth,
                )
              : throwDice(
                  bodies.length,
                  _random,
                  launch!,
                  halfWidth: halfWidth,
                  halfDepth: halfDepth,
                ),
          values: results == null
              ? null
              : [
                  for (var i = 0; i < dice.length; i++)
                    ...dice[i].bodyValues(results[i]),
                ],
          halfWidth: halfWidth,
          halfDepth: halfDepth,
        ),
      );
      final waitTime = watch.elapsed;
      await _view?._play(recording);

      var offset = 0;
      final rolled = <int>[];
      for (final type in dice) {
        final parts = type.bodies.length;
        rolled.add(
          type.resultOf(recording.values.sublist(offset, offset + parts)),
        );
        offset += parts;
      }
      final result = DiceRollResult(
        dice: List.unmodifiable(dice),
        results: List.unmodifiable(rolled),
        stats: DiceRollStats(
          simulationTime: recording.simulationTime,
          waitTime: waitTime,
          steps: recording.steps,
          settled: recording.settled,
          bodyCount: bodies.length,
          totalTime: watch.elapsed,
        ),
      );
      if (roll == _rolls) _lastResult = result;
      return result;
    } finally {
      if (roll == _rolls) {
        _rolling = false;
        notifyListeners();
      }
    }
  }

  /// Jumps the roll on screen to its final frame. [roll] and [rollPool]
  /// complete right away.
  void skipAnimation() => _view?._finishPlayback();
}

/// Thrown when a [DiceView] cannot render, typically because Flutter GPU is
/// not available on the device or not enabled for the app.
class DiceRendererUnavailableException implements Exception {
  const DiceRendererUnavailableException(this.cause);

  final Object cause;

  @override
  String toString() => 'DiceRendererUnavailableException: $cause';
}

/// Renders the dice a [DiceController] rolls, on a table that fills the
/// widget.
///
/// With a null [tableColor] the table is invisible: the widget stays
/// transparent and the floor only shows the dice's shadows, so the dice
/// appear to land on whatever is behind the view.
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
    this.shadowColor = const Color(0xFF05020C),
    this.shadowOpacity = 0.55,
    this.onFrame,
  });

  final DiceController controller;
  final DiceStyle style;

  /// Opaque color of the table, or null for an invisible table that only
  /// catches shadows.
  final Color? tableColor;

  /// Color of the shadows on an invisible table.
  final Color shadowColor;

  /// Strength of the shadows on an invisible table, from 0 to 1.
  final double shadowOpacity;

  /// Called every rendered frame with the time since the previous one.
  final void Function(Duration elapsed, double deltaSeconds)? onFrame;

  @override
  State<DiceView> createState() => _DiceViewState();
}

/// Where the camera looks at the table from.
final _eye = vm.Vector3(0, 10.5, 6.8);
final _lookAt = vm.Vector3(0, 0, 1);
const _fovY = 45 * vm.degrees2Radians;

/// The camera every [DiceView] renders through.
@visibleForTesting
PerspectiveCamera diceCamera() =>
    PerspectiveCamera(fovRadiansY: _fovY, position: _eye, target: _lookAt);

/// Height of a resting die's center, the plane the visible table is fitted on.
const _restHeight = 0.5;

/// Room between the walls and the view's edges, so dice resting against a
/// wall stay in sight.
const _edgeMargin = 0.75;

/// The largest table, centered on the origin, that the camera sees whole in a
/// view of [aspect] (width / height). Perspective makes the near edge, at the
/// bottom of the view, the narrowest, so it sets the width; the depth is the
/// smaller of the distances to the near and far edges.
@visibleForTesting
(double, double) visibleTable(double aspect) {
  final forward = (_lookAt - _eye)..normalize();
  final right = vm.Vector3(1, 0, 0);
  final up = right.cross(forward)..normalize();
  if (up.y < 0) up.negate();
  final spread = math.tan(_fovY / 2);
  (double, double) hit(double screenY) {
    final ray = forward + up * (screenY * spread);
    final distance = (_eye.y - _restHeight) / -ray.y;
    return (distance, _eye.z + ray.z * distance);
  }

  final (nearDistance, nearZ) = hit(-1);
  final (_, farZ) = hit(1);
  final halfWidth = nearDistance * spread * aspect - _edgeMargin;
  final halfDepth = math.min(nearZ, -farZ) - _edgeMargin;
  return (halfWidth.clamp(2.4, 12.0), halfDepth);
}

class _DiceViewState extends State<DiceView> {
  late final Scene _scene;
  final _meshes = <DieBody, Future<Mesh>>{};
  final _dice = <Node>[];
  Node? _table;
  final _readiness = Completer<void>();
  bool _ready = false;
  (double, double) _arena = (6, 4.5);
  DiceRecording? _recording;
  Duration? _start;
  Completer<void>? _playing;

  @override
  void initState() {
    super.initState();
    widget.controller._view = this;
    _initialize();
  }

  Future<void> _initialize() async {
    try {
      await Scene.initializeStaticResources();
      _scene = Scene()
        ..directionalLight = DirectionalLight(
          direction: vm.Vector3(-0.35, -1, -0.45),
          intensity: 2.2,
          castsShadow: true,
          cacheStaticShadows: false,
          shadowSoftness: 0.25,
          shadowMaxDistance: 30,
        );
    } catch (error) {
      // No Flutter GPU: an unsupported device, the flag missing, or tests.
      if (!_readiness.isCompleted) {
        _readiness.completeError(DiceRendererUnavailableException(error));
        _readiness.future.ignore();
      }
      return;
    }
    if (_readiness.isCompleted) return;
    _readiness.complete();
    if (mounted) setState(() => _ready = true);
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
    if (!_readiness.isCompleted) {
      // Release rolls waiting for a scene that will never come.
      _readiness.completeError(
        const DiceRendererUnavailableException('DiceView was disposed'),
      );
      _readiness.future.ignore();
    }
    _finishPlayback();
    super.dispose();
  }

  void _resize(Size size) {
    final aspect = size.height == 0 ? 1.0 : size.width / size.height;
    final arena = visibleTable(aspect);
    if (_arena == arena && _table != null) return;
    _arena = arena;
    final (halfWidth, halfDepth) = arena;
    if (_table != null) _scene.remove(_table!);
    final tableColor = widget.tableColor;
    _table = tableColor == null
        ? (Node(
            name: 'table',
            // Wider than the arena so shadows near the walls are not clipped.
            mesh: Mesh(
              PlaneGeometry(width: halfWidth * 3, depth: halfDepth * 3),
              ShadowCatcherMaterial(
                shadowColor: widget.shadowColor,
                shadowIntensity: widget.shadowOpacity,
                aoStrength: 0,
                softness: 0.4,
              ),
            ),
          )..shadowCastingMode = ShadowCastingMode.off)
        : Node(
            name: 'table',
            localTransform: vm.Matrix4.translation(vm.Vector3(0, -0.1, 0)),
            mesh: Mesh(
              CuboidGeometry(vm.Vector3(halfWidth * 2, 0.2, halfDepth * 2)),
              UnlitMaterial()
                ..baseColorFactor = _rgba(tableColor)
                ..vertexColorWeight = 0,
            ),
          );
    _scene.add(_table!);
  }

  Future<void> _play(DiceRecording recording) async {
    await _readiness.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => throw const DiceRendererUnavailableException(
        'Flutter Scene did not initialize within 10 seconds',
      ),
    );
    if (!mounted) return;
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
          camera: diceCamera(),
          onTick: _onTick,
          warmUp: true,
        );
      },
    );
  }
}
