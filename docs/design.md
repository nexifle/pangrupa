# Pangrupa design system

The design-token layer is `Sources/PangrupaDesign`: `Color.swift` (primitives +
palette), `Theme.swift` (semantic tokens, light + dark), `Metrics.swift`
(sizes, motion, surface-effect recipes), `Typography.swift` (font roles and the
bundled Inter faces), `Emblem.swift` (the brand mark). The UI reads tokens; it
never writes a raw color, a raw radius or a raw duration.

```swift
import PangrupaDesign

let theme = Theme.default              // light — the launch theme
let theme = Theme.of(isDark: isDark)   // Theme.light / Theme.dark
let c = theme.colors                   // ThemeColors
let titleFont = Typography.title       // FontStyle: size, weight, tracking, lineHeight,
                                       //   family, tabularDigits, smallCaps
```

**Light is the default** (`Theme.default == Theme.light`,
`Theme.defaultIsDark == false`). The 60:30:10 rule is read the way the worked
examples apply it: **60 % field, 30 % ink colour carried as real mass, 10 %
small loud accent** — so in the light theme sand is the field, **espresso ink is
the 30 %** (nav rail, ink card, bubble, CTAs, all type) and **clay is 10 %**;
linen is demoted to a quiet tint at ≤ 5 %. Dark is a first-class switch: the
same role split against a charcoal field. Nothing in the UI branches on the
theme except through these tokens.

A card:

```swift
fill: c.raised            cornerRadius: Metrics.radiusPanel      padding: Metrics.paddingCard
shadow: Metrics.raisedCardShadow(c)                              // hairline ring + bevel + tight drop
text:   c.text            font: Typography.body                  gap: Metrics.cardGap
```

---

## 1. The palette and the 60:30:10 rule

| Token | Hex | RGB | Share of the frame | Role |
| --- | --- | --- | --- | --- |
| `Palette.sand` | `#E4E0E1` | 228, 224, 225 | **60 %** (band 55–65) | the field: chat column, viewport, inspector body, top bar, panel bodies |
| `Palette.espresso` | `#493628` | 73, 54, 40 | **30 %** (band 25–30) | the **ink carried as mass**: the nav rail, the ink code card, the user bubble, every primary CTA, all text and icons |
| `Palette.clay` | `#AB886D` | 171, 136, 109 | **10 %** (band 8–12) | the loud accent: active tool, badges, selection wash, meter, row indicator |
| `Palette.linen` | `#D6C0B3` | 214, 192, 179 | **≤ 5 %** | a quiet tint: a chip, a hover, a secondary button — never a structural band |

**The palette is used unmixed.** The only exceptions are alpha tints (borders
12 %, `muted` 68 %, the accent wash 22 %, the scrim 24 %, shadows 10 %), one
lighter step of sand toward white for the raised surface (40 %), one neutral
step between sand and espresso for the 3D solid, and the dark theme's charcoal
lifts (5 / 10 / 14 % toward white). **No surface, border or text is ever a
blend of espresso and clay** — that midpoint is the muddy brown this palette
must never produce. Text on a surface is `espresso` (or `espresso` at 68 % for
supporting text), edges are ink at low alpha, the accent is `clay` itself.

`Palette.white` and `Palette.black` are hue-less **carriers**: they appear only
as alpha terms (bevels, highlights, shadows, the raised lift, the dark scrim).
**No view may use `Palette.white` or `Palette.black` as a surface, a
background, a border or an ink** — every visible color comes from
`ThemeColors`.

The luminance of the four colors is `sand 0.752`, `linen 0.553`, `clay 0.274`,
`espresso 0.042`. Contrasts: espresso/sand **8.71**, espresso/linen **6.54**,
clay/sand 2.48, clay/linen 1.86, linen/sand 1.33.

### The roles, spelled out (authoritative reading)

The 60:30:10 rule as the worked examples apply it: the **30 % is the deep ink
colour carried as real mass** (nav, big type, buttons, the product body), the
**10 % is a small, loud accent**, and there is **no pale mid-tone slab**
competing for the 30 %. We had given the 30 % role to linen — a pale tan — and
starved the ink, which is exactly why the frame read as washed-out beige. That
is reversed here.

- **60 % field — sand `#E4E0E1` (band 55–65 %).** The chat column, the 3D
  viewport, the inspector body, the top bar, every panel body and all breathing
  space. Panels separate from the field by **elevation** (`raised` = sand + 40 %
  white, a hairline ring, a tight drop) — never by turning tan.
- **30 % ink — espresso `#493628` carried as mass (band 25–30 %).** The **nav
  rail (sidebar) is espresso with sand text**, the ink code card is espresso
  with sand mono text, the user bubble is espresso, every primary CTA (Export /
  New / Send / Save) is `accentFill` espresso, and every heading, body run and
  icon is `text` espresso. The numbers: a 244 px rail is **18.8 %** of a
  1280×800 frame, the ink code card **7.7 %**, type + icons ≈ 3 %.
- **10 % accent — clay `#AB886D`, loud, small, decisive (band 8–12 %).** The
  active tool tile, badges, the selection wash (`accentSoft`, over sand or over
  espresso), the millimetre meter, the row indicator,
  the emblem's clay face. **Loud, but never a label carrier:** sand on clay is
  2.48:1 and espresso on clay is 3.52:1, so a clay fill carries only
  `onAccentClay` (espresso, large labels), glyphs and shapes.
- **linen `#D6C0B3` is a quiet tint, ≤ 5 %.** A chip, a hover, a secondary
  button, a segmented track. Never a panel, never a header band, never the rail.
  It remains a palette colour — it just no longer holds a structural role.
- **Contrast stays AA in both themes:** espresso on sand 8.71, sand on espresso
  8.71, linen on espresso 6.54, espresso on linen 6.54, ink on raised 9.72.

**Why the CTA is espresso and not clay.** Clay is warm and analogous to
sand/linen, but it is a mid-tone: sand on clay is 2.48:1 and espresso on clay is
3.52:1 — **neither label reads at 4.5:1**, so a clay solid cannot be the CTA.
`accentFill` is therefore espresso with the sand label (8.71:1), and clay stays
what it is good at: fills of indicators, chips, underlines and tints. The same
reason makes `focus` espresso on sand (clay on sand is 2.48, under the 3:1 UI
floor) and makes **key numbers and stat highlights use `text` (espresso)**
rather than clay. Role-consistency rule: clay is never used for large
decoration and never as the only carrier of meaning.

**On ink, the rules flip.** On an espresso surface `muted` (espresso at 68 %) is
invisible (1.00:1) and `focus` (espresso) is invisible too. The ink-surface
vocabulary is: primary text `onAccent` (sand, 8.71), secondary text `linen`
(6.54), hover fill `accentFillHover` (`#5B4534`, sand 6.87 / linen 5.16), row
wash `accentSoft` over espresso (`#5F4837`, sand 6.51), hairline `linen` at
14 % (1.35, a divider), indicator `accent` (clay, 3.52 — clears the 3:1
non-text floor), focus ring `onAccent` (sand, 8.71). **Never `muted` or `focus`
on an ink fill.**

**Decision — no deeper clay step is added.** A clay darkened until it clears
4.5:1 with a sand label would be a new brown outside the four colors, and
precisely the muddy midpoint banned above. So: **a labelled fill is `accentFill`
(espresso in light, linen in dark) or `accentSoft` + `text`; a clay fill
(`accent`) carries only a large/semibold label (`onAccentClay`, 3.52:1 = AA
large), an icon glyph, or a shape with no text.** That closes the question for
every component.

**The accent tokens, and how to raise clay to 8–12 % of the screen:**

| Token | Value (light) | What it may carry |
| --- | --- | --- |
| `accent` | clay `#AB886D` | accent **fills and shapes** with no small text: active tool tiles, selected indicators (row bar, tab underline, progress and slider fills), badge dots, the viewer frame (`viewerEdge`), the emblem's clay face, icon glyphs. (The viewer *grid* is `viewerGrid` — ink at 12 %, not clay.) `onAccentClay` (espresso) on it is **3.52:1** |
| `onAccentClay` | espresso `#493628` | the label on a clay fill: **3.52:1** — clears the large-text floor (3:1), so only `Typography.buttonLarge` (15pt semibold), a stat number or an icon glyph. Never small body text |
| `accentSoft` | clay at **0.22** alpha (both themes) | a wash for selected rows, washed cards, badges and chips **over sand or `raised`**, keeping `text` on top: espresso on the wash over sand is **7.29:1** (8.00 over `raised`). On the ink rail the same wash is `#5F4837` (sand 6.51, linen 4.89) and **counts as ink**, not clay — the rail's clay is the indicator bar |
| `accentFill` | espresso `#493628` | the primary CTA, the nav rail, the ink code card, the user bubble, selected chips, checked boxes — any filled control with a 13–15pt label: `onAccent` (sand) on it is **8.71:1** |

So the rule is: **small text on an accent surface → `accentFill` (espresso) or
`accentSoft`; clay itself carries shapes, large labels and icons.** That is how
clay area can grow to 8–12 % without a single contrast failure.

### Area targets

| Band | Light (default) | Dark (switch) |
| --- | --- | --- |
| **60 %** field | `surface` `#E4E0E1` (sand) · `raised` `#EFECED` (sand + 40 % white) · `viewerBackground` `#E4E0E1` | `surface` `#1F1D1C` (charcoal) · `raised` `#2A2827` (charcoal + 5 % white) · `viewerBackground` `#1F1D1C` |
| **30 %** ink as mass | `accentFill` `#493628` — nav rail, ink code card, user bubble, primary CTAs · `text` `#493628` · `muted` espresso 68 % · `focus` `#493628` · `border` espresso 12 % · `borderStrong` clay | `text` `#E4E0E1` (sand) · `muted` linen 72 % · `accentFill` `#D6C0B3` (linen mass on controls) · `secondary` `#353433` (charcoal + 10 % white) · `focus` `#D6C0B3` · `border` linen 14 % |
| **10 %** accent — clay | `accent` `#AB886D` · `accentSoft` clay 22 % · `onAccentClay` `#493628` · `viewerEdge` clay 60 % | `accent` `#AB886D` (the same clay) · `accentSoft` clay 22 % · `onAccentClay` `#493628` · `viewerEdge` clay 60 % |
| quiet tint (**≤ 5 %**) | `secondary` `#D6C0B3` (linen) · `secondaryHover` `#CEB8AB` | `secondary` `#353433` · `secondaryHover` `#3E3D3C` |

In pixels, on a 1280×800 frame: **sand 55–65 %**, **espresso ink 25–30 %**,
**clay 8–12 %**, **linen ≤ 5 %**. Dark: field (charcoal) **55–65 %**,
structure (sand/linen type + bounded surfaces) **28–36 %**, clay **8–12 %**.
`viewerGrid` is ink at 12 % (espresso in light, linen in dark) and `viewerEdge`
is clay at 60 % in both, drawn over the field.

Dark is the same role split from the other end: `charcoal` `#1F1D1C` is the
60 % field — a calm, muted neutral with only a trace of the brand's warmth,
**never espresso** (a brown field is a brown majority, which is what the user
rejected). Its 30 % is carried as light mass: sand type, linen solid fills
(`accentFill` = linen with the espresso label), and charcoal lifted 5 / 10 /
14 % toward white for `raised` / `secondary` / `secondaryHover`. Clay is the
10 % accent in dark as well — and on charcoal it clears 4.5:1 (5.18).

### The 3D solid and the scrim

**The solid is a neutral, not the accent.** `solidTone` is sand mixed 34 %
toward espresso in light (`#AFA6A2`), `solidLit` / `solidShade` step once
lighter / darker (`#BDB6B3` / `#978B84`), and `solidEdge` is the ink outline
(espresso). In dark the ramp is off the charcoal field — lifted 30 % / 40 % /
18 % toward white (`#626160` / `#797777` / `#474645`) with the sand edge, so the
part is a neutral grey in either theme and never a brown blob.
`Metrics.solidFace(shade, colors)` interpolates the faces from the base tone.
**A solid is never clay** — clay on a model is only a selection or hover
highlight. The edge clears the 3:1 non-text floor against every face: light
4.79 / 5.70 / 3.44 (tone / lit / shade), dark 4.73 / 3.39 / 7.22.

**The scrim is ink at low alpha** — `scrim` = espresso at **24 %** (light) /
black at **55 %** (dark). That 24 % is not arbitrary: a nearest-of-four
classification flips dimmed sand from the sand bin to the clay bin at **27 %**
(plain RGB distance) and at **33 %** (ΔE*ab), so 24 % keeps a margin under both
metrics. A clay-tinted or heavier scrim would spend the accent budget on 100 %
of the frame. Consequence: dimmed *linen* (and dimmed `raised`) sit on the
linen↔clay boundary, so a scrimmed frame is measured over the **modal
rectangle**, never over the dimmed background.

### Semantic status — the only hues outside the palette

Kept minimal, all desaturated and warm so they stay secondary:

| Token | Light | Dark | Hue |
| --- | --- | --- | --- |
| `danger` | `#97422C` | `#E39A7B` | muted terracotta (h≈17°) |
| `dangerFill` | `#97422C` | `#93432D` | the same hue, deepened for a fill in dark |
| `success` | `#59662F` | `#A9B778` | muted olive (h≈80°) |
| `warning` | `#7E5A16` | `#E0AC55` | warm ochre (h≈40°) |

Status only: error text, invalid fields, the destructive button, one success or
warning line. Never for emphasis, never for chrome.

---

## 2. Token table

All tokens are `RGBA`. `colors[token]` indexes by `ColorToken` name. Alpha is
the trailing byte of `hexStringWithAlpha`.

