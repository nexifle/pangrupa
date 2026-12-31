# Pangrupa workspace design

## Sources of truth

Both entry points share [Workspace](../Web/src/Workspace.tsx), [Base UI components](../Web/src/components/) and [globals.css](../Web/src/globals.css). Use semantic Tailwind utilities mapped through `@theme inline` to `:root` and `.dark`. Keep new controls in this system. The [brand kit](../brand/kit/BRAND-GUIDELINES.md) covers the identity; `PangrupaDesign` retains shared assets and native packaging helpers. The [previous design record](https://github.com/nexifle/pangrupa/blob/85e50b93baf825e02345d0a63cbf76c8e39d823e/docs/design.md) preserves past decisions, not current screenshot thresholds.

- Preserve the four anchors (`#E4E0E1`, `#D6C0B3`, `#AB886D`, `#493628`). Neutral surfaces leave contrast for the model. Use clay for restrained accents, not whole panels. Use the bundled Inter faces and Hugeicons. Check both themes, forced colors and increased contrast.
- The canvas reaches the top. Group related actions into floating pills with a fine rim. Diffuse the model and grid under the side panels; do not blur a full-width toolbar strip. The browser samples page content, not the operating system desktop. Without backdrop filtering, text still needs an opaque enough backing.
- Align labels, values, icons and interactive hit areas. For paired rounded corners, subtract the border and padding gap from the outer radius, flooring the inner radius at half the outer one; ease toward the standalone token as the gap approaches twice the outer radius.
- Overlay scrollbars do not move panel boundaries. Test the thumb during hover, drag and immediate reversal. For a narrow dialog the contents must scroll while actions stay reachable. Never trade away keyboard focus indicators or obscure the model merely to make a capture match.

## Motion and input

| Interaction | What moves | What must remain usable |
|---|---|---|
| Pointer opens a menu | The popup carries all rows together. Use the shared glass tokens for transform and opacity (210 ms travel, 140 ms fade). | Escape and a new pointer action during exit; no transparent input shield. |
| Resize or orbit | Divider or model tracks the pointer. The viewport repaints guides with the camera. | Immediate reversal and pointer release outside the original control. |
| Switch to keyboard or reduced motion | Suppress spatial transitions. Never replay the entrance when modality changes. | Trigger focus, selected row and Escape order in nested pickers. |

Do not stagger rows or animate the entire workspace on a local action. Test clicks at real coordinates while surfaces move, not just automation that waits for the target to settle. Check focus and input ownership separately from the visible fade.

## Review

Build both products as in the [README](../README.md). Capture the [workspace](ux.md) in both themes and review the actual PNGs, including the model under the floating controls. Then exercise live input from `Web/` with the same absolute `PANGRUPA_TEST_BINARY` and `PANGRUPA_WEB_DIST`:

```sh
npm run e2e -- motion.spec.ts drawer.spec.ts panel-resize.spec.ts \
  scrollbar.spec.ts settings-scroll.spec.ts glass.spec.ts
```

The [motion tests](../Web/tests/motion.spec.ts) slow transitions and send real mouse and keyboard input. The [scrollbar tests](../Web/tests/scrollbar.spec.ts) remove Chromium's hidden-scrollbar launch flag. For actual GPU fallback and camera continuity, use the [renderer protocol](fase-6-renderer.md). Browser emulation is not proof of touch behavior on physical devices.
