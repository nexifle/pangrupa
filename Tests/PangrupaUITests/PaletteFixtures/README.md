# Desktop palette fixtures

These are offline inputs to `PaletteShareTests`, not current product screenshots. Both sets contain the same 17 state names but represent different layouts. Do not substitute one for the other.

- **Root PNGs:** desktop glass layout after `975f94e`, added here by `1aed55a`. The original test records separate Xvfb launches using `--preview`, with chat resized for `1024`, `wide1100` and `narrow`. All frames are 900 px high. The test checks normal-text contrast (4.5:1) and theme polarity on the rendered Pangrupa title at 1×, then reports full-frame shares. There is no 240 pt espresso rail in this layout.
- **`Rail-25ef0d9/`:** archived desktop captures from `25ef0d9:docs/screenshots`, unchanged through `41bddc7` (parent of `1aed55a`). That revision of the palette test defines the 60:30:10 ranges for this rail, the charcoal structure and the sparse-state floor. These are historical regression checks only. The original manifest records `Packaging/visual-check.sh` on binary `0ad6932de86242603db37d91fe9c645e`, isolated Xvfb, fresh home and offline `DemoTransport`. `chat` and `light` are deliberately identical.

From the repository root, inspect the archived manifest and compare both sets byte for byte:

```sh
git show 25ef0d9:docs/screenshots/CAPTURE.txt
for f in Tests/PangrupaUITests/PaletteFixtures/*.png; do
    git show "1aed55a:$f" | cmp - "$f" || exit 1
    git show "25ef0d9:docs/screenshots/${f##*/}" | cmp - "${f%/*}/Rail-25ef0d9/${f##*/}" || exit 1
done
```