| Token | Light | Dark | Used for |
| --- | --- | --- | --- |
| `surface` | `#E4E0E1` | `#1F1D1C` | the field: chat column, viewport, inspector body, top bar, panel bodies, chat transcript, list rows |
| `raised` | `#EFECED` | `#2A2827` | cards, popovers, menus, inputs, assistant bubbles — sand + 40 % white (light) / charcoal + 5 % white (dark) |
| `secondary` | `#D6C0B3` | `#353433` | light: the **quiet linen tint (≤ 5 %)**: a chip, a hover, a secondary button, the segmented track, a disabled field — never a panel or a header band. Dark: the structure surface (charcoal + 10 % white) |
| `secondaryHover` | `#CEB8AB` | `#3E3D3C` | `secondary` under fine hover |
| `border` | `#493628` **a 0.12** | `#D6C0B3` **a 0.14** | hairline: dividers, table rules, the ring of raised surfaces. **On ink, hairlines are `linen` at 14 %** (a `border` espresso line is invisible on espresso) |
| `borderStrong` | `#AB886D` | `#AB886D` | clay edge: hovered field edge, emphasised dividers, the viewer frame |
| `text` | `#493628` | `#E4E0E1` | body copy, headings, icons, link text — and on an ink fill the label is `onAccent` |
| `muted` | `#493628` **a 0.68** | `#D6C0B3` **a 0.72** | hints, captions, metadata, placeholders on sand/`raised`, and the **disabled label** of raised / ghost controls (4.06:1 on `raised` light, 5.10:1 dark) — `disabledOpacity` is never applied to text (§5 Button). **Never on an ink fill** (espresso on espresso = 1.00:1) — on ink use `linen` (6.54:1) |
| `accent` | `#AB886D` | `#AB886D` | **clay in both themes**: active tool tiles, selection indicators, badge dots, the millimetre meter, the emblem's clay face. Not small text on sand (2.48:1); on charcoal it clears 4.5:1 (5.18) |
| `accentFill` | `#493628` | `#D6C0B3` | **the ink mass in light**: the **nav rail (sidebar)**, the ink code card, the user bubble, every primary CTA, selected chips, checked boxes. Dark: the linen mass on controls with the espresso label |
| `accentFillHover` | `#5B4534` | `#D7C3B7` | `accentFill` under fine hover — also the **hover fill of an ink row on the rail** (sand 6.87 / linen 5.16) |
| `onAccent` | `#E4E0E1` | `#493628` | the label on `accentFill`; on the ink rail it is the primary text and the focus ring |
| `accentSoft` | `#AB886D` **a 0.22** | `#AB886D` **a 0.22** | the same wash in both themes: a selected row, a washed card, badges and chips over sand/`raised`, keeping `text` on top (7.29:1 over sand, 8.00 over raised); over the espresso rail it is `#5F4837` (sand 6.51, linen 4.89) — an ink-surface wash, not a clay carrier |
| `onAccentClay` | `#493628` | `#493628` | the label on a **clay** fill (`accent`): 3.52:1 — large/semibold labels, glyphs and shapes only |
| `focus` | `#493628` | `#D6C0B3` | the 3 px ring of every control on the **sand side** — the field *container* (`*.fieldFocus`) and every GTK button (`button:focus-visible`) — at `Metrics.focusRingWidth`: 8.71:1 on sand, 9.72 on `raised`, 6.54 on the linen `track` (dark: linen 9.63 on charcoal). Every band sits **inside the control's own box** (a positive `outline-offset` is clipped to 32 corner pixels and is never used — §6). A **transparent** control takes the ink of the parent under the band, hugging at `-3px`: `onRail` — sand in both themes (8.72:1 on the light espresso rail, 9.74:1 on the dark rail 53,51,50); `onInk` — `onAccent` on an **`accentFill`** parent (the code card, the attachment chip close: sand 8.72:1 light, espresso 6.54:1 on the dark linen card). A **filled** control takes the ink of its own fill in an inner frame (`outline-offset: -5px`, radius 6): `inkFill` — `onAccent` inside the `accentFill` pill (primary `Save`, `Send`, studio CTA, a selected provider cell or tab: sand inside espresso 8.72:1 light, espresso inside linen 6.54:1 dark); `dangerFill` — `onDanger` inside `dangerFill` (5.26:1); `railTile` — `railStrongInk` inside the `inverse` tile (8.9:1 light, 6.54:1 dark); `onClay` — `onAccentClay` inside a clay toggle (3.54:1) (§6). `Metrics.fieldFocusShadow` is the SwiftUI layer's two-ring recipe of the same state |
| `icon` | `#493628` | `#D6C0B3` | **the default glyph colour** — light espresso ink, dark **linen** (9.63 on the field, 8.39 on `raised`, 7.15 on `secondary`). Never a light ink token in dark: espresso on a charcoal panel is 1.10:1 |
| `iconMuted` | `#493628` **a 0.68** | `#D6C0B3` **a 0.72** | secondary glyphs — chevrons, attachment, status dots, hint glyphs: the same alpha as `muted` (light 3.84 / 4.06 / 3.30, dark 5.63 / 5.10 / 4.52) |
| `iconActive` | `#493628` | `#AB886D` | the **active / accent glyph**: **clay in dark** (3.84 on `secondary`, 4.51 on `raised`, 5.18 on the field) and **ink in light** — clay is 2.48:1 on sand, under the 3:1 icon floor. On the light **ink rail** an active glyph is `accent` (clay, 3.52:1 on espresso) |
| `iconOnAccent` | `#E4E0E1` | `#493628` | the glyph on `accentFill` / `accentFillHover`: light sand on espresso (8.71 / 6.87), dark espresso on linen (6.54 / 6.70). This is the light ink-rail glyph and the dark linen-card glyph |
| `danger` | `#97422C` | `#E39A7B` | error text and icons, an invalid field's edge |
| `dangerFill` | `#97422C` | `#93432D` | the destructive button |
| `dangerFillHover` | `#87402B` | `#974B35` | `dangerFill` under fine hover |
| `onDanger` | `#E4E0E1` | `#E4E0E1` | the label on `dangerFill` |
| `success` | `#59662F` | `#A9B778` | confirmed state, copy feedback |
| `warning` | `#7E5A16` | `#E0AC55` | caution state |
| `edge` | `#493628` **a 0.14** | `#000000` **a 0.40** | bottom edge of a raised surface, the ring of a solid fill |
| `bevel` | `#FFFFFF` **a 0.72** | `#FFFFFF` **a 0.10** | 1px top bevel of a raised surface |
| `highlight` | `#FFFFFF` **a 0.18** | `#FFFFFF` **a 0.14** | 2px top edge of a solid fill |
| `shadow` | `#493628` **a 0.10** | `#000000` **a 0.45** | the single tight drop |
| `scrim` | `#493628` **a 0.24** | `#000000` **a 0.55** | the modal scrim: ink at low alpha so dimmed sand still classifies as sand (crossover 27 % RGB / 33 % ΔE) |
| `solidTone` | `#AFA6A2` | `#626160` | the 3D solid's base face: sand + 34 % espresso (light) / charcoal + 30 % white (dark) — a neutral grey ramp, never clay |
| `solidLit` | `#BDB6B3` | `#797777` | the solid's lit face (`Metrics.solidFace(+1, c)`) |
| `solidShade` | `#978B84` | `#474645` | the solid's shaded face (`Metrics.solidFace(-1, c)`) |
| `solidEdge` | `#493628` | `#E4E0E1` | the solid's outline and facet seams: ink, ≥ 3:1 on every face — light 4.79 / 5.70 / 3.44, dark 4.73 / 3.39 / 7.22 |
| `viewerBackground` | `#E4E0E1` | `#1F1D1C` | the 3D viewer canvas (the field itself) |
| `viewerGrid` | `#493628` **a 0.12** | `#D6C0B3` **a 0.12** | grid lines over `viewerBackground` — ink, never clay |
| `viewerEdge` | `#AB886D` **a 0.60** | `#AB886D` **a 0.60** | the viewer frame and the origin rules — the same clay frame in both themes |

Composited over the field, for renderers that only take solid colors:
`viewerGrid` → `#D1CCCB` (light) / `#35312E` (dark); `viewerEdge` → `#C2AB9B` /
`#735D4D`; `border` → `#D1CCCB` over sand, `#393431` over charcoal;
`muted` → `#7B6C63` over sand, `#A39289` over charcoal. On ink: `accentSoft`
over espresso → `#5F4837`, `linen` 14 % over espresso → `#5D493B`.
`RGBA.composited(over:)` does this for you.
| Touch | `touchTargetMinimum` 44 — every interactive target on a coarse pointer, including icon buttons and the link variant |
| Control padding | horizontal `controlPaddingHorizontalSmall` 10 / `Medium` 12 / `Large` 18; vertical 5 / 7 / 10; `controlIconGap` 8 (`Small` 6); `iconSize` 18 |
| Type scale | small 13/18, medium 14/20, large 15/20; title 22, section 16, label 13, caption 12, section label 11 (small caps, +0.08em), mono 13 |
| Card | `paddingCard` 20, `cardGap` 16, `cardHeaderGap` 4, `gapControls` 8 |
| Field | `fieldGap` 6, `choiceBoxSize` 18 |
| Chip | `chipHeight` 24, `chipPaddingHorizontal` 10 |
| Rows | `rowHeight` 32 |
| Layout | `sidebarMinWidth` 200, `sidebarMaxWidth` 320, `headerHeight` 44, `chatPanelMinWidth` 300, `chatPanelWidth` 360, `chatPanelMaxWidth` 520 |
| Spacing | **8pt rhythm**: `rhythm` 8, every gap and inset a multiple of 8 with 4 and 6 as the only half-steps. The scale: 4, 6, 8, 12, 16, 20, 24, 32 — `space4 … space32` and `spacingScale` |
| Borders | `borderWidth` 1, `raisedSurfaceBorderWidth` **0**, `focusRingWidth` 3, `focusRingOffset` 3, `fieldFocusInnerWidth` 1.5, `fieldFocusOuterWidth` 3.5, `raisedRingWidth` 1, `raisedEdgeWidth` 1, `solidHighlightWidth` 2. The GTK field skin writes the ring as `outline: 3px solid <focus|onAccent>; outline-offset: -3px; border-radius: 8px` — the band hugs at `-3px` (clamped at the box edge — closed frame) for fields and transparent controls, and a filled control draws an **inner frame** at `outline-offset: -5px; border-radius: 6px` (honoured, closed, depth 2..4 px inside the box; a positive offset is clipped to 32 corner pixels and is never used) (`inkFill` / `dangerFill` / `railTile` / `onClay` / `onInk` / `onRail`, see §5, §6, §8) |
| Motion | `pressScale` 0.98, `pressScaleCoarse` 0.97, `pressDuration` 0.10, `releaseDuration` 0.16, `colorTransitionDuration` 0.16, `crossFadeDuration` 0.16, `panelFadeDuration` 0.16, `riseOffset` 8, `riseDuration` 0.16, `easeOut` `CubicBezier(0.23, 1, 0.32, 1)`, `copyFeedbackDuration` 1.2, `saveFeedbackDwell` 2.0, `noticeDwell` 2.4, `runningDotCount` 3, `runningDotPeriod` 1.0, `spinnerDuration` 0.8 (`spinnerDurationReduced` 1.6), `disabledOpacity` 0.45, `disabledChoiceOpacity` 0.5, `hoverRequiresFinePointer` true |

### Type styles (`Typography`)

`FontStyle { size, weight, tracking (em), lineHeight, family, tabularDigits, smallCaps }`.
`trackingPoints` gives the absolute value.

| Style | Size / line | Weight | Tracking | Family | Use |
| --- | --- | --- | --- | --- | --- |
| `Typography.body` | 14 / 20 | regular | 0 | Inter | cards, panels, chat messages, rows |
| `Typography.bodySmall` | 13 / 18 | regular | 0 | Inter | card descriptions, metadata |
| `Typography.button(for:)` | 13–15 / 18–20 | semibold | -0.01 | Inter | button labels (`buttonSmall` / `button` / `buttonLarge`) |
| `Typography.title` | 22 / 28 | semibold | -0.02 | Inter | page or panel title |
| `Typography.sectionTitle` | 16 / 22 | semibold | -0.02 | Inter | card / section heading |
| `Typography.label` | 13 / 18 | semibold | 0 | Inter | chips, small heavy labels |
| `Typography.sectionLabel` | 11 / 14 | semibold | +0.08 | Inter (small caps) | sidebar groups, panel eyebrows: uppercase it |
| `Typography.caption` | 12 / 16 | regular | 0 | Inter | captions, badges, timestamps |
| `Typography.fieldLabel` | 14 / 20 | medium | 0 | Inter | field labels |
| `Typography.fieldMessage` | 13 / 18 | regular | 0 | Inter | hints, errors |
| `Typography.monoCode` | 13 / 20 | regular | 0 | system mono, tabular | script source, tool output |
| `Typography.monoStats` | 13 / 18 | medium | 0 | system mono, tabular | counts, dimensions, timings |

**`tabularDigits`** is true on `monoCode` and `monoStats`: render the digits
fixed width (`Font.monospacedDigit()` in SwiftUI, a `tabular-numerals` feature
elsewhere) so numbers do not jitter. **`smallCaps`** is true on `sectionLabel`:
uppercase the text and keep the +0.08em tracking.

### Fonts — Inter is bundled

`Sources/PangrupaDesign/Resources/Fonts/` ships four static latin subsets of
**Inter** — `Inter-400.ttf` (Regular), `Inter-500.ttf` (Medium),
`Inter-600.ttf` (SemiBold), `Inter-700.ttf` (Bold), ~67 KB each — plus
`OFL.txt`, the SIL Open Font License 1.1 (© The Inter Project Authors). The
licence text ships with the fonts in every distribution; do not strip it.

API:

