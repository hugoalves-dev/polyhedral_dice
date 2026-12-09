# polyhedral_dice

Native 3D polyhedral dice for Flutter. Rolls are simulated with the
[Rapier](https://rapier.rs) physics engine on a background isolate, recorded,
and played back with [flutter_scene](https://pub.dev/packages/flutter_scene),
so the UI keeps running at full frame rate even with hundreds of dice. Every
roll can land on **predetermined results**, for example values fetched from a
true random source.

| d20 | d12 | d10 | d4 | 200 × d100 |
|:---:|:---:|:---:|:---:|:---:|
| ![d20](https://raw.githubusercontent.com/hugoalves-dev/polyhedral_dice/main/doc/screenshots/d20.png) | ![d12](https://raw.githubusercontent.com/hugoalves-dev/polyhedral_dice/main/doc/screenshots/d12.png) | ![d10](https://raw.githubusercontent.com/hugoalves-dev/polyhedral_dice/main/doc/screenshots/d10.png) | ![d4](https://raw.githubusercontent.com/hugoalves-dev/polyhedral_dice/main/doc/screenshots/d4.png) | ![d100](https://raw.githubusercontent.com/hugoalves-dev/polyhedral_dice/main/doc/screenshots/d100_stress.png) |

## Features

- d4, d6, d8, d10, d12, d20 and d100 (rolled as a tens die and a units die).
- Physics off the UI thread: `DiceController.roll` simulates on a worker
  isolate, and on the web (which has no isolates) in slices of a few
  milliseconds between frames. `DiceView` plays the recording back.
- Web support: Rapier runs as WebAssembly and flutter_scene renders with
  WebGL2. Build with `flutter build web --wasm`.
- Forced results: pass `results` and each die shows its value. The landed
  face is relabelled by rotating only the mesh with a symmetry of the solid,
  so the trajectory stays physically real.
- Hand throws: with a `DiceThrow`, dice fly in from an edge of the view
  (left, right, top, bottom or any point) and bounce off the floor, the
  walls and each other before they settle.
- Generated textures: no image assets; colors are configurable with
  `DiceStyle`.
- Deterministic: the same launch always produces the same recording.

## Requirements

- Flutter 3.50 or newer, with Impeller.
- Flutter GPU enabled:
  - Android, in `AndroidManifest.xml` inside `<application>`:

    ```xml
    <meta-data
        android:name="io.flutter.embedding.android.EnableFlutterGPU"
        android:value="true" />
    ```

  - iOS, in `Info.plist`:

    ```xml
    <key>FLTEnableFlutterGPU</key>
    <true/>
    ```

`flutter_scene` and `flutter_scene_rapier` are still experimental, and so is
this package. `flutter_scene_rapier` downloads a prebuilt Rapier library by
default; set `FLUTTER_SCENE_RAPIER_BUILD_FROM_SOURCE=1` to build it from Rust
sources instead (needed, for example, for F-Droid).

## Usage

```dart
final controller = DiceController();

// In your widget tree; the table fills the available space.
DiceView(controller: controller);

// Or with an invisible table that only shows the dice's shadows, so the
// dice land on your app's own background.
DiceView(controller: controller, tableColor: null);

// Let physics decide.
final natural = await controller.roll(DieType.d20, count: 3);
print(natural.results); // e.g. [17, 4, 11]

// Land on predetermined values.
final forced = await controller.roll(
  DieType.d100,
  count: 2,
  results: [42, 100],
);
print(forced.results); // [42, 100]
print(forced.stats.simulationTime);

// Mix die types in one throw.
final pool = await controller.rollPool(
  [DieType.d6, DieType.d6, DieType.d20],
  results: [3, 5, 19],
);

// Throw the dice in from the left edge instead of scattering them.
final thrower = DiceController(launch: DiceThrow.left);

// Or from any point, toward any other, with your own speed and spin.
final custom = DiceController(
  launch: const DiceThrow(originX: 1, originZ: 1, targetX: -0.5, speed: 7),
);
```

`roll` and `rollPool` complete when the dice stop on screen, and
`skipAnimation` jumps straight to the end. Starting a new roll replaces
one that is still playing. Without Flutter GPU, rolls throw `DiceRendererUnavailableException`
instead of crashing, so you can show a fallback. `DiceRollResult.stats` reports the simulation time,
the steps simulated and the total roll time.

Without a `DiceView`, `simulateDice` and `runDiceSimulation` give you the raw
`DiceRecording` (poses per step and the final values) for your own renderer
or for tests.

## How forcing works

1. The roll is simulated to rest on a worker isolate, and every pose is
   recorded.
2. For each die, the feature on top is read (a face, or the top corner of a
   d4).
3. The mesh is rotated by the symmetry of the solid that moves the requested
   face onto the landed one. The collider never changes, so playback shows
   the exact physical roll, just with the requested label on top.

Piles that never settle stop at a step limit (20 s of simulated time), and
the values are read from that last recorded frame, so they still match.

## Performance

Measured on an Android 15 x86_64 emulator; the UI kept rendering during
every simulation.

| Roll | Worker simulation | Steps |
|---|---|---|
| 6 × d4 | 3 ms | 85 |
| 6 × d10 | 6 ms | 151 |
| 6 × d12 | 28 ms | 290 |
| 6 × d20 | 58 ms | 152 |
| 200 × d100 (400 bodies), forced | 2.75 s | 1200 (limit) |

## Example

`example/` is a demo with every die type, up to 200 dice, natural, random or
fixed forced results, and live FPS and timing.

## License

MIT. Built for [The Universe Decides](https://github.com/hugoalves-dev/the_universe_decides).
