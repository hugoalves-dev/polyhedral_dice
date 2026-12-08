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