| Symbol | Meaning |
| --- | --- |
| `Typography.sansFamily` | `"Inter"` — one name on every platform |
| `Typography.bundledWeights` / `bundledWeightNumbers` | `.regular/.medium/.semibold/.bold` — 400/500/600/700 |
| `Typography.fontURLs()` | the four `Inter-*.ttf` URLs, 400 → 700 (`Bundle.module`) |
| `Typography.fontURL(for: .semibold)` | one weight |
| `Typography.fontsDirectoryURL` | the `Fonts` directory inside the resource bundle |
| `Typography.fontLicenseURL` | `OFL.txt` |
| `Typography.sansStack` | `["Inter", "ui-sans-serif", "system-ui", "-apple-system", "BlinkMacSystemFont", "Segoe UI", "sans-serif"]` |
| `Typography.monoStack` | system monospace — **no mono face is bundled** |
| `Typography.familyName(for:)` | `"Inter"` for `.sans`, `"monospace"` for `.mono` |

The resource bundle is `Pangrupa_PangrupaDesign.bundle` with
`Resources/Fonts/*.ttf` and `Resources/Fonts/OFL.txt` inside; the packaging
step copies it next to the executable (Linux), into `Contents/Resources`
(macOS) or next to `pangrupa.exe` (Windows), so `Bundle.module` resolves.

Activation per platform — the app registers the faces itself, from
`Typography.fontURLs()`:

- **Linux (GTK / Pango):** write a fontconfig file that includes
  `/etc/fonts/fonts.conf` plus `<dir>` = `Typography.fontsDirectoryURL!.path`,
  prefer `Inter` for `sans-serif`, and set `FONTCONFIG_FILE` to it **before**
  GTK starts. Then ask for the family `"Inter"`.
- **macOS (SwiftUI/AppKit):** `CTFontManagerRegisterFontsForURL` for each URL
  at launch (or copy to `Contents/Resources/Fonts` and set
  `ATSApplicationFontsPath`); the family name is `"Inter"`.
- **Windows:** register the files with `AddFontResourceEx` or ship them beside
  the executable and reference the family `"Inter"`.

### Icons — Hugeicons Free is vendored

Every glyph is **Hugeicons Free** (npm `@hugeicons/core-free-icons` **v4.5.2**,
GitHub `hugeicons/hugeicons`, **MIT**, © 2025 Hugeicons). Only the 32 icons this
app actually draws are vendored; the tarball is not in the tree. The licence text
ships verbatim as `Sources/PangrupaDesign/Resources/Hugeicons-LICENSE.txt`
alongside Inter's OFL, and rides along in the resource bundle — do not strip it.

Family specs, kept exactly as the package draws them: **24 × 24 viewBox**,
stroke width **1.5**, **round** caps and **round** joins, no fills. Optical
sizes in the app: **14 / 16 / 18 / 20** (`Metrics.iconSize` is 18).

One optical correction, and it does not touch the artwork:
`IconRenderer.minimumStrokePoints` **1.15** clamps the *device* stroke. Hugeicons
is drawn for a 24 px box, so 1.5 units is 0.81 pt at the 13 pt chrome size and
greys out there; the clamp lifts it to the 1.15 pt the previous set drew at that
size, so 13 → 18 pt share one weight (1.15) and above 18 pt the family's own
1.5/24 applies (1.25 pt at 20 pt, 1.5 pt at 24 pt). Measured at 13 pt, `minus`
carries 2809 of ink where the unclamped stroke would give 1928 —
`IconVendoredSetTests.testTheOpticalFloorHoldsAtTheSmallSizes`.

**Icon colour — a glyph never uses a text token.** The icon channel has its own
four tokens because an icon drawn in a light ink token disappears in dark:
`#493628` on a charcoal panel is **1.10:1** (that was the dark-theme bug: the
gear and the part cube were literally invisible).

| Where the glyph sits | Token | Light | Dark |
| --- | --- | --- | --- |
| on the field, a card, the inspector (sand side) | `icon` | espresso **8.71** | linen **9.63** |
| chevrons, attachment, status dots, hint glyphs | `iconMuted` | espresso 68 % **3.84 / 3.30** | linen 72 % **5.63 / 4.52** |
| the active glyph on a charcoal surface | `iconActive` | espresso **8.71** | clay **5.18 / 3.84** |
| a glyph on `accentFill` — the **light ink rail**, the dark linen card, a selected chip | `iconOnAccent` | sand **8.71 / 6.87** | espresso **6.54 / 6.70** |
| the active glyph on the **light ink rail** | `accent` (clay) | **3.52** (clears the 3:1 icon floor) | n/a — the dark rail is `raised`, use `iconActive` |

Floors: every icon foreground is **≥ 3:1** on every surface it can sit on, in
both themes; `icon` is text-grade (≥ 4.5:1). Light has one asymmetry: clay is
2.48:1 on sand, so `iconActive` is **ink** there and the clay lives in the
indicator bar — only on the light ink rail is clay a legal glyph colour.
`PangrupaDesignTests` asserts the whole foreground × surface matrix
(surface, raised, secondary, secondaryHover and both `accentSoft` washes) in
both themes.

Nothing is rasterised from an SVG file at runtime and no C or shell is involved.
The geometry is Swift source data (`Sources/PangrupaUI/Hugeicons.swift`, whose
`Hugeicon.export` field is the upstream module name), read by a pure-Swift SVG
path parser — `M L H V C S Q T A Z`, absolute and relative, including the arc's
endpoint-to-centre conversion — flattened to polylines and stroked as a union of
signed-distance capsules, so the antialiasing is the same one-pixel coverage
ramp the rest of the icon set uses
(`Sources/PangrupaUI/SVGPath.swift`, `IconStroke.swift`).

| `Icon` case | Hugeicons export | | `Icon` case | Hugeicons export |
| --- | --- | --- | --- | --- |
| `plus` | `PlusSignIcon` | | `copy` | `CopyIcon` |
| `minus` | `MinusSignIcon` | | `check` | `Tick02Icon` |
| `search` | `Search01Icon` | | `alert` | `Alert02Icon` |
| `gear` | `Settings01Icon` | | `close` | `Cancel01Icon` |
| `sun` | `Sun03Icon` | | `chevronDown` | `ChevronDownIcon` |
| `moon` | `Moon02Icon` | | `chevronRight` | `ChevronRightIcon` |
| `send` | `SendIcon` | | `chevronUp` | `ChevronUpIcon` |
| `attach` | `AttachmentIcon` | | `play` | `PlayIcon` |
| `download` | `Download01Icon` | | `pause` | `PauseIcon` |
| `cube` | `CubeIcon` | | `grid` | `Grid2x2Icon` |
| `eye` | `ViewIcon` | | `info` | `InformationCircleIcon` |
| `eyeOff` | `ViewOffSlashIcon` | | `parts` | `ListIcon` |
| `rotateLeft` | `UndoIcon` | | `inspector` | `PanelRightIcon` |
| `rotateRight` | `RedoIcon` | | `sparkle` | `SparkleIcon` |
| `zoomIn` | `ZoomInIcon` | | `ruler` | `RulerIcon` (guides toggle) |
| `zoomOut` | `ZoomOutIcon` | | `dot` | *parametric — filled disc* |
| `fit` | `FitToScreenIcon` | | `spinner` | *parametric — open ring, 8 phases* |

Notes on the two that are not Hugeicons artwork: `dot` is a 0.24-box-radius
filled disc and `spinner` is a 260° arc that turns through eight phases; neither
has a literal equivalent in the free set (its loading icons are static dashed
rings and its bullets are list decorations), and both keep the family's stroke
weight so they sit with the rest.

**`gear` is a cog, never a sun.** `Settings01Icon` is an eight-tooth cog outline
with a ring hub; `CogIcon` in the same package is a circle with eight detached
rays and was rejected for exactly the confusion it caused — that is the sun's
silhouette. `Sun03Icon` (disc plus eight short rays) is the sun, `Moon02Icon` the
crescent, and `gear` vs `sun` disagree over 79 % of their ink at 14 pt (81 % at
16 pt, 85 % at 18 pt — `IconVendoredSetTests.testGearAndSunAreDifferentGlyphs`).

**Weights are even, not identical.** At 13 pt the shipped set carries 7274 (play)
to 14729 (grid) of ink over a median of 9829. `play` stays a bare triangle
because its call site is the auto-rotate toggle (it pairs with `pause`, and the
free set has no solid triangle: `PlayCircle02Icon`'s filled inner path would
need a fill rasteriser and a frame its neighbour `pause` does not have).
`fit` measures 10119, on the median; it only looks wide because of the two edge
bars, the same 18-unit span as `zoomIn` and `grid`.

**Two names on purpose.** `rotateLeft`/`rotateRight` are `UndoIcon`/`RedoIcon`,
an exact mirrored pair of circular arrows whose arrowheads still read at 13 pt;
the set's own `RotateCcwIcon`/`RotateCwIcon` carry a dashed motion tail that
turns into a grey smudge at that size and reads like the spinner. `fit` is
`FitToScreenIcon` (two edge bars and a double arrow) rather than
`FullScreenIcon`, whose four short corner arcs go faint below 16 pt. Both
choices were checked at 13/14/16/18/20 pt rendered through `IconRenderer`.

### Craft cues in one place

| Cue | Token |
| --- | --- |
| 8pt spacing rhythm | `Metrics.rhythm` 8, half-steps `space4` / `space6` only |
| panel radii 12–16, control radius 8 | `Metrics.radiusPanel` 12, `Metrics.radiusControl` 8 |
| hairline edges, rings not boxes | `Metrics.borderWidth` 1, `Metrics.raisedSurfaceBorderWidth` **0**, ring color = `border` (ink at 12 %) |
| tabular numerals | `FontStyle.tabularDigits` (`Typography.monoStats`, `monoCode`) |
| small-caps section labels with tracking | `Typography.sectionLabel` (`smallCaps`, tracking +0.08) |
| icon-only controls | `accessibilityLabel` on every icon button (square, `Metrics.iconButtonWidth(_:)`) |
| cross-fades 140–180ms | `Metrics.crossFadeDuration` 0.16, `Metrics.panelFadeDuration` 0.16 |
| settings rise + fade | `Metrics.riseOffset` 8, `Metrics.riseDuration` 0.16 |
| copy 1.2s / save ack 2.0s / notices 2.4s | `Metrics.copyFeedbackDuration` 1.2, `Metrics.saveFeedbackDwell` 2.0, `Metrics.noticeDwell` 2.4 |
| running / typing dots | `Metrics.runningDotCount` 3, `Metrics.runningDotPeriod` 1.0 |
| press scale 98% | `Metrics.pressScale` 0.98 (`pressScaleCoarse` 0.97) |
| reduced-motion path | skipped: no press scale, no transitions, `Metrics.spinnerDurationReduced` 1.6 |
| Inter everywhere | `Typography.sansFamily`, `Typography.fontURLs()`, `Typography.sansStack` |

---

## 4. Surface effects

- **A raised surface draws no border.** Its edge is an *inset ring* (a shadow),
  so the ring costs no layout space and the size of a control comes only from
  its padding and its height. `raisedSurfaceBorderWidth == 0`.
- **The ring is the `border` token as it is** — ink at 12 % (light) / linen at
  14 % (dark): a hairline, no `.opacity()` call needed.
- **Elevation stays tight.** A card's drop is `0 1px 4px -1px`, a button's is
  `0 1px 2px`. Never a wide halo.
- **Elevation, not color, separates a panel.** In the source design system the
  raised token is only ~1.4 % lighter than the field and the secondary token
  only ~3 % darker than the field with almost no chroma: the hierarchy comes
  from the inset ring and the tight drop, never from a color change. That is
  why `raised` is sand + 40 % white and `border: 0` — if a panel only reads
  because it turned tan, it is wrong.
- **Solid fills highlight, raised surfaces bevel.** Solid fills get
  `inset 0 2px 0 highlight`; raised surfaces get `inset 0 1px 0 bevel` on top
  and `inset 0 -1px 0 edge` on the bottom, inside the ring.
- **Inputs, dividers and tables keep real 1px borders** (`border`, or
  `borderStrong` when emphasised).
- **Shadow colors are tokens**, never a literal.

Recipes (`Metrics.<name>(colors)` → `ShadowRecipe { insets: [InsetShadow], drops: [Shadow] }`):

| Recipe | CSS equivalent | Used by |
| --- | --- | --- |
| `raisedCardShadow` | `inset 0 0 0 1px border, inset 0 1px 0 bevel, inset 0 -1px 0 edge, 0 1px 4px -1px shadow` | cards, assistant bubbles, panels |
| `raisedSurfaceShadow` | the same insets, `0 1px 2px shadow` | outline button, menus, popovers, tooltips, selected sidebar row |
| `raisedSurfaceShadow` | the same insets, `0 1px 2px shadow` | outline button, menus, popovers, tooltips, a selected row on the sand side |
| `solidFillShadow` | `inset 0 0 0 1px edge, inset 0 2px 0 highlight, 0 1px 2px shadow` | the primary and destructive buttons, checked boxes |
| `solidFillPressedShadow` | none | pressed primary/destructive button |
| `fieldShadow` | `0 1px 2px shadow/75%` | inputs, textareas, file inputs |
| `fieldFocusShadow(colors, invalid:)` | `0 0 0 1.5px focus/82%, 0 0 0 3.5px focus/22%, 0 1px 2px shadow/75%` | the SwiftUI layer's focused field (in `danger` when invalid). **Not the GTK skin**: GTK clips a widget's paint to its own box, which left two stray corner arcs; the skin draws one `focusRingWidth` outline on the field container instead (`*.fieldFocus`) |
| `choiceShadow` | `inset 0 0 0 1px border, 0 1px 2px shadow/75%` | unchecked box / radio |
| `choiceCheckedShadow` | `inset 0 2px 0 highlight, 0 1px 2px shadow/75%` | checked box / radio |
| `choiceFocusedShadow` | `inset 0 0 0 1px focus, 0 0 0 3px focus/22%, 0 1px 2px shadow/75%` | focused box / radio |
| `chipShadow` | `inset 0 0 0 1px border` | chips, pills, code blocks in a card |
| `popoverShadow` | = `raisedSurfaceShadow` | popovers, menus, tooltips |

