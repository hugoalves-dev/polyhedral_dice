## 0.5.0

- `DiceThrow` throws dice in from an edge of the view (`left`, `right`,
  `top`, `bottom`) or from any point toward any other, with configurable
  speed, spin and variation between dice. Pass it as
  `DiceController(launch: ...)`, or build launches with `throwDice`.
  Without it, dice start scattered over the table as before.
- Thrown dice leave as a loose handful, so they neither overlap nor move
  alike, and crowded pools are thrown gently so they settle in a few
  seconds. Forced results are unaffected by where dice enter.

## 0.4.1

- The physics table is a closed box: its walls rise above the highest
  launched die and a lid covers it. Crowded rolls on narrow views no longer
  throw dice over the walls, where they fell forever and kept the roll from
  ever settling.
- `DiceView` sizes the table to what the camera sees, so the dice fill the
  whole view, edges and bottom included, and none rests out of sight.

## 0.4.0

- Web: `simulateDice` runs the Rapier WebAssembly simulation in slices of a
  few milliseconds, so the page keeps rendering during large rolls (the web
  has no isolates). `runDiceSimulation` takes an optional `yieldInterval`;
  the recording is identical with or without it.
- The example app also builds for the web.

## 0.3.0

- `DiceView.tableColor` can be null for an invisible table: the view stays
  transparent and the floor only catches the dice's shadows, so the dice
  blend into whatever is behind the widget. Tune it with `shadowColor` and
  `shadowOpacity`.
- A directional key light now casts soft dice shadows.
- The example app uses the invisible table.

## 0.2.1

- Disposing a `DiceView` while a roll waits for the scene now fails that roll
  right away instead of leaving a 10-second timer behind.

## 0.2.0

- **Breaking:** `DiceRollResult.type` is now `DiceRollResult.dice`, one type
  per result.
- `DiceController.rollPool` rolls pools that mix die types, like 2d6 + 1d20.
- `DiceController.skipAnimation` jumps a roll to its final frame.
- Without Flutter GPU, `DiceView` no longer throws: rolls fail with
  `DiceRendererUnavailableException` so apps can fall back.

## 0.1.0

- First release: d4, d6, d8, d10, d12, d20 and d100 (tens + units pair).
- Rapier physics runs on a background isolate and is recorded, then played
  back by `DiceView`, so the UI never stalls, even for hundreds of dice.
- `DiceController.roll` can land every die on predetermined results by
  relabelling the mesh with a symmetry of the solid.
