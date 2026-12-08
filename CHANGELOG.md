## 0.1.0

- First release: d4, d6, d8, d10, d12, d20 and d100 (tens + units pair).
- Rapier physics runs on a background isolate and is recorded, then played
  back by `DiceView`, so the UI never stalls, even for hundreds of dice.
- `DiceController.roll` can land every die on predetermined results by
  relabelling the mesh with a symmetry of the solid.