And the one shading helper: `Metrics.solidFace(shade, colors)` → an `RGBA` —
`shade` runs `-1...1` (`solidShade` → `solidTone` → `solidLit`) in one linear
step each way. It is used by the 3D viewer only, so a face can never drift to
clay. `Metrics.solidFace(0, c) == c.solidTone`.

---

## 5. Component recipes

Sizes from `Metrics`, type from `Typography`, colors from `ThemeColors`. Names
below are `ThemeColors` properties unless they start with `Metrics.` or
`Typography.`.

### Button

Base: `borderWidth` 0, corner radius `Metrics.radiusControl` (8), font
`Typography.button(for: size)`, label truncated, icon glyph
`Metrics.iconSize` (18) with `Metrics.controlIconGap` (8, 6 on sm), heights
30/36/42, horizontal padding 10/12/18, vertical 5/7/10. Icon-only: square, and
it **must** carry an `accessibilityLabel`. Loading: spinner in place of the
leading icon, busy state announced, activation suppressed, `disabledOpacity`
unchanged. Disabled: no hover, no press scale, and **the label is never the
thing that dims** — see the disabled-label rule below.

| Variant | Fill | Label | Shadow | Fine hover | Press |
| --- | --- | --- | --- | --- | --- |
| `default` | `accentFill` | `onAccent` | `solidFillShadow` | fill `accentFillHover` | shadow `solidFillPressedShadow` (none) |
| `secondary` | `secondary` | `text` | none | fill `secondaryHover` | none |
| `outline` | `raised` | `text` | `raisedSurfaceShadow` | fill `secondary` | shadow `raisedSurfacePressedShadow` (ring stays, drop leaves) |
| `ghost` | transparent | `muted` | none | fill `secondary`, label `text` | none |
| `link` | transparent | `text`, underlined | none | underline in `accent` | none |
| `destructive` | `dangerFill` | `onDanger` | `solidFillShadow` | fill `dangerFillHover` | shadow `solidFillPressedShadow` (none) |

`link` is the exception: height 26, radius `Metrics.radiusSmall` (4), padding 2,
underline always present but transparent until fine hover, and it still grows
to 44pt on a coarse pointer. Its label is `text` (espresso — clay is not
text-safe in light), and the underline turns `accent` on hover. One `default`
(or `destructive`) action per view; everything else is `secondary`, `outline`
or `ghost`.

**Disabled labels and confirmation pills (rule — §7).** A disabled control may
dim its **fill**, never its **label**: the label holds ≥ 4.5:1 against the
background it is actually painted on, in every state. A control that is showing
a **confirmation** — the settings sheet's `Saved`, a copy acknowledgement, a
finished export — is **not** a disabled control: it is full-contrast feedback
that happens not to be clickable, so its label stays at full contrast.

- *Implemented — the confirmation.* The settings sheet's `Saved`
  acknowledgement is its own **non-clickable** presentation, not a disabled
  `ActionButton`: a plain `Text(UIText.saved)` in `text` ink (espresso) on an
  `accentSoft` pill, in the geometry of the medium button (36 pt tall, 12 pt
  horizontal) so the footer does not move when Save becomes `Saved`
  (`Sources/PangrupaUI/SettingsSheet.swift`, the `model.settingsSaved` branch
  of the footer, ~678–707). It is the §7 pair `text` on `accentSoft` over
  `surface` — **7.29:1** (the §7 contrast table row `text` on `accentSoft`
  (over surface); 8.00:1 over `raised`) — measured in the published `saved`
  frame: fill (215,205,200), label (73,54,40). The acknowledgement is up for
  `Metrics.saveFeedbackDwell` (2.0 s) from the click and is actually painted
  for ~1.8 s of that (measured +0.45 → +2.28 s, sheet closes +2.36 s).
- *The other acceptable pairing* for a confirmation pill is `onAccent` on the
  full `accentFill` (8.71:1 light, 6.54:1 dark), with the acknowledgement
  carried by the label and its dwell, never by dimming. The sheet uses
  `accentSoft` because it reads as a state rather than as an action. Never
  `Metrics.disabledOpacity` on a confirmation.
- *Open follow-up — the generic disabled look (deliberately not restyled).*
  `ActionButton` (`Sources/PangrupaUI/Controls.swift`) still applies
  `Metrics.disabledOpacity` (0.45) to the whole control while `enabled ==
  false`, so fill **and** label composite against the parent; the Send pill's
  disabled look is in the seeded acceptance frames, so a global change is its
  own pass. That is also the history of the old `Saved` break: `onAccent` on
  `accentFill` dropped **8.71:1 → 1.47:1** (fill (193,185,183), label
  (227,224,225)), and at the token level 0.45 puts the whole family under
  4.5:1 (light / dark, over `raised`): `primary` pill 2.2 / 2.6,
  `destructive` pill 1.9 / 2.6, `raised` 2.3 / 3.5, `ghost` 1.7 / 2.2. The
  recipe to move to: a disabled pill = `accentSoft` fill + `text` label
  (8.00:1 light / 8.05:1 dark over `raised`); raised / ghost = `raised` (or
  transparent) + `muted` label (4.06:1 on `raised` light, 5.10:1 dark, 3.84:1
  on sand — above the 3.0 UI floor of the `muted` token); `disabledOpacity`
  then dims only non-text fills, borders and glyphs, never the label.

### Card

`raised` fill · `Metrics.radiusPanel` (12) · `Metrics.raisedCardShadow(c)` ·
padding `Metrics.paddingCard` (20), `flush` → 0 · stack gap `Metrics.cardGap`
(16). Header gap `Metrics.cardHeaderGap` (4): `Typography.sectionTitle` in
`text`, description `Typography.bodySmall` in `muted`. Footer:
`Metrics.gapControls` (8). Content `Typography.body` in `text`. No border,
ever — the panel separates from sand by a hairline ring and the tight drop, not
by a color change. Edge-to-edge tables inside a card: header row `secondary`,
row dividers 1px `border`, hovered row `secondary` (fine only).

### Field (Input / Textarea / FileInput)

Wrapper stack, gap `Metrics.fieldGap` (6). Label `Typography.fieldLabel` in
`text` (muted when the control is disabled). Control: fill `raised`, real 1px
border `border`, radius `Metrics.radiusControl` (8), padding 11 horizontal / 7
vertical, text `Typography.body` in `text`, placeholder `muted`,
`Metrics.fieldShadow(c)`.

**The container is the field — the toolkit's entry is transparent** (`FieldSkin`,
`Sources/PangrupaUI/FieldSkin.swift`). GTK used to paint its own opaque box on
every entry, which hid the container and added a second surface; the skin
removes it, so the container above is exactly what the user sees and the entry
supplies only the glyphs and the caret (in `text`). Never ship a bare
`TextField` with no container: on the palette it has no boundary but the focus
ring.

**Focus is the container's, not the entry's.** The skin flattens
`entry:focus-within` to `outline: none` and draws one `Metrics.focusRingWidth`
(3 px) outline on the **field container** instead
(`View.fieldFocusRing()` → class `fieldFocus`, lit by a focus controller on the
entry inside it, so a button in the same container — the composer's attach and
Send — never lights it). The outline is `outline: 3px solid focus;
`outline-offset: -3px; border-radius: 8px`; measured on GTK 4.22.4 the negative
`outline-offset` clamps at the box edge, so a hugging band paints over the
container's own outer 3 px (a closed frame). A field carries no ink class: a
sand-side field rings in `focus` (espresso, 9.72:1 on `raised`, 8.71 on sand)
and the rail field, a sand island in the espresso rail, rings in `focus` over
the island (measured 1484–1516 px, 8.7:1) — `FieldSurface(onRail:)` adds no
ring class. Hover (fine, enabled): edge
becomes `borderStrong` (clay). Invalid: edge `danger`, message replaces the
hint; the ring stays `focus` (the skin has no separate invalid ring). Disabled:
fill `secondary`, border transparent, no shadow, label `muted`. Message
`Typography.fieldMessage`: hint in `muted`, error in `danger`. Textarea min
height 96, vertical resize. File input: 3pt padding, the native button part is
`secondary` fill (hover `secondaryHover`), radius `Metrics.radiusControl`, 13pt
semibold.

**On the ink rail the field is a sand island.** A search or filter entry inside
the sidebar (the rail is `accentFill` espresso) uses `Surface.railField` =
`onAccent` sand `#E4E0E1` (dark: the field colour itself), no hairline, with the
entry's `text` espresso ink and a `muted` glyph and placeholder — the one input
that can be read on ink. `FieldSurface(onRail:)` adds no ring class: the field
is its own sand island and the plain `focus` hug is the contrast over it
(measured 1484–1516 px, 8.7:1).
`muted` is 1.00:1 on the rail, so it is never used for the rail field. While the
field holds the keyboard it reads 3 px larger. `linen` 14 %
hairlines are for rows and dividers on the rail, never for a field box. On the
sand side (settings sheet, inspector, composer) the field stays `raised` +
`border` as above; `secondary` is only for a field that is deliberately a linen
control, which spends the 5 % linen cap.

### Choice (Checkbox / Radio)

Box `Metrics.choiceBoxSize` (18): fill `raised`, shadow `Metrics.choiceShadow(c)`,
radius `Metrics.radiusSmall` (4) for checkbox, `Metrics.radiusControl` (8) for
radio. Checked: fill `accentFill`, mark/dot in `onAccent`,
`Metrics.choiceCheckedShadow(c)`. Focus: `Metrics.choiceFocusedShadow(c)`.
Invalid: edge `danger`. Disabled: opacity 0.5, label `muted`. Label to the
right, min height 30 (44 on coarse), `Typography.body` in `text`.

### Chip / Pill

Height `Metrics.chipHeight` (24), radius `Metrics.radiusControl` (8) for a
square chip, `Metrics.radiusPill` for a pill, padding horizontal
`Metrics.chipPaddingHorizontal` (10). Unselected: fill `secondary`, label `text`,
font `Typography.label` (13 semibold) or `Typography.caption` for a count,
shadow `Metrics.chipShadow(c)`; fine hover `secondaryHover`. Selected: fill
`accentFill`, label `onAccent`, shadow `Metrics.solidFillShadow(c)`. Status
chip: keep the `secondary` fill, put a `danger`/`success`/`warning` dot (8pt)
next to a `text` label — status *text* on `secondary` is below 4.5:1.

### Code block

A code card is a card, never chrome, so a `pgs` block inside the chat column
must not be linen. Two fills, one radius (`Metrics.radiusPanel` 12), padding
16, `Typography.monoCode`:

