import 'dart:math';

// material_ui is not on stable channels yet.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:polyhedral_dice/polyhedral_dice.dart';

void main() => runApp(const DiceDemoApp());

class DiceDemoApp extends StatelessWidget {
  const DiceDemoApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Polyhedral Dice',
    theme: ThemeData(
      brightness: Brightness.dark,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF9A6CFF),
        brightness: Brightness.dark,
      ),
      scaffoldBackgroundColor: const Color(0xFF100B1D),
    ),
    home: const DiceDemoPage(),
  );
}

/// How the results of a roll are chosen.
enum ResultMode {
  natural('Natural'),
  random('Random'),
  fixed('Fixed');

  const ResultMode(this.label);

  final String label;
}

class DiceDemoPage extends StatefulWidget {
  const DiceDemoPage({super.key});

  @override
  State<DiceDemoPage> createState() => _DiceDemoPageState();
}

class _DiceDemoPageState extends State<DiceDemoPage> {
  static const _maxDice = 200;

  final _controller = DiceController();
  final _random = Random.secure();
  DieType _type = DieType.d20;
  int _count = 6;
  ResultMode _mode = ResultMode.natural;
  int _fixedValue = 20;
  List<int> _targets = const [];
  DiceRollResult? _result;
  int _frames = 0;
  double _fps = 0;
  double _since = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onFrame(Duration elapsed, double deltaSeconds) {
    _frames++;
    _since += deltaSeconds;
    if (_since < 0.5) return;
    setState(() => _fps = _frames / _since);
    _frames = 0;
    _since = 0;
  }

  Future<void> _roll() async {
    final targets = switch (_mode) {
      ResultMode.natural => const <int>[],
      ResultMode.random => [
        for (var i = 0; i < _count; i++) 1 + _random.nextInt(_type.sides),
      ],
      ResultMode.fixed => List.filled(_count, min(_fixedValue, _type.sides)),
    };
    setState(() {
      _targets = targets;
      _result = null;
    });
    final result = await _controller.roll(
      _type,
      count: _count,
      results: targets.isEmpty ? null : targets,
    );
    if (mounted) setState(() => _result = result);
  }

  int get _matched {
    final result = _result;
    if (result == null) return 0;
    var matched = 0;
    for (var i = 0; i < _targets.length; i++) {
      if (result.results[i] == _targets[i]) matched++;
    }
    return matched;
  }

  Future<void> _openMenu() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => StatefulBuilder(
      builder: (context, setSheetState) {
        void update(VoidCallback change) {
          setState(change);
          setSheetState(() {});
        }

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Forced results',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                const Text(
                  'Physics runs on a background isolate, then each die is '
                  'relabelled so its landed face shows the target.',
                  style: TextStyle(fontSize: 12, color: Colors.white60),
                ),
                const SizedBox(height: 12),
                SegmentedButton<ResultMode>(
                  segments: [
                    for (final mode in ResultMode.values)
                      ButtonSegment(value: mode, label: Text(mode.label)),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (s) => update(() => _mode = s.first),
                ),
                if (_mode == ResultMode.fixed)
                  _LabeledSlider(
                    label: 'Value',
                    value: min(_fixedValue, _type.sides),
                    max: _type.sides,
                    onChanged: (v) => update(() => _fixedValue = v),
                  ),
                _LabeledSlider(
                  label: 'Dice',
                  value: _count,
                  max: _maxDice,
                  onChanged: (v) => update(() => _count = v),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final preset in const [10, 20, 50, 100, 200])
                      ActionChip(
                        label: Text('$preset'),
                        onPressed: () => update(() => _count = preset),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final stats = result?.stats;
    final labelStyle = Theme.of(context).textTheme.labelMedium;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Polyhedral Dice'),
        actions: [
          IconButton(
            tooltip: 'Forced results',
            onPressed: _openMenu,
            icon: Badge(
              isLabelVisible: _mode != ResultMode.natural,
              smallSize: 8,
              child: const Icon(Icons.tune),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: SegmentedButton<DieType>(
                showSelectedIcon: false,
                segments: [
                  for (final type in DieType.values)
                    ButtonSegment(value: type, label: Text(type.name)),
                ],
                selected: {_type},
                onSelectionChanged: (s) => setState(() => _type = s.first),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _LabeledSlider(
                label: 'Dice',
                value: _count,
                max: _maxDice,
                onChanged: (v) => setState(() => _count = v),
              ),
            ),
            Expanded(
              child: DiceView(
                controller: _controller,
                tableColor: null,
                onFrame: _onFrame,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Column(
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: ListenableBuilder(
                      listenable: _controller,
                      builder: (context, _) => FilledButton.icon(
                        onPressed: _controller.isRolling ? null : _roll,
                        icon: const Icon(Icons.casino_outlined),
                        label: Text(
                          _controller.isRolling ? 'Rolling…' : 'Roll dice',
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'FPS ${_fps.toStringAsFixed(0)}  •  mode ${_mode.label}',
                    style: labelStyle,
                  ),
                  if (stats != null)
                    Text(
                      'isolate ${stats.simulationTime.inMilliseconds} ms'
                      ' / ${stats.steps} steps'
                      '  •  roll ${(stats.totalTime.inMilliseconds / 1000).toStringAsFixed(1)} s'
                      '${_targets.isEmpty ? '' : '  •  forced $_matched/${_targets.length}'}',
                      style: labelStyle,
                    ),
                  if (result != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '${result.results.join(' · ')}  •  total ${result.total}',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xFFFFD66E),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LabeledSlider extends StatelessWidget {
  const _LabeledSlider({
    required this.label,
    required this.value,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final int value;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(width: 44, child: Text(label)),
      Expanded(
        child: Slider(
          value: value.toDouble(),
          min: 1,
          max: max.toDouble(),
          divisions: max - 1,
          label: '$value',
          onChanged: (raw) => onChanged(raw.round()),
        ),
      ),
      SizedBox(width: 32, child: Text('$value', textAlign: TextAlign.end)),
    ],
  );
}