| Variant | Fill | Text | When |
| --- | --- | --- | --- |
| **standard** | `raised` | `text` (espresso/sand) | the default. Its header row *may* be a one-row `secondary` band — a bounded control, not a panel |
| **ink card** | `accentFill` — espresso `#493628` (light) / linen `#D6C0B3` (dark) | `onAccent` (8.71:1 light, 6.54:1 dark) | **the documented ink-filled card exception, both themes**: an `accentFill`-filled card is allowed here and nowhere else — it is the *ink-first* composition device (in light the largest ink object inside the content column, 7.7 % of a 1280×800 frame; in dark the same card is a linen light mass). A code card **may be ink**; a panel, a list, an input or the chat column never may (`design-gate.py` C1's allow-list: a `CodeCard`/editor struct) |

Boundaries: 1px `border` inside a standard card, `Metrics.chipShadow(c)`
standalone (an ink card needs neither — it separates from sand at 8.71:1),
radius `Metrics.radiusPanel` (12) on both. Scrolls horizontally; never clipped,
never wrapped. Header row (language label, copy button): on a standard card
`Typography.caption` in `muted`, copy button = ghost icon button 30×30 in
`muted`, fine hover `text` on `secondary`; on an `accentFill` card the header
label and copy glyph are `onAccent` at **72 %** in light (5.38:1 — `muted` is an
ink token and disappears on espresso) and **full `onAccent`** in dark (the 72 %
step lands at 3.58:1 on linen, under AA), with the fine hover always full
`onAccent`. Copy feedback:
label becomes "Copied" in `success` for `Metrics.copyFeedbackDuration` (1.2s)
for **every** payload — there is no long-payload variant (on an `accentFill`
card use `onAccent` and the word only — the light `success` is unreadable on
espresso). Only the composer's notice row holds longer, `Metrics.noticeDwell`
(2.4s); the settings sheet's `Saved` acknowledgement holds
`Metrics.saveFeedbackDwell` (2.0s). Highlighting:

- **standard card** — only `text`, `muted`, `accent`, `success`, `danger`, no
  new hues.
- **ink card — no colour syntax highlighting.** The light-theme status hues sit
  at 1.7–1.8:1 on espresso and clay is 3.52:1 (large glyphs and rules only),
  so the code stays plain `onAccent` mono text with `onAccent` at 72 % for
  comments. A clay glyph or a 2px `accent` header rule is allowed; a clay
  identifier is not.

### Viewer surface

Fill `viewerBackground` (the field: `#E4E0E1` light / `#1F1D1C` dark), radius
`Metrics.radiusPanel` (12), clipped, framed by a 1px `border` (or `borderStrong`
when focused). Grid lines `viewerGrid` at 1pt — **ink**, 12 % (composite over
the canvas if the renderer has no alpha: `#D1CCCB` light / `#35312E` dark);
origin and ground-axis rules `viewerEdge` (clay 60 % in **both** themes,
`#C2AB9B` over sand). Rasterizer clear color: `viewerBackground` (or
`Palette.sand` for a neutral clear, `RGBTriple(c)` for floats). HUD text in
`text` (8.71:1 on sand); HUD chips fill `secondary` with `text`. The viewer is
a region, not a raised control: no bevel, no drop, no highlight. Because the
canvas is the same sand as the field, the frame and the grid carry the
separation — that is what keeps the 60 % share honest.

**The solid is neutral, not clay.** A generated part is drawn from the neutral
tokens: base face `solidTone` (`#AFA6A2` light / `#626160` dark), lit and shaded
faces through `Metrics.solidFace(shade, c)` (`solidLit` / `solidShade`), and the
outline plus facet seams in `solidEdge` (espresso light / sand dark) at 1–1.5
pt. Edge against the base tone is 4.79:1 (light) / 4.73:1 (dark). Clay on a
solid means one thing only — **selected or hovered**: a selected part fills its
faces with `accent` (clay) and keeps the `solidEdge` outline, a hovered one
overlays `accentSoft`. No clay faces, no clay grid, no clay shadows anywhere
else in the viewer.

### Nav rail (sidebar)

**In light the sidebar is the ink mass: the rail is `accentFill` (espresso
`#493628`) with `onAccent` (sand) labels.** It carries the 30 % role of the
60:30:10 rule on its own — a 240 px rail is **18.8 %** of a 1280×800 frame — so
the rail is the largest single ink object in the app and the rail must not be
sand or linen. In dark the rail is `raised` (charcoal + 5 % white) with `text`
(sand) labels; every row below uses the light column unless noted.

| Rail part | Token | Contrast |
| --- | --- | --- |
| row label, group heading | `onAccent` (sand) | **8.71** |
| **row glyph, gear, part tile glyph, dock glyph** | `iconOnAccent` (sand — the glyph token on a fill; same value as `onAccent`) | **8.71** |
| the active glyph on the rail (active tile, selected row glyph) | `accent` (clay) | **3.52** (clears the 3:1 icon floor) |
| secondary text (row meta, count, hint) | `linen` — **never `muted`** (espresso 68 % on espresso is 1.00:1) | **6.54** |
| row under fine hover | `accentFillHover` `#5B4534` | 6.87 / 5.14 |
| selected row | `accentSoft` over espresso `#5F4837` + a 3 × 16 pt `accent` (clay) bar on the leading edge | 6.51 sand / 4.89 linen |
| divider, hairline, trailing-edge rule | `linen` at **14 %** (`#5D493B` composited) — a `border` espresso line is invisible on espresso | 1.35 (hairline) |
| focus ring | `onAccent` (sand), 3 pt at 3 pt offset — **never `focus`** (espresso on espresso) | **8.71** |
| the rail's search field | fill `accentFillHover` `#5B4534`, 1 px `linen` 14 % ring, `onAccent` text, `linen` placeholder — the ink-side field; **never `raised`/`secondary` inside the rail** (a pale box breaks the ink mass) | 6.87 text / 5.14 placeholder |
| part-row tile, default | fill `accentFillHover`, glyph `linen` | 5.14 |
| part-row tile, active | fill `accent` (clay), glyph `onAccentClay` (espresso) | 3.52 (glyph) |
| badge / count pill | fill `accent` (clay), label `onAccentClay`, `Typography.caption` semibold, digits only | 3.52 (large) |
| quiet variant of the rail | body `accentFillHover` with `onAccent` labels — a second ink step, never a linen panel | 6.87 |

Row height `Metrics.rowHeight` (32), radius `Metrics.radiusControl` (8),
padding horizontal 8 inside a rail padded 8, gap 8 to an 18 pt icon. Group
heading: `Typography.sectionLabel` (11 pt semibold small caps) in `onAccent`
at 72 % (5.38:1). **No rail row wears `secondary` (linen), `raised` or a
`secondary` band** — on an ink surface those read as a pale slab, which is the
tan chrome the rule bans. Hover, selected and focus are the three ink-surface
values above; the clay budget comes from the 3 × 16 pt indicator, the active
tile and the badge, not from the rail body.

The top bar: `surface` (sand), height `Metrics.headerHeight` (44), a 1 px
`border` rule at the bottom. The right-hand inspector: **body `surface`, cards
`raised`**, and linen only as a small bounded tint — a chip, a secondary
button, a one-row table header — never a panel body and never a header band
across the full width.

### Chat bubble

Transcript on `surface`, padding 16, gap 12, max bubble width ~72 % of
`Metrics.chatPanelWidth`.

| | Fill | Text | Radius | Padding | Shadow |
| --- | --- | --- | --- | --- | --- |
| User | `accentFill` (espresso) | `onAccent` (sand) | 8, trailing-bottom corner 4 | 12 horizontal, 8 vertical | none — the ink fill carries the emphasis |
| Assistant | `raised` (never `secondary`) | `text` | 8, leading-bottom corner 4 | 12 horizontal, 8 vertical | `chipShadow` ring (no drop): it sits *in* the transcript |
| Error | `raised` | `danger` | as assistant | as assistant | as assistant |

**The user bubble is the ink fill — `accentFill` + `onAccent` (8.71:1).** It is
one of the four ink carriers of the 30 % role (nav rail, ink code card,
primary CTAs, the user bubble) and the only ink object inside the chat column,
so the transcript reads as sand with ink in it. The `accentSoft` wash variant
(`text` on `#E0D6D1` over `raised`, 8.00:1) is a budget trade — it moves ~0.4 pt
from ink to clay — and is allowed **only when ink ≥ 25 % and clay ≤ 6 % without
it**. A `secondary` (linen) bubble is banned: a pale slab in the transcript.
**The assistant bubble is `raised`, never linen** — a bubble is a card, and
linen is the quiet tint; a linen bubble is a 6–8 pt slab that breaks the linen
cap (it was tried and reverted).

Body `Typography.body`; timestamps and metadata `Typography.caption` in
`muted`. A streaming response shows a 2pt `accent` caret at the end of the text,
blinking on a 1s step (skipped under reduced motion). Copy message = ghost icon
button 30×30, feedback per `Metrics.copyFeedbackDuration`.

### Menus, popovers, tooltips

Fill `raised`, radius `Metrics.radiusPanel` (12), padding 4–8,
`Metrics.popoverShadow(c)`. Item height 32, radius `Metrics.radiusControl` (8),
`Typography.body` in `text`, fine hover `secondary`, disabled `muted` at
opacity 0.45, keyboard focus as a 3px inset `focus` ring at 3pt offset. The
panel cross-fades (`Metrics.panelFadeDuration`, 160ms) for pointer interaction
only; it never scales. A settings pane rises `Metrics.riseOffset` (8pt) while
it fades in over `Metrics.riseDuration` (160ms).

### Scrollbar

Thumb `muted` at 0.35 alpha, fine hover 0.60, active 0.70, width 4, radius
`Metrics.radiusPill`, inset 2 from the track. Hidden when the content fits and
hidden entirely when the platform draws its own scrollbar.

### Brand emblem

`Emblem.image(pixels: Int) -> RGBAImage` (from `PangrupaGeometry`) is the one
art source: the app icon set, the empty-state mark and the top-bar tile all call
it. It returns a `pixels × pixels` RGBA bitmap, **full-bleed** — the tile fills
the whole square, and everything outside its rounded corners
(`Emblem.cornerFraction` 0.26 of the edge) has `alpha == 0`. Drawing is
supersampled `Emblem.supersample` (4×), box-filtered, capped at
`Emblem.maxWorkingEdge` (2048 px per side) so a 1024 px icon supersamples twice.

Fixed brand colors (identical in both themes): tile `Palette.espresso`
`#493628`, top face `Palette.clay` `#AB886D`, left face `Palette.linen`
`#D6C0B3`, right face `Palette.linen` at 58 % over the tile. The in-app mark
may use `Emblem.image(pixels:colors:)` — tile `accentFill`, top `borderStrong`,
left `onAccent`, right `onAccent` at 58 %.

---

## 6. Motion, hover and focus

- **Only a button scales on press.** `pressScale` 0.98 on fine pointers,
  `pressScaleCoarse` 0.97 on coarse, from the center, down over
  `pressDuration` (0.10s), releasing over `releaseDuration` (0.16s) with
  `easeOut`. **Never translate on press.** Skip the scale for reduced motion,
  disabled and loading buttons.
- **Shadows snap; they are never animated.** A pressed solid fill drops its
  elevation outright; a pressed outline button drops the outer shadow and keeps
  the ring.
- **Only `transform`, `background-color`, `color`, `border-color` and `opacity`
  transition** (0.16s, `easeOut`). No `transition: all`, no animated
  `box-shadow`.
- **Hover applies only under `(hover: hover) and (pointer: fine)`.** On a
  coarse pointer there are no hover styles at all and every target is at least
  44pt.
- **Focus is always visible**: `focusRingWidth` 3 — `#493628` espresso on the
  sand side (`#D6C0B3` linen in dark). The ring belongs to the **field
  container** (`*.fieldFocus`) and to every GTK button (`button:focus-visible`,
  never the toolkit's accent blue `#3584e4`). Every band sits **inside the
  control's own box** and takes the ink of whatever is painted under it: the
  parent when the control is transparent, the control's own fill when it paints
  one.
  - plain `focus` hug (`outline: 3px solid focus; outline-offset: -3px;
    border-radius: 8px`): fields, `raised` / `ghost` buttons — over sand
    8.71:1, over `raised` 9.72:1;
  - `onInk` (`View.inkFocusRing()` → `button.onInk:focus-visible`):
    `outline-color: onAccent`, same hug — a **transparent** control on an
    `accentFill` parent (code card Copy / Collapse, chip `✕`): sand over the
    light espresso card 8.72:1, espresso over the dark linen card 6.54:1;
  - `onRail` (`View.railFocusRing()` → `button.onRail:focus-visible`):
    `outline: 3px solid <railRing>`, same hug — a transparent control on the
    rail (part rows, footer `Settings`, compact tiles and `+` / gear): **sand in
    both themes** (`isDark ? text : onAccent`), 8.72:1 light, 9.74:1 dark
    53,51,50;
  - `inkFill` (`View.inkFillFocusRing()` → `button.inkFill:focus-visible`):
    `outline: 3px solid onAccent; outline-offset: -5px; border-radius: 6px` — an
    **inner frame** for the filled `accentFill` pill (Save, Send, Stop, Export,
    studio CTA, a selected provider cell or tab): sand inside espresso 8.72:1
    light, espresso inside linen 6.54:1 dark;
  - `dangerFill` (`View.dangerFillFocusRing()`): the same inner frame in
    `onDanger` — sand inside `dangerFill` 5.26:1 light;
  - `railTile` (`View.railTileFocusRing()`): inner frame in the tile's own ink,
    `railStrongInk` (espresso both themes) — inside the sand tile 8.9:1 light,
    inside the linen tile 6.54:1 dark (rail `+ New`);
  - `onClay` (`View.clayFocusRing()`): inner frame in `onAccentClay` (espresso)
    — inside a clay toggle 3.54:1 both themes.
- **Why the band is inside the box.** Measured on GTK 4.22.4 (a real 120×40
  pill, 4× crop of the rendered frame): a **positive** `outline-offset`
  paints **nothing but 32 corner pixels** — GTK draws the band outside the
  widget's own allocation and clips it. That is why the 2 px-gap design
  measured Save **0 px** on focus and rail `+ New` **32 px**: every ring given a
  positive offset was invisible. `outline-offset: -3px` is clamped at the box
  edge (band over the control's own outer 3 px, **closed** on all four sides —
  Cancel 612 px, Reset 906, Close 348, rail rows, clay toggles 364, fields
  1354/1210), and `-5px` is honoured: a **closed inner frame at depth 2..4 px**
  inside the box that follows `border-radius` (864 px on the pill; r=2 → 876,
  r=18 → 944). A band drawn inside a filled pill is painted over the pill, so a
  hugging `focus` melts into the ink and `onAccent` on a light parent is
  1.16:1 — the fill's own ink at `-5px` is the only colour that reads.

  | control | class | ring | contrast behind the band |
  | --- | --- | --- | --- |
  | filled `accentFill` pill: `primary` (Save, Send, Export, studio CTA, Stop), a selected provider cell on the linen track, a selected tab | `inkFill` | `onAccent`, inner frame `-5px`, radius 6 | 8.72 inside espresso (light) · 6.54 inside linen (dark) |
  | filled `dangerFill` pill: `danger` | `dangerFill` | `onDanger`, inner frame `-5px`, radius 6 | 5.26 inside `dangerFill` (light) |
  | filled `inverse` tile on the rail (`+ New`) | `railTile` | `railStrongInk`, inner frame `-5px`, radius 6 | 8.9 inside the sand tile (light) · 6.54 inside the linen tile (dark) |
  | filled clay toggle: `IconButton(active: true)` | `onClay` | `onAccentClay`, inner frame `-5px`, radius 6 | 3.54 inside clay (both themes) |
  | transparent on an **`accentFill`** parent: the code card's Copy / Collapse, a chip's `✕` | `onInk` | `onAccent`, hug `-3px`, radius 8 | 8.72 on the light espresso card · 6.54 on the dark linen card |
  | transparent on a **rail** parent: rail row / tile, rail footer `Settings`, `IconButton` on the rail, compact rail `+` / gear | `onRail` | sand ring, hug `-3px`, radius 8 | 8.72 on the light espresso rail · 9.74 on the dark rail 53,51,50 |
  | `raised`, `ghost` (Cancel, Retry, Reset) | none | `focus`, hug `-3px`, radius 8 | 9.72 on `raised` · 8.71 on sand |
  | field container (`*.fieldFocus`: `FieldSurface()`, the rail search field, settings / inspector inputs) | none | `focus`, hug `-3px`, radius 8 | 8.71 on sand · 8.7:1 measured on the rail field island (1484–1516 px) |

  `inkFocusRing(when:)`, `inkFillFocusRing(when:)` and the other `-when:` shims
  re-read their condition on every commit (`.onCreate` + `.afterUpdate`), so a
  selected cell or tab carries `inkFill` only while it is selected.
  `ActionButton` picks its shape itself: `ActionButton.ring(kind:)` →
  `.inkFill` for `primary`, `.dangerFill` for `danger`, `.railTile` for
  `inverse`, `.none` for raised/ghost (tested in `FieldSkinTests`).
  `IconButton(onInk:)` carries `onRail` on the rail and `clayFocusRing(when:)`
  when `active`; rail rows, the rail footer, the code-card buttons, Export and
  an ink-filled cell or tab carry their class at the call site. No field
  carries an ink class (`*.fieldFocus.onInk` / `onRail` / `inkFill` are
  deleted). Choice boxes keep their concentric `choiceFocusedShadow`.
- **Select / combobox panels fade (160ms) for pointer interaction only and stay
  at full size on press.** Keyboard navigation and filtering are immediate.
- **Reduced motion**: no press scale, no transitions, spinner period
  `spinnerDurationReduced` (1.6s).
- **Copy feedback** `copyFeedbackDuration` (1.2s) for every payload; the composer's notice row keeps `noticeDwell` (2.4s) and the settings sheet's `Saved` acknowledgement keeps `saveFeedbackDwell` (2.0s).

## 7. Accessibility

### Verified contrast pairs (WCAG 2.x, measured on the shipped values)

Translucent tokens (`muted`, `iconMuted`, `border`) are composited over the
surface they sit on before measuring — that is what the tests do.

Both themes, ≥ 4.5:1:

| Pair | Light | Dark |
| --- | --- | --- |
| `text` on `surface` | **8.71** | **12.83** |
| `text` on `raised` | **9.74** | **11.17** |
| `text` on `secondary` | **6.54** | **9.52** |
| `text` on `secondaryHover` | **5.99** | **8.31** |
| `onAccent` on `accentFill` | **8.71** | **6.54** |
| `onAccent` on `accentFillHover` | **6.87** | **6.70** |
| `onDanger` on `dangerFill` | **5.12** | **5.21** |
| `onDanger` on `dangerFillHover` | **5.74** | **4.78** |
| `danger` on `surface` | **5.12** | **7.33** |
| `success` on `surface` | **4.77** | **7.78** |
| `warning` on `surface` | **4.77** | **8.16** |
| `accent` (clay) on `surface` | 2.48 (tint only) | **5.18** |
| `accent` (clay) on `secondary` | 1.86 (tint only) | 3.84 (non-text only) |
| `text` on `accentSoft` (over surface) | **7.29** | **9.20** |
| `text` on `accentSoft` (over `raised`) | **8.00** | **8.05** |
| `onAccentClay` (espresso) on clay `accent` | 3.52 (large text only) | 3.52 (large text only) |

**The icon channel (both themes, ≥ 3:1 on every surface, ≥ 4.5:1 for `icon`)**:

| Pair | Light | Dark |
| --- | --- | --- |
| `icon` on `surface` | **8.71** | **9.63** |
| `icon` on `raised` | **9.74** | **8.39** |
| `icon` on `secondary` | **6.54** | **7.15** |
| `icon` on `secondaryHover` | **5.99** | **6.24** |
| `icon` on `accentSoft` (over surface / over `raised`) | **7.29 / 8.00** | **6.91 / 6.04** |
| `iconMuted` on `surface` / `raised` / `secondary` | 3.84 / 4.06 / 3.30 | **5.63 / 5.10 / 4.52** |
| `iconMuted` on `secondaryHover` | 3.14 | **4.07** |
| `iconActive` on `surface` / `raised` / `secondary` | **8.71 / 9.74 / 6.54** (ink) | **5.18 / 4.51 / 3.84** (clay) |
| `iconActive` on `secondaryHover` | **5.99** | **3.35** |
| `iconActive` on `accentSoft` (over surface / over `raised`) | **7.29 / 8.00** | **3.71 / 3.25** |
| `iconOnAccent` on `accentFill` / `accentFillHover` | **8.71 / 6.87** | **6.54 / 6.70** |
| `accent` (clay) on the light ink rail | **3.52** — the only clay glyph in light | n/a |
| `icon` / any glyph on `accentFill` | 1.00 — **never** (use `iconOnAccent`) | 1.00 — **never** |

**On the light ink mass** (the espresso rail, the ink code card, the user bubble,
the primary CTAs) the rules flip — these are the only legal ink-surface pairs:

| Pair on `accentFill` (espresso `#493628`) | Contrast |
| --- | --- |
| `onAccent` (sand) — primary text | **8.71** |
| `linen` — the only "muted" allowed on ink (row meta, hint) | **6.54** |
| a `accentFillHover` fill `#5B4534`: sand **6.87** / linen **5.14** | **6.87** |
| `accentSoft` over espresso `#5F4837`: sand **6.51** / linen **4.89** | **6.51** |
| `onAccent` at 72 % (`#B9B0AD`) — comments, header meta | **5.38** |
| `accent` (clay) — selected-row bar, active tile, badge | 3.52 (non-text, 3:1) |
| `linen` 14 % hairline `#5D493B` | 1.35 (hairline) |
| `muted` (espresso 68 %) | 1.00 — **never** (use `linen`) |
| `focus` (espresso) | 1.00 — **never** (use `onAccent`) |
| light `success` / `warning` / `danger` | 1.7–1.8 — **never** |

Supporting text (≥ 3.0 is the floor):

| Pair | Light | Dark |
| --- | --- | --- |
| `muted` on `surface` | 3.84 | **5.63** |
| `muted` on `raised` | **4.06** | **5.10** |
| `muted` on `secondary` | 3.30 | **4.52** |
| `danger` on `raised` | **5.73** | **6.39** |
| `danger` on `secondary` | 3.85 | **5.45** |
| `success` on `raised` | **5.33** | **6.77** |
| `warning` on `raised` | **5.33** | **7.10** |

Non-text UI (3:1 is the rule):

| Pair | Light | Dark |
| --- | --- | --- |
| `focus` on `surface` | **8.71** | **9.63** |
| `focus` on `secondary` | **6.54** | **7.15** |
| `borderStrong` on `surface` | 2.48 (see limit 5) | **5.18** |
| `border` over `surface` | 1.22 (hairline) | 1.36 (hairline) |
| `solidEdge` on `viewerBackground` | **8.71** | **12.83** |
| `solidEdge` on `solidTone` | **4.79** | **4.73** |
| `solidEdge` on `solidShade` | **3.44** | **7.22** |
| `solidEdge` on `solidLit` (lit face) | **5.68** | **3.39** |

**Known limits, and what to do about them.**

0. The linen tint carries content safely: espresso on `secondary` is **6.54:1**
   and on `secondaryHover` **5.99:1** in light (9.52 / 8.31 in dark). In dark
   `accentFill` is linen, so the `onAccent` label on it is **6.54:1**.
1. `muted` is translucent ink (espresso 68 % light / linen 72 % dark) by
   decision, so in light it lands at 3.3–4.1:1 rather than 4.5:1. Use it for
   supporting text — hints, captions, metadata, placeholders — at 12 pt or
   larger; anything that must pass AA for body copy uses `text` (8.71:1). **It
   is never used on an ink fill** (espresso on espresso is 1.00:1) — on ink the
   supporting colour is `linen` (6.54:1).
2. `accent` is clay in both themes: 2.48:1 on sand, 1.86:1 on linen, 3.52:1 on
   espresso, 5.18:1 on charcoal, 3.84:1 on dark `secondary`. It is an accent
   **tint** (active indicators, selected icons, hover fills, thick rules) and is
   never the only carrier of meaning — pair it with weight, an underline, a
   fill, or text. Accent *text* is `text` + underline, or `accentFill` +
   `onAccent` on a chip or button.
3. Status text on light `secondary` (linen) falls below 4.5:1 (3.7–3.9:1). Put
   status text on `surface`/`raised`, or keep the label in `text` and pair it
   with a status dot. In dark all three pass (≥ 5.4:1).
4. `border` is a hairline by design (1.22:1 light / 1.36:1 dark). An invalid
   field therefore never relies on the edge color alone — it also shows a
   `danger` message and a `danger` focus ring. Emphasised edges use
   `borderStrong`.
5. `borderStrong` (clay) on sand is 2.48:1 — under the 3:1 non-text floor, so in
   light it is drawn 2 pt thick or paired with text; the `danger` ring and
   message carry the meaning of an invalid field.
6. The solid's lit face against the edge is 5.68:1 in light and 3.39:1 in dark —
   both clear the 3:1 non-text floor, but the silhouette is still carried by the
   edge on the field (8.71:1 light / 12.83:1 dark) and the form by the edge on
   the base tone (4.79 / 4.73). Never separate a selected part by face shading
   alone: the selection is `accent` faces plus the `solidEdge` outline.
7. `muted` on `secondary` is 3.30:1 (light) — the lowest pair in the set (4.52:1
   in dark). It is a supporting-text token, never body copy, and never the only
   sign of an interactive state.
8. **Icons have their own channel** (`icon`, `iconMuted`, `iconActive`,
   `iconOnAccent`). A glyph must never take a text token: in light `text` happens
   to be an ink that works everywhere, but in dark the same token family is
   remapped and an ink glyph on a charcoal panel is 1.10:1 (the gear and the
   part cube were invisible). The one asymmetry: `iconActive` is ink in light
   (clay is 2.48:1 on sand) and clay in dark (3.84–5.18:1); on the light ink
   rail the active glyph is `accent` (3.52:1), never `iconActive`.

### Other rules

- Contrast never depends on color alone.
- Every target is at least 44pt on a coarse pointer (`Metrics.touchTargetMinimum`).
- Focus is never removed; the ring is one 3 pt outline in `focus` on the field
  container and on every button (`onAccent` on ink), never the toolkit blue.
- A disabled control dims its **fill**, never its **label**: the label holds
  ≥ 4.5:1 on the background it is painted on in every state, and a
  confirmation (`Saved`, a copy ack) is full-contrast feedback, not a disabled
  control — never `Metrics.disabledOpacity` on a confirmation pill (§5 Button:
  the old dimmed `Saved` measured 1.47:1; the sheet now ships the
  full-contrast confirmation).
- Reduced motion drops the press scale and every transition.
- All values are `Equatable, Sendable` and `PangrupaDesignTests` locks the
  palette, the token table, these contrast pairs and every metric constant.

---

## 8. Acceptance rule: the screenshot palette share

The 60:30:10 rule is measurable, and it is a gate on the shipped look. The
measurement runs on real screenshots of the running app in the **light** theme
(the default): **1280×800**, in both the **chat** state (empty / model-less)
and the **model** state (a part generated in the viewer), plus the **settings
modal** (§8.5). Dark is checked separately (§8.6).

The rule is read the way the worked examples in the composition video the user
sent apply it: **60 % field, 30 % deep ink carried as real mass, 10 % a small
loud accent, no pale mid-tone slab.** Our earlier frames spent the 30 % on a
pale tan (linen at 18 %) and starved the ink, which is why they read as
washed-out beige; the bands below are the fix.

### 8.1 The metric

1. Downscale the frame to **320×200** with a box filter (this kills text
   antialiasing noise without changing the area shares).
2. Convert every pixel to **CIE Lab** (sRGB → linear → XYZ D65 → Lab).
3. Classify each pixel by ΔE*ab to the **nearest anchor**, then fold anchors
   into buckets. Light anchors: `surface` `#E4E0E1` / `raised` `#EFECED` →
   **field** (hairlines composite to `#D1CCCB` and land here); `accentFill`
   `#493628` / `text` / `accentFillHover` `#5B4534` / `muted` over sand
   `#7B6C63` and over `raised` `#7E7067` → **ink**; `secondary` `#D6C0B3` /
   `secondaryHover` `#CEB8AB` → **linen**; `accent` (clay) and `accentSoft`
   over `surface` `#D7CDC7` / over `raised` `#E0D6D1` → **clay**; the solid
   faces `#AFA6A2` / `#BDB6B3` / `#978B84` → a **neutral bucket**, reported
   separately and counted in none of the four bands. No status colors, no
   `white`/`black` carriers, nothing excluded.
4. Report the shares (they sum to 100 %) and the four bands: **field**,
   **ink**, **clay**, **linen** (plus the neutral bucket).

Use ΔE rather than plain RGB distance: both agree on these colors except at the
sand↔clay boundary (a dimmed field flips to clay at 27 % scrim in RGB distance
and 33 % in ΔE; the scrim token is 24 %, under both).

### 8.2 Pass criteria (light, 1280×800, chat **and** model state)

| Gate | Target | Pass |
| --- | --- | --- |
| **field = sand** | the 60 of 60:30:10 | **55–65 %** |
| **ink = espresso mass** | the 30 | **25–30 %** |
| **accent = clay** | the 10 | **8–12 %**, hard cap **15 %** |
| **quiet linen tint** | — | **≤ 5 %** — a cap, not a band |
| perceptual 1 | — | the **nav rail (sidebar body) classifies as espresso (ink)** — it is the largest ink object at 18.8 %; the top bar, chat column and inspector body classify as sand |
| perceptual 2 | — | no single clay object bigger than the accent budget: no clay panel, no clay canvas, no clay chrome |
| perceptual 3 | — | the 3D solid classifies as a **neutral** — never clay, never ink |

**Sparse states and real interaction frames are judged with a floor, not the
bands** (supervisor, 15:1xZ — replaces the earlier `empty` 65–85 / ink ≥ 12 /
clay 4–12 band).

| Frame | Rule |
| --- | --- |
| `empty` (no part, no solid, no transcript) | **floor**: field ≤ 80, ink ≥ 14, clay ≥ 4 |
| interaction frames `i-*` (a real click / keystroke, not `--preview`) | **the same floor**: field ≤ 80, ink ≥ 14, clay ≥ 4 |
| other auxiliary states (`guides`, `attach`, `busy`, `error`, `photo`, `acp`) | floor: field ≤ 65, ink ≥ 15, clay ≥ 4 |
| canonical `chat` / `light` / `model` / `running` | the locked bands above, no floor |

`photo.png` measures field **66.0** against the aux floor's ≤ 65 — a **documented
1 pt exception** (a photo chip's thumbnail is a neutral image on the tray); the
floor rule itself stays.

Why the empty floor is 14 and not 15: the rail is 240 pt of a 1440×900 window =
**15.6 % of the area**, and the top bar plus the gutters take the rest — ink
14.7 on `empty.png` is the right geometry, not a design miss. Do not add ink
mass to the empty frame to clear a threshold.

**Dark**: field 55–65 %, structure **≥ 28 %** (hard, fail below), target
**≥ 30 %**, clay 8–12 %. The shipped `dark.png` measures **56.5 / 31.3 / 8.3**
— field inside 55–65, structure above the ≥ 30 target, clay inside 8–12: it is
inside the target, not on the boundary.

**The ink band is landed by two objects.** The nav rail (240 × 800 = **18.8 %**)
and the ink code card (360 × 220 = **7.7 %**) come to **26.5 %** together — in
band before a single glyph is counted. They are the load-bearing pair: if the
rail is sand or the card is `raised`, ink cannot reach 25 %. The margin on top:
user bubble ~0.4 %, primary CTA ~0.4 %, type + icons ~3 % (an upper bound —
antialiased glyphs average into the field at 320×200).

**The clay band is landed by the list in §8.3**, mid-band at ~9 % when every
row of it is present.

**Linen is a cap, not a band.** Linen is for **bounded controls only** — a
chip, a hover, a secondary button, a segmented track, a one-row table header.
There is **no full-bleed linen** anywhere: never a panel body, never a header
band, never the rail, never a bubble.

**Two measurement rules that change the verdict.**

1. **Light is measured on both the chat and the model state.** They are not
   redundant: in the model state the 3D solid's neutral pixels sit between the
   field and the ink, and they otherwise read as *ink* (or, worse, as clay). A
   frame passes only if both states pass.
2. **Dark is measured with the same ΔE\*ab classifier**, with the anchors taken
   from the dark `ThemeColors` (§8.6) — not with a nearest-of-four on the brand
   palette. On charcoal the field, `raised` and the lifted surfaces are all
   charcoal-family, so a nearest-of-four collapses them into espresso.

### 8.3 Budget worksheets (1280×800: 1 % ≈ 10 240 px · 1440×900: 1 % ≈ 12 960 px)

**Ink — the 30 %, carried as mass.** This is the shopping list that reaches
25–30 %:

| Ink carrier | Size | Share |
| --- | --- | --- |
| **the nav rail (sidebar body)**, `accentFill` espresso | 240 × 800 | **18.8 %** |
| **the ink code card**, `accentFill` + `onAccent` | 360 × 220 | **7.7 %** |
| the user chat bubble, `accentFill` + `onAccent` | 260 × 44 | 0.43 % |
| the primary CTA (Export / New / Send / Save) | 104 × 36 | 0.37 % |
| headings, body type, icons (upper bound; glyphs average into the field) | whole frame | ~3.0 % |
| **two carriers alone** (rail + ink card) | — | **26.5 %** |
| a full-height ink *panel body* other than the rail (**banned**) | 360 × 800 | 28 % |

The rail and the ink card are the pair; the bubble and the CTA are the margin.
Everything else in the app that is ink is *type*, not fill. At **1440×900** (the
capture size the studio is measured at) the same rail is **16.7 %** and the ink
card **6.9 %** — 23.6 % from the pair alone — and the measured 14:2x frame
reads **ink 25.3 %** with the bubble, the CTAs and type on top.

**Clay — the 10 %, loud and small.** Every element that pays into the clay
bucket under the ΔE classifier (`accent` clay itself, and `accentSoft` over
`sand` / `raised` only). Shares below are **1440×900** (1 % ≈ 12 960 px), the
capture size the studio is measured at.

| Clay carrier in this build | Size | Share |
| --- | --- | --- |
| the **chat header wash** — `accentSoft` over `surface`, "the current part" | header row, 1.9 % measured | 1.9 % |
| the **inspector hero block**, `accentSoft` over `raised` | 300 × 220 | 2.4 % |
| each further **open inspector block** (Dimensions / Export files / Script / Details), `accentSoft` over `raised` | 300 × 110 | ~1.1 % each |
| active dock / tool tile, clay `accent` fill | 40 × 40 | 0.12 % |
| millimetre meter / usage bar, clay fill | 220 × 8 | 0.14 % |
| pill badge, clay (`onAccentClay` label) | 44 × 20 | 0.07 % |
| the selected rail row's 3 × 28 pt clay bar | — | 0.01 % — a mark, not area |
| emblem clay face | 36 × 36 × 45 % | 0.05 % |
| **measured 14:2x frame** (header wash + hero wash only) | — | **6.4 %** |
| **with Export files open as well** (projection) | — | **≈ 9.2 % — mid-band** |
| \_not in this build\_: a "current model" picker card (2.8 %), a selected-model solid (2.1 %), a row of four clay chips (0.8 %) | — | — |

**The rule that lands the band here: the wash marks what you are looking
at.** One wash family — `accentSoft` over `sand`/`raised` — on the **chat
header** (the part the conversation is about) and on every **open** inspector
block (hero, Dimensions, Export files, Script, Details). It is one rule, it
scales with what the user opens (dropping a block closes its wash), and it
never paints a panel body or the window chrome. Together with the clay fills
(active tile, meter, badges, emblem face) the frame lands 8–12 % as soon as
three inspector blocks are open; a closed inspector leaves clay short, so the
chat header wash is the always-on carrier.

**The 3D solid stays neutral in the model state — it is not a clay carrier.**
A clay-filled solid would put the accent on the largest object in the canvas
(the opposite of "small and loud") and would swing with the model's size;
`design-gate.py` B and §8.2 perceptual 3 forbid it.

Three measured rules about what actually counts:

- **A wash counts only when it sits on sand or `raised`, one layer deep.** That
  is the composition the clay anchors are calibrated on (`accentSoft` over
  `surface` = ΔE 0.00 to its anchor, over `raised` = 0.00). **A wash on the ink
  rail is not clay** — `accentSoft` over espresso `#5F4837` sits 1.45 from
  `accentFillHover`, so the selected rail row counts as **ink** and its clay is
  the 3 × 28 pt indicator bar, not the row.
- **`accentSoft` over linen is not clay** (ΔE 2.46 from `secondaryHover` →
  linen). Never put a wash on a linen control and count it.
- **The viewer frame is not clay either**: `viewerEdge` (clay 60 %) over sand
  lands 4.88 from the dimmed-linen anchor → linen, and in dark it lands in the
  neutral bucket, 13.4 away. Put clay in the **scene** (selected faces,
  origin rule on a dark line), not in the frame.

**Linen — the cap (≤ 5 %).** Linen is a quiet tint on bounded controls only:

| Bounded linen element | Size | Share |
| --- | --- | --- |
| chip | 88 × 24 | 0.21 % |
| secondary button | 104 × 36 | 0.37 % |
| segmented control track | 220 × 36 | 0.77 % |
| nav-side row under fine hover | 228 × 32 | 0.71 % |
| one-row table header inside a card | 360 × 32 | 1.13 % |
| **a full-height linen sidebar body (banned)** | 240 × 800 | **18.8 %** |
| **a linen panel body (banned)** | 300 × 700 | **20.5 %** |

Three or four bounded items (≈ 1.5–2.5 %) are the whole linen budget; anything
bigger is a pale slab and moves the field out of band.

**Field skin — the entry paints nothing, the container is the field.** GTK used
to draw an opaque `#e6e6e6` box on every `GtkEntry`; that is why the captures up
to 13:48 show no container behind an input. `FieldSkin`
(`Sources/PangrupaUI/FieldSkin.swift`, one CSS priority step above the
toolkit's, rebuilt from the tokens on every theme change) flattens the whole
`entry` family: background transparent, no border, no padding, `outline: none`
on `entry:focus-within` too, ink `text`, placeholder `muted`, selection
`accentSoft` under `text`, block cursor `text`/`onAccent`.

**The ring is drawn by the container and by the button, not by the entry.**
Two rules carry the hug, both `Metrics.focusRingWidth` with
`outline-offset: -3px` — measured on GTK 4.22.4 the band hugs the widget's own
box (the rail-field probe shows the 3 px band over the outer 3 px of the field,
not a ring outside it): `*.fieldFocus { outline: 3px solid focus }`, lit while
an entry inside the container holds the keyboard (`View.fieldFocusRing()` →
`FieldRingLink.attach`, `EventControllerFocus` on every `Gtk.Entry` below the
container, which is why the class name is on the *container*: the entry is one
text line tall); `button:focus-visible { outline: 3px solid focus }`, which
overwrites the toolkit's accent blue. The `onInk` class (`View.inkFocusRing()`)
is added to `button.onInk:focus-visible { outline-color: onAccent }`: the walk
goes down from the inspected widget to **every `GtkButton` in its subtree**
(`InkRing.targets`; `inspect` on a `Button` hands over its container, css name
`widget` — measured on `ActionButton`, where the class on the container left
`gtk_widget_has_css_class(button, "onInk")` at 0), and to the widget itself
when the subtree holds no button. `inkFocusRing(when:)` re-reads its condition
on every commit (`.onCreate` + `.afterUpdate`), so a control whose fill is ink
only while selected — a segmented cell, a tab — gains and loses the class with
the state. The same walk applies `onRail`, `inkFill`, `dangerFill`, `railTile`
and `onClay` (`applyRingClass`).
**The band is inside the box; the ink is the ink under it.** Measured on GTK
4.22.4 (a 120×40 pill): a positive `outline-offset` paints nothing but 32
corner pixels — the band is drawn outside the widget's allocation and clipped —
so the 2 px-gap rings of the previous round were invisible (Save 0 px, rail
`+ New` 32 px). `-3px` is clamped at the box edge and paints a closed band over
the control's own outer 3 px; `-5px` is honoured and paints a closed inner
frame at depth 2..4 px, following the radius. So a **transparent** control hugs
at `-3px` and takes the parent's ink: `onRail` (`View.railFocusRing()`) — sand
in both themes (`isDark ? text : onAccent`, 8.72:1 light, 9.74:1 dark rail
53,51,50); `onInk` (`View.inkFocusRing()`) — `onAccent` on an `accentFill`
parent (sand on the light code card 8.72:1, espresso on the dark linen card
6.54:1). A **filled** control takes its fill's own ink in an inner frame at
`-5px`, radius `controlRadius - 2`: `inkFill` (`View.inkFillFocusRing()`) —
`onAccent` inside the `accentFill` pill (sand inside espresso 8.72:1 light,
espresso inside linen 6.54:1 dark); `dangerFill` (`View.dangerFillFocusRing()`)
— `onDanger` inside `dangerFill` 5.26:1; `railTile`
(`View.railTileFocusRing()`) — `railStrongInk` inside the sand / linen tile
(8.9:1 light, 6.54:1 dark); `onClay` (`View.clayFocusRing()`) — `onAccentClay`
inside clay 3.54:1.
`ActionButton.ring(kind:)` → `.inkFill` for `primary`, `.dangerFill` for
`danger`, `.railTile` for `inverse`, `.none` for raised/ghost;
`IconButton(onInk:)` marks the rail controls (`railFocusRing`, off while
`active`) and `clayFocusRing(when:)` the active toggles. Rail rows and tiles,
the rail footer and the compact rail use `.railFocusRing()`; the code card's
buttons and a chip's close keep `.inkFocusRing()`; a selected cell or tab uses
`inkFillFocusRing(when:)` while its fill is ink. A field carries no ink class
any more: the rail search field is a sand island and rings in `focus`
(measured 1484–1516 px, 8.7:1).

The §5 field rule is therefore the literal truth of the pixels: **a field is one
surface, painted by its container** — a real 1px border, `Metrics.radiusControl`,
padding 11 horizontal / 7 vertical, `Metrics.fieldShadow(c)` — while the toolkit
entry inside it is transparent and contributes nothing. Which surface depends on
where the field lives:

- **on the sand side** (settings sheet, inspector inputs, composer): fill
  `raised`, 1px `border` — a field separates by elevation, and it does not spend
  the linen cap;
- **inside the ink rail**: fill `accentFillHover` `#5B4534` with a `linen` 14 %
  ring, `onAccent` text (6.87:1) and `linen` placeholder (5.14:1) — **never
  `raised` or `secondary` inside the rail** (a pale box on ink), and never
  `muted` (1.00:1);
- **as a linen control** (`secondary` on the sand side): a linen carrier and
  counts toward the 5 % cap.

Consequences for the budget: count the **container only** — the entry inside it
is transparent, so never card *plus* field; and **a field with no container has
no boundary**, nothing but the focus ring, which is a §5 violation, not a budget
choice. The composer card is the only wrapped field so far; the sidebar search
field and the sheet's own fields are bare entries on the `raised` sheet body.

**The composer, spelled out — one carrier, not two.** A composer *card* holds
the entry: the **card** is the carrier and the **entry inside it contributes
nothing**. `raised` is the recommended card (it separates by elevation and
leaves the linen cap to chips and hovers); `secondary` is allowed at **1.4 %**
of the frame, which is nearly a third of the whole 5 % linen cap — never both,
never a third surface.

### 8.4 Which element is which color

| Element | Token |
| --- | --- |
| the window, chat transcript, message list, empty state | `surface` |
| **the top bar** (44 pt, 1 px `border` rule underneath) | `surface` |
| **the nav rail (sidebar body, 240 px)** | **`accentFill` (espresso) with `onAccent` labels** — hover `accentFillHover`, selected `accentSoft` over espresso + a 3 × 16 pt `accent` bar, dividers `linen` 14 %, search field `accentFillHover` (§5) |
| **the inspector body** — cards `raised`; linen only as a small bounded tint (chip, secondary button, one-row table header) | `surface` |
| the 3D viewer canvas | `viewerBackground` (= `surface`); grid `viewerGrid` (ink 12 %); frame `viewerEdge` (clay 60 %); solid `solidTone`/`solidLit`/`solidShade` + `solidEdge` |
| cards, popovers, menus, inputs, assistant bubbles | `raised` |
| **the ink code card** | `accentFill` + `onAccent` (the §5 exception, both themes) |
| **the user chat bubble** | `accentFill` + `onAccent` (8.71:1) |
| **the primary CTA (Export / New / Send / Save), selected chips, checked boxes** | `accentFill` + `onAccent` |
| chips, hover fills, secondary buttons, the segmented track, a one-row table header, disabled fields | `secondary` / `secondaryHover` — the linen cap (≤ 5 %) |
| dividers, field borders, table rules, the ring of raised panels | `border` — and **`linen` at 14 % on an ink fill** |
| active indicators: selected-row bar, tab underline, progress/slider fill, badge dots, the dock's active tool, a hero stat bar, the emblem's clay face, a selected model, the active rail tile | `accent` (clay) + `onAccentClay` for a large label or glyph |
| selection washes **over sand or `raised`** (a selected row, a "current" card, a hero stat, a selected chip, a hovered part) | `accentSoft` + `text` (7.29:1 over sand, 8.00:1 over `raised`) |
| text, key numbers, stat highlights | `text` (espresso); **on ink `onAccent` (sand)** |
| **every icon glyph** — gear, top-bar buttons, dock, Export, chevrons, attachment, status dots | `icon` on a sand/charcoal surface · `iconMuted` for the secondary ones · `iconActive` for the active glyph (clay in dark, ink in light) · **`iconOnAccent` on a fill** (the light ink rail, the dark linen card, a selected chip) |

What changed from the previous map: the **sidebar body is ink** (it was field),
the **user bubble is ink** (it was a clay wash), linen is a bounded tint only
(it was the structure band), the viewer grid is ink, the 3D solid is neutral,
the top bar and the inspector body stay field.

**How to correct an off-band frame** (1 % ≈ 10 240 px):

- **field < 55 %** → an ink mass is missing or something is a clay panel: turn
  the sidebar body into `accentFill`, make the code card ink, and check for a
  full-bleed surface that is not sand.
- **field > 65 % / ink < 25 %** → the rail is not ink, or the code card is
  `raised`: the ink band cannot be reached without both. Add the user bubble and
  the primary CTA as `accentFill`, and step transcript type up.
- **ink > 30 %** → the ink mass is duplicated: two ink cards, a second ink
  panel body, an ink transcript. Ink is the rail, **one** card, the CTAs, the
  bubble and type.
- **clay < 8 %** → add from the clay list above (the washes over sand/`raised`,
  the active tool tile, the meter, a clay chip row, the emblem face, a selected
  model).
- **clay > 12 %** (hard cap 15 %) → a wash is too large or too many at once (a
  "current" card + a hero stat + a selected model + a chip row).
- **linen > 5 %** → a pale slab: a linen panel body, a header band, a linen rail
  row, a linen bubble, or a linen composer *and* chips. Linen is chips, hovers,
  secondary buttons, the track.
- **neutral > ~6 %** → the solid is drawn too large; it belongs in the canvas.

### 8.5 The settings modal

Measure the **modal rectangle** (x 305–1135, y 143–757 of a 1440×900 capture),
not the full frame: the background is under `scrim`, and the scrim pushes
dimmed sand toward the sand↔clay boundary (crossover 27 % RGB / 33 % ΔE, token
24 %) and pushes dimmed linen and `raised` across it, so the dimmed area
classifies poorly by design.

| Gate | Pass |
| --- | --- |
| field (sand) inside the rect | **≥ 55 %** |
| clay inside the rect | **≤ 15 %** |

Every sheet figure is measured with the §8.1 ΔE\*ab classifier and the **light
anchors** as listed there — one classifier for every quoted number. A run with
a different anchor set (for example without the `muted` / `accentFillHover`
ink anchors) is not comparable: the ink and clay buckets move by several points
with the anchor list, so sheet numbers from two anchor sets must never be
mixed in one table. A sheet is cropped to the rect above and downscaled to
320×200 like a whole frame; every quoted sheet figure uses that crop.

Map: sheet body `raised`; header and footer strips `surface` with a 1 px
`border` rule (or a one-row `secondary` band); the "32,768 tokens" hero chip
`accentSoft` + `text`; the active segment `accentFill` + `onAccent`; slider and
picker tracks `secondary` with an `accent` fill; the primary Save button
`accentFill` + `onAccent`. There is no theme row — the app ships one theme.

**Two layout facts for the sheet** (re-checked when Google ACP became a fourth
provider). The sheet is `sheetWidth` 820 with `pad20` padding and a 32 pt column
gap, so each column is **374 pt** wide.

- **Provider switch (segmented control).** n segments of width W with `pad4`
  gaps and `pad4` track padding need `n·W + (n−1)·4 + 8 ≤ 374`. Three segments at
  118 fit (370); **four segments must be ≤ 88** (4·88 + 12 + 8 = 372). A segment
  gives its label `W − 8` pt = **80 pt ≈ 10 glyphs** at `Typography.buttonSmall`
  (the 0.58 em estimate: "Google ACP" 75 pt fits, "Antigravity" 83 pt does not).
  If a label needs more, use a **2×2 grid** (2·118 + 12 = 248 wide, 2·30 + 12 = 72
  tall, +34 pt of column height) — never shrink the type below `buttonSmall` and
  never let a segment truncate its label.
- **Every field in the sheet needs its §5 container.** With `FieldSkin` the entry
  paints nothing, so an unwrapped `TextField` on the `raised` sheet body has no
  boundary but the focus ring (and it lost the interior padding the toolkit used
  to add). Wrap it as §5 says: `PanelFill(fill: raised, ring: border,
  radius: radiusControl)` plus 11/7 padding and `Metrics.fieldShadow(c)`.

### 8.6 Dark theme: same ΔE classifier, dark anchors

The dark theme is kept, on **charcoal `#1F1D1C`** — the field is a muted dark
neutral, never espresso (a brown field is a brown majority, which is what the
user rejected). Same role split from the other end: charcoal 60, sand/linen as
the structure mass 28–36, clay 8–12.

Dark is measured with the **same ΔE\*ab nearest-anchor classifier** as light,
with the anchors taken from the dark `ThemeColors` — **not** nearest-of-four on
the brand colors (on charcoal, `surface` `#1F1D1C`, `raised` `#2A2827` and the
hairline composites are all charcoal-family and a nearest-of-four collapses them
into espresso).

| Bucket | Dark anchors (hex) |
| --- | --- |
| **field** | `surface` `#1F1D1C` · `raised` `#2A2827` · `border` over surface `#393431` · `viewerGrid` over canvas `#35312E` |
| **structure** | `secondary` `#353433` · `secondaryHover` `#3E3D3C` · `text` `#E4E0E1` · `accentFill` `#D6C0B3` (linen) · `accentFillHover` `#D7C3B7` · `muted` over surface `#A39289` / raised `#A6968C` / secondary `#A9998F` |
| **clay** | `accent` `#AB886D` · `accentSoft` over surface `#3E352E` · over `raised` `#473D37` · over `secondary` `#4F4640` |
| **neutral** | `solidTone` `#626160` · `solidLit` `#797777` · `solidShade` `#474645` — and `viewerEdge` over charcoal `#735D4D` lands here (13.4 away), so the dark viewer frame is not clay |

Bands: **field 55–65 %**, **structure 28–36 %**, **clay 8–12 %**. The dark
anchors above are the set to add to `bands-gate.py`; every earlier dark
measurement (63.1 / 28.8 and the 60.4 / 36.3 / 3.4 and 66.3 / 30.5 / 3.1 runs)
was taken on the **old espresso theme** and is obsolete. The shipped charcoal
frame `dark.png` measures **field 56.5 · structure 31.3 · clay 8.3** (neutral
3.9) — field inside 55–65, structure above the ≥ 30 target (28 is the hard
floor), clay inside 8–12: **pass**, not on the boundary.

### 8.7 Measured history

Nearest-of-four runs (the early frames, before the anchor classifier; light and
the old espresso defaults):

| Frame | sand | linen | clay | espresso | verdict |
| --- | --- | --- | --- | --- | --- |
| old dark default, `chat.png` | 0.0 | 0.3 | 1.2 | 98.5 | fail — that was the bug |
| old dark default, `dbg3-c.png` | 0.0 | 0.6 | 10.9 | 88.6 | fail |
| light default, first pass `chat.png` | 82.5 | 16.6 | 0.6 | 0.3 | fail — sand too dominant, no structure, no accent |
| light, all panels linen (1400×860) | 44.9 | 46.8 | \_ | 8.3 | fail — linen 12 pts over |
| light, linen top bar + sidebar + inspector (1440×900) | 68.8 | 22.1 (chrome) | \_ | 9.1 (ink + accent) | fail — the "still tan" look: whole panels linen, clay starved |

ΔE\*ab band runs, 1280×800 light unless noted.

*Under the superseded bands (field 60/72, structure 25–35, clay 4–10, then
64–74 / 24–32 / ink 10–16 / linen 10–18 / clay 4–8):*

| Frame | field | structure | clay | verdict |
| --- | --- | --- | --- | --- |
| pre-rework, `chat` | 65.4 | 26.5 | 2.1 | fail — clay short of the 4 % floor |
| pre-rework, `model` | 65.1 | 26.5 | 2.1 | fail — clay short; the solid's neutral pixels read as structure |
| pre-rework, `running` / `empty` / `narrow` | 65.4 / 76.4 / 84.9 | 26.5 / 21.0 / 8.6 | 2.1 / 1.2 / 0.2 | fail — no clay, no chrome |
| `settings.png`, frame-wide (scrimmed) | 34.2 | 41.3 | 23.0 | meaningless — measure the modal rect |
| `settings.png`, modal rect (310,142)–(1130,758) | 87.4 | 9.3 | 1.8 (ink 1.3) | pass under the old bands — the modal interior was never the problem |
| 13:37 capture: sand 82.7 / linen 9.4 / ink 3.7 / clay 4.2 | 82.7 | 13.0 | 4.2 | fail — sand over, structure ~11 pts short |
| 13:43 capture (ink-first): linen 0.6 / ink 14.8 / neutral 4.6 | 78.4 | 15.4 | 1.5 | fail — ink landed, linen collapsed to 0.6 % |
| 13:45 capture: ink 13.6 / linen 5.0 / neutral 4.6 | 71.8 | 18.6 | 5.1 | field ✓ ink ✓ clay ✓ — structure short |
| 13:47 capture (1440×900): ink 13.3 / linen 9.2 | 67.5 | 22.5 | 5.6 | structure 1.5 pts short |
| 13:48:29 capture (1440×900): ink 12.8 / linen 10.8 | 66.5 | 23.6 | 5.5 | four of five bands — structure 0.4 pts short |
| 13:57 capture: ink 13.0 / linen 12.2 / neutral ~4.5 | 65.0 | 25.2 | 5.5 | **fail under the new bands — ink 13.0 (needs 25–30), clay 5.5 (needs 8–12), linen 12.2 (cap 5)** |
| 13:58 capture, dark (old espresso theme) | 63.1 | 28.8 | \_ | obsolete — the dark theme is now charcoal (§8.6) |
| 13:59 settings modal, pre-rebaseline: ink 2.2 / linen 6.2 | 85.4 | 8.4 | 3.2 | modal interior sand-heavy, clay low — re-measure on the current sheet |
| old dark row, pre-rework | 63.1 | 28.8 | \_ | pass under the old dark bands — superseded |

*Under the current bands (light field 55–65, ink 25–30, clay 8–12, linen ≤ 5;
dark field 55–65, structure 28–36, clay 8–12).* Every figure below is the
§8.1 / §8.6 ΔE\*ab classifier on the published frames of the `2e264499…` pass
(`docs/screenshots/`).

| Frame | field | ink | clay | linen | verdict |
| --- | --- | --- | --- | --- | --- |
| `chat.png` = `light.png` (1440×900) | 58.0 | 26.3 | 8.1 | 0.0 | **pass** — field ✓ ink ✓ clay ✓ linen ✓ (neutral 7.6) |
| `model.png` | 57.8 | 26.3 | 8.1 | 0.0 | **pass** (neutral 7.8) |
| `running.png` | 56.9 | 27.4 | 8.1 | 0.0 | **pass** (neutral 7.6) |
| `busy.png` | 57.4 | 26.8 | 8.1 | 0.0 | **pass** (neutral 7.8) |
| `dark.png` (§8.6 anchors) | 56.5 | structure 31.3 | 8.3 | — | **pass** — field ✓ structure ✓ clay ✓ (neutral 3.9) |
| `settings.png`, §8.5 modal rect | 81.1 | 2.7 | 6.5 | 5.0 | **pass** — field ≥ 55 ✓ clay ≤ 15 ✓; linen at the 5.0 cap (neutral 4.7) |
| `saved.png`, §8.5 modal rect | 81.0 | 2.4 | 6.8 | 5.0 | **pass** (neutral 4.7; linen at the 5.0 cap) |
| `acp.png`, §8.5 modal rect | 78.4 | 2.7 | 9.8 | 4.5 | **pass** (neutral 4.7; linen 4.5) |

The 13:43–13:57 runs also report a fourth, **neutral** bucket of 4.4–4.6 % (the
3D solid faces and the grey of the emblem, §8.1). It is reported separately and
not folded into field, ink, clay or linen.

**The lessons of the failures.** Chrome is *bounded controls*, not panel bodies,
and the field has to stay the field — but a frame that only plays sand against
pale tan has no ink mass in it and reads as beige. The rule is a **60 / 30 / 10
composition**: a big quiet field, a **deep ink carried as mass** (the rail, an
ink card, the CTAs), and a small loud accent. Change one band at a time and
re-measure: the ink band is landed by the rail and the ink card, the clay band
by the wash list, and linen is a cap that is spent in single figures.
