# Pangrupa — UX plan

The desktop client for Pangrupa: a chat-to-CAD workbench in one window. Parts on
the left, the conversation beside them, the built solid as the hero canvas, and
an inspector that answers "what is this solid?" without a wall of text.

Everything is drawn from the four brand colours and the `PangrupaDesign` tokens;
this document is the contract the view layer (`Sources/PangrupaUI`) implements.

    shell      AppShell          layout from the window width, overlays
    model      AppModel          the whole view-model; owns no CAD business logic
    tokens     PangrupaDesign    Theme.light/.dark, ThemeColors, Metrics, Typography
    views      PangrupaUI        SwiftCrossUI (GTK4 / WinUI / AppKit); no platform code

---

## 1. Posture

1. **Calm, not chatty.** Copy is one short line. Guidance comes from the empty
   state, the placeholder and the affordance beside them — never a paragraph.
   The one paragraph in the app is the About popover.
2. **One primary action per surface.** `accentFill` marks exactly one button per
   surface: `+ New` (parts), `Send` (composer), `Export` (studio), `Save`
   (settings).
3. **The model is the hero.** The canvas takes whatever is left after the fixed
   columns; it is the only large uninterrupted field in the window.
4. **Numbers are typeset.** Mono, tabular, right-aligned, never reflowing.
5. **One control, one surface.** A field, a row, a pill or a dock is one
   bounded surface. A ringed box inside a filled card of the same tone is a
   defect (see §10, "nesting"); the ring separates a control from its *field*.
6. **Nothing hides behind a tooltip.** Every control is named in text or is a
   universal glyph; icon-only buttons still carry a `help` label for the
   tooltip and for assistive tech.
7. **Light is the default**; dark is the same picture on a dark field. No
   component carries a per-theme colour — everything reads `ThemeColors`.

### Palette roles (light theme)

The 60 : 30 : 10 rule is read the way the worked examples apply it: **60 % is
the field (sand), 30 % is the deep ink colour (espresso) carried as real mass,
10 % is a small loud accent (clay)** — and linen is a quiet tint, not the 30 %
role. `docs/design.md` §1 is authoritative for the tokens; this is how the shell
spends them.

| token | colour | carries |
|---|---|---|
| `surface` | sand `#E4E0E1` | the field: window, top bar (espresso text), chat column body, studio, inspector body, the code card's complement |
| `raised` | `#EFECED` | cards lifted off the field by elevation: assistant bubble, running card, buttons, pills, popovers, the settings sheet body, menu rows |
| `rail` (+ `railText` / `railMuted` / `railRow` / `railSelected` / `railHairline` / `railField` / `railStrong`) | espresso `#493628` / sand / linen / `accentFillHover` / `accentSoft` over espresso / linen 14 % / sand / sand | **the parts rail as ink mass**: the 240 pt sidebar and the 64 pt compact rail, its rows, its search field, the `+ New` tile (sand on espresso) |
| `accent` / `accentSoft` | clay `#AB886D` / clay 22 % | the active tool tile, badges, the selection wash (`accentSoft` over sand, `raised` or the rail), the focus ring, the millimetre meter, the part-row indicator, the emblem's clay face — glyphs and shapes, never a label carrier |
| `accentFill` / `onAccent` | espresso `#493628` / sand | the ink carried by controls: the one primary button per surface (Export / New / Send / Save), the user bubble, the ink code card, the selected segment, the brand tile |
| `text` / `muted` | espresso / espresso 68 % | ink on the field |
| `secondary` (linen) | `#D6C0B3` | **≤ 5 %**, bounded tints only: a chip, a hover, a segmented track, one secondary surface |
| `tray` / `edgeTray`, `edgeCard` | raised / tokens | the composer tray and the studio's tool dock (dark: lifted charcoal) |
| `danger`, `success`, `borderStrong`, `viewer*`, `edge*` | tokens | error ring, footer dot, live-stage dot, the canvas (grid, edges, background), surface rings |

Rules the colour and source checks hold to:

* linen is a tint, ≤ 5 % of the frame: never a panel body, a header band, the
  rail or the viewport;
* clay counts as accent only as `accentSoft` over sand or `raised`, one layer
  deep; over the espresso rail it is an ink-surface wash, not a clay carrier;
* the 3D solid is neutral (never an accent token);
* exactly one ink-filled code card per view (`accentFill` inside `CodeCard`);
* one control, one surface (rule D/E): no chip or ringed tile nested inside a
  filled card of the same tone;
* **on ink the vocabulary flips**: `onAccent` / `linen` for text, `accentFillHover`
  or `accentSoft` for rows, `accent` for indicators, `onAccent` for the focus
  ring — never `muted` or `focus` on an espresso fill.

Area budget, measured per frame with the ΔE classifier
— the numbers for every capture are in §17:

| band | light | dark |
|---|---|---|
| field | sand 55–65 % | charcoal 55–65 % |
| structure (ink / secondary) | espresso **25–30 %** (rail + code card + user bubble + primary CTAs + type) | 28–36 % |
| clay | 8–12 % | 8–12 % |
| linen as a tint | ≤ 5 % | — |

---

## 2. Information architecture

```
Pangrupa (one window, 1440 × 900 default, min 820 × 700)
├─ Top bar (56 pt on `surface`, 1 pt hairline below) — one row:
│   leading cluster (brand emblem + "Pangrupa" / "Chat to CAD", 1 pt divider
│   or the parts button, breadcrumb `Parts › <part>`), trailing cluster
│   (`Chat | Model` switch · status pill `Idle` | `● <stage> · Ns` · theme
│   toggle), both sized to their content — nothing full-width sits over them
├─ Parts rail (240 pt, `accentFill` **espresso** in light, `secondary` in dark,
│   radius 12, `railText` sand, `railMuted` linen, `railHairline` at 14 %)
│   ├─ `PARTS` caps + `+ New` (sand tile, espresso label — inverse)
│   ├─ search field (`railField`: sand container, magnifier, entry)
│   ├─ part rows (min 52 pt, title up to two lines + relative time;
│   │   active = `railSelected` + 3 × 16 clay bar + clay tile)
│   ├─ empty: "No parts yet."; no match: "Nothing matches that."
│   └─ footer: `Settings` row, success dot + "1 part · stored locally"
├─ Chat panel (396 pt full rail / 340 pt compact / one pane when narrow,
│   `surface` + card ring, radius 12)
│   ├─ header (clay wash): part title + custter caption `1 turn` + stage pill
│   ├─ transcript: user bubbles (espresso, right) and assistant cards (raised,
│   │   left) with prose, bullets, the ink code card and its disclosures;
│   │   scrolls to a new row once per arrival, never locked
│   ├─ banners: `No API key yet` · error banner with Retry · notices in flow
│   ├─ suggestion cards (only while the part has no user message)
│   └─ composer: raised tray — attachment chips, attach glyph, entry, Send
├─ Studio (flex; `viewer` fill + card ring, radius 12)
│   ├─ canvas: rendered model, ground grid, contact shadow, vignette
│   ├─ stats pill (top-left): `50.8 × 44.0 × 90.0 mm` (capped 260 pt)
│   ├─ Export (top-right, primary) → menu: STL · STEP · GLB · Script
│   │   [+ inspector toggle when the inspector is a panel]
│   ├─ tool dock (bottom-centre, raised tray; **only with a model**): orbit ⟲ ⟳
│   │   · zoom − + · fit · edges · auto-rotate · grid · guides (bare glyphs,
│   │   clay tile when active; the ruler appears only when the model has guides)
│   ├─ empty state: emblem + `No model yet.` + `Describe a part to begin.` +
│   │   `New part` (only while the workspace has no part)
│   └─ running chip (bottom-left, wash): `● building · 4s`
└─ Inspector (260 pt, `surface` + card ring; a column ≥ 1100 pt, else a panel)
    ├─ MODEL caps + close button when it is a panel
    ├─ hero (clay wash): `41,635 mm³` + `VOLUME` caps
    ├─ sections: ⌄ Dimensions · ⌄ Export files · › Script · › Details
    └─ footer: "built just now"
```

Overlays (`ZStack` inside the window — never a second window; the overlay
container exists **only** while something is open, because an empty full-window
container in GTK is the topmost widget everywhere and eats every click):

| overlay | trigger | placement | dismissal |
|---|---|---|---|
| Settings sheet | rail `Settings` row | centred over the scrim | Save, Cancel, ✕, `Esc` |
| About popover (320 pt) | brand area | top-right under the bar | its close button, `Esc` |
| Export menu (264 pt) | studio `Export` | under the button | pick a file, Export again, `Esc` |
| Parts drawer (264 pt) | top bar's parts button (below 1280) | leading, over the content | picking a part, the button, `Esc` |
| Inspector panel (260 pt) | studio's inspector toggle (below 1100) | trailing, over the content | its ✕, the toggle, `Esc` |
| Notice row | busy refusal, export feedback, paste note | in the chat column's flow above the composer, 2.4 s | — (never covers a control) |
```

---

## 3. Screens

### 3.1 First launch (no parts, no key)

The parts panel says `No parts yet.` with one raised `Start a part` button. The
chat panel shows its empty transcript — `Describe a part to begin.` /
`Dimensions in millimetres work best.` — the three suggestion rows and a quiet
banner `No API key yet · Open settings` above the composer. The studio shows its
emblem, `No model yet.`, one caption and the one action that helps (`Open
settings` without a key, `Try a suggestion` with one). No modal, no tour.

### 3.2 A new part

* **Suggestions** — linen rows with a sparkle glyph, terse labels, exact
  prompts:

  | row | prompt |
  |---|---|
  | `40 mm hex pen holder, 3 mm wall` | `a 40 mm hexagonal pen holder with a 3 mm wall` |
  | `30 mm cube, 12 mm hole` | `a 30 mm cube with a 12 mm hole through the middle` |
  | `cable clip for 5 mm cable` | `a cable clip for a 5 mm cable` |

  A row fills the composer; it never sends. Rows are shown only while the part
  has no user message and no turn is running.

### 3.3 Running

* The user message appears at once as an optimistic bubble (right, wash, 66 %
  opacity), then a running card (left, raised, 44 pt): three clay dots pulsing
  on a 1 s cycle, the **stage** word, `·` and the elapsed seconds in tabular
  mono, and a quiet `Stop`.
* The elapsed value is recomputed from the turn's real start timestamp every
  second, never accumulated; it survives a reattach mid-turn (`working`).
* Stage words, verbatim:

  | event | stage |
  |---|---|
  | send (local) | `starting` |
  | reattached mid-turn | `working` |
  | `fetchStarted` | `reading reference` |
  | `stlStarted` | `analyzing mesh` |
  | `llmStarted` | `thinking` |
  | `execStarted` | `building` |
  | `repairStarted(round, rounds)` | `fixing (round r/n)` |
  | `fetchDone` / `llmDone` / `execDone` | unchanged |
  | `turnDone` / `turnFailed` | cleared |

* Everywhere it appears, the running state is the same quartet: the top-bar
  pill, the chat header pill, the running card and the studio chip. Send becomes
  a spinner in the same footprint and disables the entry; the attach glyph
  dims. The Empty studio shows the emblem until the first `modelReady`.
* `modelReady` mid-turn paints the new mesh straight away; the chip stays until
  the turn ends.

### 3.4 Done

Assistant card (left, `raised`, ring, radius 12, 16 pt padding):

1. **Prose** — paragraphs; `- ` / `* ` lines become clay-dot bullets, `1. ` lines
   numbered rows. Inline markup is parsed (`**strong**`, `*em*` which never
   opens on whitespace, `` `code` ``); the shell renders the flattened text (§14).
2. **Code card** — one per fenced block, drawn as the ink card: `accentFill`
   fill with `onAccent` mono text in the light theme (in the dark theme the
   card is the dark field itself, `surface`). Header row: language label (mono,
   `pgs`; bare fence → `code`), `Copy`, `Collapse`. Body: at most 9 lines
   hard-wrapped to `UILayout.codeColumns` (derived from the chat width);
   footer `… 44 more lines · Show all` when there are more. Collapsed, it is one
   32 pt row: `▸ pgs · 62 lines · Show`. Copy flips to `Copied` for 1.2 s where a
   clipboard exists (§14). An unclosed fence runs to the end of the message.
3. `Fixed automatically after a first failed attempt.` — quiet caption when
   `repaired`.
4. `try again` — a raised small button when `code_missing`; it re-sends the last
   user message verbatim (attachments and the current mesh are not resent).
5. **Disclosure rows** — `▸ error detail` (danger ink) and `▸ script`, closed by
   default, opening into a mono block capped at 24 lines inside a raised card.

Studio: the stats pill, Export menu and dock; the mesh re-renders crisp. The
inspector shows the hero (`41,635 mm³` over the `VOLUME` caps) and its sections.

### 3.5 Error

* Failed turn: a banner above the composer — `raised` fill with a `danger` ring,
  the message in `danger`, `Retry`, and an `error detail` disclosure when the
  turn left one. Cleared by the next successful turn and by a new send.
* A refused attachment (`"scan.stl" is 24.2 MB — the limit is 20 MB.`): one
  sentence in the notice row above the composer. `One STL per turn.` and
  `Two photos per turn — that one was skipped.` are the rules' own words.
* Sending while a turn runs: the notice `a build is already running for this part.`

### 3.6 Settings (sheet, 820 × 620)

Centred over the scrim, `raised` body: header (icon tile, `Settings`, caption,
a pill with the active provider and model, ✕), two columns of 374 pt, footer on
the sand field.

| column | content |
|---|---|
| left — PROVIDER | the provider switch: one row of three (`Chat` · `Responses` · `Anthropic`), a 2 × 2 grid once a fourth (`ACP`) lands (§14 `segmentWidth`); the ACP branch shows its agent profile picker and the agent's fields (name, command, args, model) instead of endpoint and key; Endpoint URL with a helper naming that provider's default; API key (`SecureField`, never in clear); `Model` — the single id for chat and images; the `Separate vision model` switch (off by default, with the caption `Images use the text model.`); once the switch is on the row becomes `Text model` with a `Vision model` row beside it; the vision status line with `Check metadata` (or `Check agent` on the ACP branch) and `Test with image`. The theme switch is the top bar's moon/sun alone — the sheet carries no second one |
| right — GENERATION | big `32,768` `tokens` + a 12-segment bar; stepper rows for Timeout (30–1800 s), Max tokens (1024–65536), Repair rounds (0–6), Turn budget (60–3600 s), STL limit (1–200 MB) — label, value right-aligned in tabular mono, `−` bar `+`; caption "Settings are stored on this machine only." |

Every field is one container (`FieldSurface`: linen fill, chip ring, control
radius, 12/8 padding) with the transparent entry inside. Save is disabled while
any field is invalid; the message sits under its own row in `danger`. Saving
writes `Workspace.updateSettings`, replaces the button with a non-clickable
`Saved` confirmation pill (`text` on `accentSoft`, 7.29:1, the medium button's
own geometry so the footer does not move) and closes the sheet 2.0 s later —
`saveFeedbackDwell`, longer than the 1.2 s copy acknowledgement because the
close timer starts at the click while the sheet repaints up to ~1.0 s after it
(§17.5). Validation is the core's `SettingsValidation`; the form only maps a
core field key onto a row (`SettingsForm.swift`).

**Vision.** One model is the default (`text_model`); a second id is a deliberate
opt-in (`separate_vision_model`) that `vision_model` is only read for when a
turn carries images. The status line describes the SAVED configuration — the
capability record is keyed on its identity — and is painted from the cache on
first sight: `Vision supported` / `Not supported` / `Vision unknown` (a check
that came back without a verdict) / `Vision not checked yet` (nothing has asked),
followed by where the answer came from (`from model metadata`, `from synthetic
test`, `from agent handshake`). Two explicit actions may reach the network:
`Check metadata` (one GET on the model-details path) — or `Check agent`, the ACP
handshake's `initialize`, on the ACP branch, which has no image probe at all —
and `Test with image` (one generated image through the ordinary request shape,
armed behind its cost warning `One generated image. Charges may apply.` and
`Send test image` / `Cancel`). While the draft differs from the saved
configuration the old verdict is hidden, both actions are disabled and `Saved
settings changed — save to re-check.` stands in its place; an `unsupported`
answer with the switch off suggests `This model does not take images — turn on
a separate vision model.`. Nothing on open, on save, on a timer or from a turn
makes a request.

### 3.7 About

A 320 pt popover under the top bar: emblem, `Pangrupa`, `Chat to CAD, one
script at a time.`, the version pill, one short paragraph, the data path.

### 3.8 Attach

A photo reaches the composer three ways and none of them is typing a path.

* **The paperclip** opens the operating system's file chooser (`ImagePicker`):
  one `Images and STL` filter (PNG, JPEG, WebP, GIF, HEIC, BMP, STL) and
  **multi-select**, so a reference photo and a scan are one gesture. A chosen
  file lands in the tray straight away; nothing asks a second time. A PNG
  arrives as a chip carrying its decoded thumbnail, an STL as the pill
  `STL · case.stl · 684 B`, and an STL over the limit as the size-refusal
  notice with no chip (§17.6).
* **Ctrl+V** in the composer attaches whatever image is on the clipboard. The
  clipboard is read as a `GdkTexture` and kept as PNG bytes, so a screenshot or a
  browser image arrives without a file ever existing. A clipboard that holds no
  image falls through to the ordinary text paste.
* **Dropping a file** anywhere on the window attaches it (`GtkDropTarget` over
  `GdkFileList`); a file the composer does not take is refused in the same
  sentence a wrong pick gets.

There is no attach sheet: the paperclip opens the system's own chooser, Ctrl+V
reads the clipboard, a drop lands on the window, and a refusal is one sentence
in the notice row. Nothing asks the user to type a path.

Refusals are the rules' own words: `"scan.stl" is 24.2 MB — the limit is 20 MB.`,
`One STL per turn.`, `Two photos per turn — that one was skipped.`,
`"clip.heic" is not a format the model reads — use a PNG or JPEG.`

What a turn actually sends is what `ImageAttach` made of the file: a photo is
re-encoded **JPEG, long edge 1280, q 0.82** (so a 12 MP phone photo fits the
4 MB per-image ceiling instead of being refused), the media type is sniffed from
magic bytes, and an STL passes through untouched as `data:model/stl;base64,…`.
A small **256 px q 0.7 thumbnail** (≤ 64 KiB) rides along as `thumb`.

A normalised file appears as a chip above the entry: a photo chip is 44 pt tall
and carries **the photo itself** — a 32 pt rounded tile decoded from the
attachment's own preview, the file name, and an `✕` — while an STL chip stays
the one-line pill `STL · scan.stl · 2.1 MB` (`Display.fileSize`: `684 B`,
`15 KB`, `2.1 MB` — §17.6). An image the decoder cannot read falls back to the
attach glyph. The sent user bubble draws the same preview at 44 pt, with
`N photos attached` as the caption when a photo carried no thumb, and its STL
badge takes the same size form.

---

## 4. Navigation and transitions

* Switching parts is a selection: transcript and studio swap, the camera resets
  to the default orbit (`35°` azimuth, `25°` elevation, `1×`), the tab returns
  to Chat, and the transcript cross-fades from 0 to 1 over
  `Metrics.crossFadeDuration` (0.16 s, ease-out).
* `+ New` creates the session, selects it and fades in the empty transcript.
* Wide → narrow flips at 1000 pt: the parts panel becomes a drawer, the
  inspector becomes a toggleable panel, the `Chat | Model` pair appears in the
  top bar and the breadcrumb shortens (dropping `Parts ›` before the name ever
  ellipsises; budget `breadcrumbBudget(windowWidth)` = 170–460 pt).
* One overlay at a time: opening the settings sheet closes the export menu; the
  parts drawer and the inspector panel never cover the settings sheet.

---

## 5. State machines

### 5.1 Turn

```
            send (trimmed, non-empty, idle, key present)
   idle ────────────────────────────────────────────────▶ starting
    ▲                                                      │ turnStarted / fetchStarted
    │ turnDone(ok) / turnFailed                            ▼
  done ◀───────────────────────────────────────────── running(stage)
    ▲                                                      │ repairStarted(r, n)
    │                                                      ▼
    │                                              running("fixing (round r/n)")
    │                                                      │ modelReady
    └──────────────────── model swapped in ◀───────────────┘
```

Guards: send while running → notice, no turn; empty trimmed text → ignored; no
API key → banner `No API key yet` with `Open settings`; `turnDone` with
`ok == false` → error banner plus the assistant message that carries the failure
text. The pending bubble and the running card disappear in the same update that
reloads the persisted messages. `code_missing` leaves `ok == true` (a
conversational reply): no banner, the `try again` button on the message.

**Stop.** While a turn runs, the Send button is the turn's Stop: pressing it
cancels the in-flight turn cooperatively (`TurnRunner` returns its cancelled
message), the shell returns to idle **quietly** — no error banner, no `try
again` — nothing is saved (no message, no model, no journal row; the part's
previous results stand), and the composer's draft comes back exactly as it was
sent. A new send is accepted as soon as the cancellation has unwound. Stop exists
only for a running turn; it is not a general "clear".

### 5.2 Viewport

```
  noModel ──modelReady / latestModel──▶ hasMesh ──camera | size | style──▶ render(preview)
     ▲                                      │                                     │
     └──── session without a model ─────────┘◀──────── 120 ms settle ── render(crisp)
```

* Camera: azimuth wraps 0..<360, elevation clamps 5…85°, zoom 0.4…4, target is
  the mesh's own bounds.
* A camera change renders immediately at preview quality (1× samples), then a
  crisp pass (2× supersampling) after a 120 ms trailing debounce.
* `autoRotate` advances 2° every 83 ms while enabled and renders preview
  quality; the timer stops on any manual camera move or reset.
* `edges`, `grid`, `guides` and a theme flip re-render at once at crisp quality.

### 5.3 Settings

```
clean ──edit──▶ dirty ──invalid──▶ blocked (Save disabled, message under the row)
  ▲                │ save
  └── saved ◀── saving ──2.0 s──▶ closed (draft already written to disk)
                  Cancel / ✕ → closed at once (draft discarded)
```

### 5.4 Attachments

Two photos per turn, one STL per turn, STL ≤ `AppSettings.maxSTLMB` (20 MB
default), a photo ≤ 4 MB after normalisation and ≤ 8 MB across the turn — the
core's own ceilings, enforced in the tray so a big photo is refused before the
round trip rather than after it. Over a cap the composer says so with the rules'
own sentence; nothing is dropped silently. Chips sit above the entry in the
composer tray, each with `✕`; the list clears on an accepted send. The core
validates again before any provider call, and the newest turn's photos stay in
memory so a follow-up without a photo still sees them.

| gesture | goes through | result |
|---|---|---|
| paperclip | `ImagePicker.choose` → `attach(urls:)` | a chip for every chosen file, or the refusal notice when one is over a cap |
| Ctrl+V | `ClipboardImage.read` → `attach(data:name:)` | a chip named `pasted-image.png` |
| drop on the window | `DropZone` → `attach(url:)` | a chip per accepted file |

The send button stays disabled while the message is empty, with or without an
attachment: a photo with no words is not a turn (the reference behaves the same
way, and the core's pipeline refuses an empty message).

### 5.5 Theme

`isDark` is a `@Published` property on `AppModel`; `theme` and `surface` derive
from it, so every view re-reads the palette on a flip. The toggle writes
`isDark`, updates the draft, re-applies the field skin and re-renders the
viewport (the rasteriser is given the theme's own colours). Saving the sheet
with the `Dark theme` row flipped does the same through `saveSettings`.

---

## 6. Keyboard

| keys | action | in this shell |
|---|---|---|
| `Return` in the composer | send | wired (GTK `Entry.activate`) |
| `Ctrl+V` in the composer | attach the clipboard image | wired (capture-phase key controller on the window; text paste untouched) |
| `Return` in a sheet field | save / attach | wired (`.onSubmit`) |
| `Esc` | close the open sheet, panel or drawer | wired (`AttachGestures.dismiss`: Settings/Attach cancel without saving, then the parts drawer, then the inspector panel, then any other overlay; `false` in a bare composer so the focused field keeps its own `Esc`) |
| `Tab` / `Shift+Tab`, `Space`, `Return` | move focus, activate | provided by the backend |
| `Ctrl/⌘ + N`, `Ctrl/⌘ + ,` | new part, settings | native shell (§14) |
| `Ctrl/⌘ + 1/2` | Chat / Model tab (narrow) | native shell (§14) |

**No shortcut is promised that does not work.** Earlier drafts drew a `⌘K`
hint in the parts search field; there is no binding for it on this shell, so
the hint and its string are gone — a shortcut hint that does nothing is worse
than none. When the native shell lands it may add `⌘K` (focus search) together
with the hint and the binding in one change.

**Where the keyboard starts.** The composer entry asks for focus at launch
(`ComposerFocus`): GTK's default focus lands on the first focusable widget in
the window — the theme toggle — and would flip the theme on the first Space.
The ask is a bounded retry on the window (`gtk_window_set_focus`, every 80 ms
for about a second) that stops as soon as the entry holds the focus, or the
moment the pointer presses anything. It never moves focus back afterwards, so
a sheet, the rail's search field or any click keeps what the user gave it.

**A sheet holds the keyboard.** While a modal sheet is open (Settings, Attach)
the window's focus is parked (`SheetFocus`): `gtk_window_set_focus(nil)` on the
way in, and the target is put back on the way out. A click on the sheet's
empty surface therefore types nowhere — letters can no longer reach the
composer behind the scrim. Closing the sheet — `Esc`, `Cancel` or the native
file chooser's own `Esc` — hands focus back to the entry that held it before
(Settings: the composer, caret at the end, text unselected), or marks the
composer to take focus at its next rebuild when the entry is gone (narrow
layout). `Cancel` and `Esc` behave the same; both keep the draft and save
nothing.

**After a send.** The entry stays live while a turn runs (a disabled GTK entry
drops keyboard focus the moment the turn starts), so focus survives the send
and the next message can be typed; a `Return` during a turn lands on `send()`'s
busy refusal in the notice row, and the draft is kept.

The composer is a single-line field that fills the tray: the GTK backend's
multi-line editor has no submit hook, so a multi-line composer would lose
Return-to-send. The script itself is multi-line; a message is one line.

---

## 7. Responsive behaviour

| width | layout |
|---|---|
| ≥ 1280 | full parts rail (240) + chat (396) + studio (flex) + inspector column (260), 12 pt gaps and outer padding |
| 1100 – 1279 | compact icon rail (64) + chat (340) + studio (flex) + inspector column (260); the top bar carries the parts button that opens the full rail as a drawer |
| 820 – 1099 | **tabbed**: compact icon rail (64) + **one pane** — the chat or the studio, chosen by the top bar's `Chat | Model` switch. The inspector is a panel the studio's toggle opens over the pane; the parts drawer comes from the top bar. The window minimum is 820 × 700 |

The pane width is derived, never flexible: `UILayout.narrowPaneWidth(windowWidth:)`
is the window minus the 12 pt padding, the 64 pt rail and the one gap — 720 pt at
820 × 900, 924 pt at 1024 × 720. Every column in every band is a computed
number for the same reason the studio render is: a flexible column in this
toolkit is proposed infinity while a stack measures its children, and a
`Button` whose label carries a flexible frame traps on `Int(infinity)`. That was
the 15:40 crash on any resize below 1100 — the old narrow layout put the chat
and the studio in one row as two flexible columns.

The parts rail narrows before the chat does: the full rail needs 240 pt of a
window that also owes the studio a usable canvas, so below 1280 it becomes a
64 pt icon rail (New, the part tiles with their clay indicator, Settings) whose
full body is one click away as a drawer. A part row's title may run to two
lines in the full rail — a dimensional name like `20 × 40 × 80 mm PCB case` is
never ellipsised in the one place that lists parts.

The preview is rendered for the exact pixel size the canvas will take
(`ViewportGeometry.canvasSize` — the same numbers the layout uses), so the image
lands 1:1; a resize re-renders (60 ms debounce), and the narrow studio renders
for the pane, not for a leftover sliver.

---

## 8. Empty, loading and error states

| surface | empty | loading | error |
|---|---|---|---|
| parts rail | one quiet line `No parts yet.` (the rail's `+ New` sits right above it) | — | — |
| parts search | `Nothing matches that.` | — | — |
| transcript | caps `TRY A SUGGESTION` + three suggestion cards + `Dimensions in millimetres work best.` | running card (dots + stage + seconds) | banner + Retry |
| studio | emblem + `No model yet.` + `Describe a part to begin.` + `New part` (only while the workspace has no part); **no dock, no stats pill, no Export** | preview-quality render, then crisp | stays if the mesh is missing |
| inspector | one muted line `Nothing measured yet.` | — | — |
| settings | — | Save disabled while invalid | message under the row |
| attach | — | — | refusal line under the field |

Loading is always a *place*: the running card occupies the slot the assistant
message will fill, and the canvas renders into the rectangle the model will
occupy. A control that would do nothing is not drawn: the studio's dock appears
only once there is a model to orbit, zoom, fit or toggle, so nothing in an empty
frame looks pressable and then refuses.

The **first invitation** in an empty workspace is the studio's `New part`; the
chat column carries the three suggestion cards as the secondary one (clicking a
card starts a part and fills the composer). There is never a second ghost button
next to the first, and the missing-key notice is a quiet line in the chat flow
that opens Settings, never a modal.

---

## 9. Motion spec

Tokens from `Metrics`; the ease is `cubic-bezier(0.23, 1, 0.32, 1)`.

| moment | spec | in this shell |
|---|---|---|
| part or tab switch | cross-fade 160 ms (`crossFadeDuration`) | implemented, stepped at 30 Hz by `AppModel.fade` |
| new model image | swap under the same fade | implemented |
| settings sheet | rise 8 pt + fade 160 ms | opacity implemented; the rise is a padding step (§14) |
| running dots | 3 dots, 1 s cycle, staggered | implemented: 8 Hz phase tick |
| elapsed | 1 Hz, recomputed from the real start | implemented |
| spinner (Send) | 8 phases, 0.8 s | implemented: phase from the same tick |
| button press | scale 98 % 100 ms in / 160 ms out | GTK `:active` (opacity 0.80) — no scale available |
| hover | `secondary` → `secondaryHover`, 160 ms, fine pointers | backend button states only |
| camera orbit | 120 ms debounce, preview → crisp | implemented |
| auto-rotate | 2° / 83 ms | implemented |
| copy / save / notice feedback | 1.2 s (`copyFeedbackDuration`) / 2.0 s (`saveFeedbackDwell`) / 2.4 s (`noticeDwell`) | implemented; the notice leaves the column's flow, it never covers a control |
| everything | `--reduce-motion`: dots static, no auto-rotate, no fades | implemented (`AppModel.reduceMotion`) |

---

## 10. Component inventory and recipes

| component | recipe (tokens) | realisation |
|---|---|---|
| **App field** | `surface` | `.background` in `AppShell` |
| **Top bar** | 56 pt on `surface`, 1 pt `hairline` below, brand tile 28, divider 18 pt tall, side padding 16 | `TopBar` |
| **Panel (parts, chat, inspector, studio)** | `surface` (studio: `viewer`) + 1 px `edgeCard` ring, radius 12 | `PanelFill` at the panel root |
| **Card** | `raised` + `edgeCard` ring, radius 12, 16 pt padding | `PanelFill` |
| **Linen band** (header, section block, tray) | `secondary` + `edgeChip` ring, radius 8 | `PanelFill(fill: secondary, ring: edgeChip, radius: controlRadius)` |
| **Wash** | `raised` + `accentSoft` overlay, radius 8 (pill: half height) | `Wash` |
| **Brand emblem** | 28 pt raster: clay rounded tile with an isometric solid in espresso/sand | `Emblem.image` / `BrandMark` |
| **Primary button** | `accentFill` / `onAccent`, 30 / 36 / 42 pt heights, radius 8 | `ActionButton(.primary)` |
| **Raised button** | `raised` + `edgeSurface` ring, `text` | `ActionButton(.raised)` |
| **Ghost button** | no fill, `muted` label | `ActionButton(.ghost)` |
| **Icon button** | square 32 (dock 34, top bar 32), raised + `edgeSurface` ring, or bare on a tray; active = `accent` fill + `onClay` glyph | `IconButton` |
| **Pill** | 28 pt, radius half, `wash` or `raised` + `edgeSurface` ring; optional dot or glyph + mono tabular label; capped (`maxWidth`) so a long readout truncates | `StatPill` |
| **Chip** | 24 pt, `secondary` + `edgeChip`, radius 8, label 13 (mono for code) | `Chip` (counts, photo badges, STL) |
| **Part row** | 52 pt, linen + `edgeChip`; active: `accentSoft` + `edgeSurface` ring + 4 pt clay bar and a raised 28 pt tile with the cube glyph | `PartRow` |
| **User bubble** | `Wash` + `text`, radius 12, 12 pt padding, right-aligned, max ~78 % | `UserBubble` |
| **Assistant card** | `raised` + `edgeCard`, radius 12, 16 pt padding, left, full width | `AssistantCard` |
| **Code card** | ink: `accentFill`/`onAccent` light, `surface`/`text` dark; radius 12; header 32 pt (language, Copy, Collapse); body 13/20 mono; footer 32 pt | `CodeCard` |
| **Disclosure row** | chevron + label row (32 pt), open → mono block capped at 24 lines in a `raised` card | `DisclosureRow` |
| **Field** | `secondary` + `edgeChip` ring, radius 8, min height 36 (search), padding 12/8, transparent entry inside | `FieldSurface` |
| **Segmented switch** | track `secondary`; active segment `accentFill` + `onAccent`; cell width `UILayout.segmentWidth(count:)` | `SegmentedPair` / `SegmentedChoice` |
| **Error banner** | `raised` fill + `danger` ring, radius 8, alert glyph, message in `danger`, ghost `Retry` | `BannerView` |
| **Scrim** | `scrim` token (espresso 24 % light) | `modalSurface` |
| **Sheet** | `raised` + `edgeSurface` ring, radius 12; header and footer on the sand field | `SettingsSheet` |
| **Popover** | `raised` + `edgeSurface` ring, radius 12, 6 pt padding | `exportMenu`, `AboutPopover` |
| **Dock** | linen tray (`dockRadius`, 6 pt padding) with bare 34 pt glyph buttons; active toggle = clay tile. Toggles: edges (eye), auto-rotate (play), grid, guides (ruler — only when the model has guides) | `ViewportPanel.dock` |
| **Notice row** | `raised` + `edgeChip` ring, control radius, info glyph 13 + `caption` in `text`, 12/8 padding, in the column's flow above the composer; 2.4 s (`noticeDwell`) | `ChatPanel.noticeRow` |
| **Confirmation pill** (`Saved`) | non-clickable `Text(UIText.saved)` on `accentSoft` + `edgeChip` ring, `text` ink (7.29:1), medium-button geometry — never a disabled Save; 2.0 s (`saveFeedbackDwell`) | `SettingsSheet` footer |
| **Section label** | `Typography.sectionLabel` (11 pt semibold, +0.08 em, caps) in `muted` | `.sectionLabel(surface)` |
| **Stats text** | `Typography.monoStats` + `.tabularDigits()` | `.tabular()` |
| **Focus ring** | 3 pt, drawn inside the control's box (−3 px hug / −5 px inner frame), colour keyed to the fill or the parent | field skin (CSS), class per control (§14.15) |

**Nesting rule** (rule E). A ringed box inside a filled card of the *same* tone
is a defect: the parts header band, the chat header band, the inspector section
blocks, the composer tray, the dock tray and the export menu each are one
surface with bare content on them. Contrast by tone is the deliberate
exception: clay tile or ink button on linen, raised pill on linen, raised chip
on the linen composer tray.

---

## 11. Brand mark and iconography

The brand mark is drawn in Swift (`Emblem.swift` rasterises a clay rounded tile
carrying an isometric solid — top face, lit face, shaded face — 4× supersampled);
it is the product in one glyph: a described shape becomes a solid.

Icons are a vendored stroke set (Hugeicons) drawn from SVG path data in Swift
(`SVGPath` → `IconStroke` → `IconRenderer`), tinted with a theme token and cached
by `IconCache`. 31 glyphs plus 2 parametric (`dot`, `spinner`):

> plus · minus · search · gear · sun · moon · send · attach · download · cube ·
> eye · eyeOff · rotateLeft · rotateRight · zoomIn · zoomOut · fit · copy ·
> check · alert · close · chevronDown · chevronRight · chevronUp · play · pause ·
> grid · info · parts · inspector · sparkle

One optical stroke floor (`max(1.15 px, 1.5 · points / 24)`), so 13 pt chrome
and 18 pt glyphs carry the same weight; the 24-unit box fills the tile edge to
edge. No asset file, no emoji, no foreign glyph.

---

## 12. Copy deck

Every user-facing string lives in `Sources/PangrupaUI/UIText.swift`: the two
empty lines and their caption, the three suggestion labels and prompts, the
placeholder and `Send`, `Stop`, `Attach a photo or STL`, the attachment
refusals, `No model yet.`, the export rows (`STL mesh`, `STEP solid`, `GLB
scene`, `Script`) and their feedback, the repair caption, `try again`, `Retry`,
`error detail`, `script`, `Copy` / `Copied`, `Show`, `Collapse`, `Show all`,
`… N more lines`, `a build is already running for this part.`, `No API key
yet`, `Open settings`, the settings sheet (labels, helpers, `Save`, `Cancel`,
`Reset to defaults`, `Saved`, `Close`), the About popover, the stage words,
`Idle`, `1 turn` / `N turns`, `1 part · stored locally`, and the relative-time
forms (`just now`, `4 min ago`, …).

---

## 13. Accessibility

* Contrast comes from the token file's verified table; the view layer never
  mixes its own colour. `text` on `surface`/`raised` and `onAccent` on
  `accentFill` are both ≥ 9:1 in either theme; `muted` stays ≥ 4.5:1.
* Hit targets: 32–36 pt controls, 52 pt part rows, 34 pt dock and suggestion
  rows, 32 pt code-card actions, the whole row clickable.
* Every control is a real button, field, switch or toggle, so the backend's
  focus ring, keyboard activation and tab order work unchanged.
* Icon-only buttons carry a `help` label — the GTK tooltip is the accessible
  name in this shell; the native shell adds `accessibilityLabel`.
* Colour is never the only signal: the running state has a word; the active row
  has a ring, a fill and a clay bar; errors have words; a limit has its value
  spelled beside the bar.

---

## 14. Shell approximations (SwiftCrossUI on GTK4)

SwiftCrossUI exposes no shadow modifier, no raw CSS hook of its own and no
pointer query. These compromises are made once and applied everywhere:

1. **Ring instead of inset shadow.** A raised surface draws a real 1 px border
   in the ring colour taken from the design system's own recipe
   (`Metrics.raisedCardShadow(c)` → `ThemeBridge.Edge.card`/`surface`/`chip`).
   No bevel, no highlight, no drop.
2. **Solid fills** keep the `edge` ring; press feedback is GTK's `:active`
   (opacity 0.80) instead of the 98 % scale.
3. **Radii are integers** (`Metrics.radiusPanel` / `radiusControl` cast once).
4. **No pointer-type query**, so hover styling is the backend's own.
5. **No translate modifier.** The 8 pt sheet rise is expressed as a top padding
   that eases to zero (the fade is real opacity).
6. **No inline rich text.** `Text` takes a plain string, so `**bold**` and
   `*italic*` spans render as their text and inline `` `code` `` as its content.
   Fenced code, lists, headings and the code card are real structure. The native
   shell renders the same `MessageMarkup` tokens as `AttributedString`.
7. **Single-line composer** (see §6).
8. **No clipboard hook** in the GTK backend: `Clipboard.write` reports honestly
   and the copy affordance says `Copy needs the system clipboard.` instead of
   pretending. macOS/Windows shells provide it; the script is also on disk and
   listed in the inspector.
9. **The fields are containers.** A display-wide CSS provider (`FieldSkin`)
   makes the toolkit's entry transparent (palette ink, caret, selection and a
   3 pt focus ring), so **the container is the field**: one `FieldSurface` per
   input — the linen composer tray, the linen search field, the sheet fields,
   the attach path. An entry with no container would have no boundary at all.
10. **The viewport is a CPU render** (`MeshRaster` fed `viewerBackground`, the
    theme's own solid ramp, `solidEdge` edges, `viewerGrid`), composited with a
    vignette, a contact shadow and a perspective ground grid (`ViewportRenderer`,
    `ViewportGeometry`). Precision guides (rulers, guide boxes, construction
    lines) are a separate annotation pass painted last: clay (`accent`) for the
    lines — thin strokes, lighter extension lines, 45° ticks — and the theme's
    ink (`text`: espresso in light, sand in dark) for the rotated labels, drawn
    with a compact built-in 5×7 glyph set (`GuideRaster` in `PangrupaGeometry`).
    Clay on sand is a mid-tone and cannot carry small text, so the numbers take
    the ink and the clay stays on the geometry. A label
    never sits on the solid, on a guide line or on another label: it picks the
    clear side of its line, a box label sits above its box, and a foreshortened
    dimension's label goes just outside the end of its line; glyph height scales
    on the shorter side of the canvas so the text stays an annotation, not a
    headline. The dock's ruler toggle (shown only when the model has guides)
    shows and hides that layer; guides never enter the mesh or an export.
11. **Overlays are in-window** (`ZStack`), not OS sheets.
12. **Width rule.** `Spacer` does not stretch its container and `background`
    centres its child, so **every block gets `.frame(maxWidth: .infinity,
    alignment: .leading)` before its `.background(...)`**, and no child may
    exceed the width proposed to it — a fixed-width block that overflows the
    224 pt inner width of the inspector pushes the whole column off its left
    edge. Widths are derived from the column, never hard-coded.
13. **Segmented switches size their cells** with `UILayout.segmentWidth(count:)`
    because a `maxWidth: .infinity` label inside an `HStack` resolves to
    infinity while the stack is measuring; a fourth provider wraps to 2 × 2.
14. **The toolkit slider is avoided** (it is drawn in the system accent): the
    generation limits use a segmented bar with `−`/`+` steps.
15. **The focus ring is keyed to what sits under the band; every band is drawn
    inside the control's own box.** Measured on GTK 4.22.4: a positive
    `outline-offset` paints nothing but 32 corner pixels, `-3px` is clamped to
    the box edge (a closed ring over the control's outer 3 px), `-5px` is
    honoured (a closed inner frame at depth 2–4 px, radius 2 less to stay
    concentric). So:
    * transparent on `surface` / `raised` → `focus`, `-3px`: the field, the
      linen track, the raised composer tray, a ghost button.
    * transparent on `accentFill` (espresso light, linen dark) → `onAccent`,
      `-3px` — `.inkFocusRing()`: the chip's `✕`, the code card's
      `Copy`/`Collapse` and its collapsed row (8.72:1 light, 6.54:1 dark).
    * transparent on `rail` (espresso light, charcoal dark) → **sand in both
      themes**, `-3px` — `.railFocusRing()` (`onRail`): footer Settings, the
      part rows, the compact part tile, the compact `+`/gear. 8.72:1 on
      espresso, 9.74:1 on the dark rail.
    * a filled control paints its own fill under the band, so the ring is the
      fill's own ink, an inner frame at `-5px`: `accentFill` pills — Save,
      Send, Stop, Export, the studio CTA, a selected provider cell or tab —
      `.inkFillFocusRing()` (`onAccent`, 8.72:1 light / 6.54:1 dark, where
      `focus` melts into the ink and sand on the linen track is 1.16:1); the
      `inverse` rail tile `+ New` → `.railTileFocusRing()` (`railStrongInk`,
      espresso in both themes); a `dangerFill` pill → `.dangerFillFocusRing()`;
      a filled clay `IconButton(active:)` → `.clayFocusRing()`.

    `ActionButton` and `IconButton` pick their class from kind and state, so
    no call site names one by hand. Because the band is drawn inside the box,
    the selected provider cell and the narrow `Tab` close the frame that the
    outward `+2px` band had clipped to corner marks.
16. **A scroller stays in the Tab order only while it holds controls.** GTK
    makes the `GtkScrolledWindow` itself focusable, so an empty rail list is a
    blind Tab stop; but a scroller whose `can-focus` is 0 is skipped *with its
    whole subtree* (measured on GTK 4.22.4: the transcript's `Copy` /
    `Collapse` / `Show all` and the rail's part rows stopped taking Tab even
    though each button still reported `can-focus = 1`). `ScrollFocus.refresh`
    keys `can-focus` to the content — 1 when a focusable, sensitive, shown
    button or entry sits below, 0 when there is none — and runs at creation
    and on every commit, because rows land after the scroller exists. Measured:
    chat 1440×900 Tab cycle 28 stops without a draft (was 23; the rail row and
    the four card actions are now in), empty 1440×900 10 stops with no ringless
    stop (11 without the rule: the empty rail list's own scroller).
17. **The transcript's pin is a write queued on the main loop, never one made
    inside the adjustment's own `changed` emission.** `TranscriptScroll` moves
    the one GTK scrolled window's vertical adjustment, and GTK emits `changed`
    from the scroller's allocation pass: the scrolled child's offset for that
    pass is already computed and the re-layout a value write asks for is
    dropped, so the offset stays at the previous pass's value. Measured on a
    reply that landed with nothing else repainting: `value` at the bottom
    (`upper − page` = 1835) while the child's y stayed −1127 — the reply's last
    708 px below the viewport, and wheel-down at the bottom a no-op. `changed`
    therefore only queues the pin (`settleDelay`, 160 ms), which writes the
    value from a timer callback — the path the wheel takes, where every value
    change re-positions the child on the next frame. What a pin reaches is
    decided by `TranscriptKey` / `TranscriptChange` (pinned down by
    `TranscriptFollowTests`): a new row — another part, the reader's own send,
    its pending bubble, the running slot — pins wherever the reader is; a turn
    landing in the slot the running card already had, and a row still being
    measured, keep the bottom only while the reader is at the bottom. Measured
    after the change (live send, 1440×900, `a 30 mm cube`): the reply ends above
    the tray on its own 44 pt bottom padding, wheel-up still reaches turn 1, and
    a reader scrolled up during the turn is not moved by the landing (660 px
    changed, all of them the scrollbar thumb's column).

The native SwiftUI shell (`Sources/pangrupa` on macOS) reuses `AppModel`
unchanged and replaces these points with the real shadow recipes, scale press,
sheets, `AttributedString` and `NSPasteboard`.

---

## 15. AppModel boundary

`AppModel` is a `@MainActor final class` conforming to SwiftCrossUI's
`ObservableObject`; every view reads `@Published` state from it.

| property | purpose |
|---|---|
| `isDark`, `windowWidth/Height` | theme and layout |
| `sessions`, `currentSessionID`, `searchText`, `filteredSessions` | parts |
| `messages`, `transcriptItems`, `pending`, `turn`, `elapsedSeconds`, `dotPhase`, `banner`, `notice` | transcript and turn |
| `composerText`, `attachments` | composer |
| `model`, `preview`, `camera`, `showEdges`, `showGrid`, `autoRotate` | studio |
| `tab`, `overlay`, `drawerOpen`, `inspectorOpen`, `exportOpen`, `fade` | chrome |
| `collapsedCards`, `expandedCards`, `openDisclosures`, `copiedID` | transcript controls |
| `settingsDraft`, `settingsErrors`, `settingsSaved`, `settingsValid`, `hasAPIKey` | settings |

It owns no CAD logic: script extraction, validation, execution, artifacts,
journaling and settings validation are `PangrupaCore`'s. What it owns is
presentation state, timers (1 Hz elapsed, 8 Hz dots and spinner, 12 fps
auto-rotate, 120 ms camera debounce, 30 Hz fade, and the three one-shot dwells
— 1.2 s copy, 2.0 s save, 2.4 s notice), the camera, and the pure
helpers the tests pin down (`Display`, `MessageMarkup`, `AttachmentRules`,
`SettingsDraft`, `ViewportGeometry`, `ViewportRenderer`, `IconRenderer`,
`Emblem`).

---

## 16. Verification harness

`Packaging/visual-check.sh [<state> | all | verify | check | --help]` renders
the real app under Xvfb (`GSK_RENDERER=cairo`, 1440×900 screen) and writes
`Packaging/out/visual/<state>.png` (override the directory with
`PANGRUPA_SHOTS=DIR`). A run that captures builds first (`swift build`, aborted
unless green) and records the binary in `.manifest`; a rebuild during the run
fails it.

Every state gets an empty data dir of its own, and the app is launched with one
`--preview` from a single table (`preview_for`). The harness waits for the
visible `Pangrupa` window (40 s cap), sizes it, then waits for the
`.preview-ready` marker `DemoSupport` writes once the shell is in the requested
state, and asserts the marker equals the preview that was asked for. It then
*settles*: the frame right after the marker is the baseline, the first frame
that differs from it is the paint, and that one has to stop changing. A state
that is already right at the marker (`empty`) and one that never stops moving
(`running`, `busy`) hit the cap and are captured as they are. `check` prints
the state → `--preview` table and refuses a state no branch of the dispatch can
produce: the app falls back to `chat` for a `--preview` name it does not know,
so a typo would otherwise render a valid-looking, wrong frame.

`PreviewState` (`Sources/pangrupa/DemoSupport.swift`) has 17 cases: 16 previews
plus `demo`, which seeds the part and names no frame. The harness has **32
states**: 31 single frames plus `smoke`, which writes five step frames. `probe`
is one more entry and not a picture — three gestures (theme click, Settings
click, typing) measured in changed bytes, run first in `all` so a window that
ignores input fails before any capture. A state whose name is a `PreviewState`
is asked for with that preview; the rest start from `chat` (or `empty` for
`i-suggestion`) and are put into their state by a resize, a click or typed
keys — names with `i-` in front are the same shell reached by a real
interaction instead of a `--preview`. `narrow` has a preview case of its own
too; the harness asks for `chat` and sizes the window, so size and state come
from one place.

| state | preview | reached by | what it proves |
|---|---|---|---|
| `empty` | `empty` | fresh data dir | first launch: no parts, empty transcript, empty studio, no-key banner |
| `chat` | `chat` | seeded turn | a real turn: bubble, card, ink code card, stats pill, mesh, inspector |
| `light` | `light` | seeded turn | the same part with the light theme set explicitly (byte-identical to `chat`, see §17.1) |
| `dark` | `dark` | seeded turn | the same part on the dark field |
| `running` | `running` | turn frozen in flight | running card, top-bar pill, studio chip, spinner Send |
| `model` | `model` | export menu open | the studio focus and the Dimensions section |
| `guides` | `guides` | seeded guides part | dimension lines, guide boxes and the ruler toggle lit |
| `error` | `error` | failed turn frozen | error banner, `try again`, `error detail` |
| `repaired` | `repaired` | repaired turn frozen | the quiet `Fixed automatically…` note, the working code card and the 44 mm mesh |
| `attach` | `attach` | tray frozen | photo + STL chips on the composer tray |
| `photo` | `photo` | frozen | a photo chip with its thumbnail on the tray and in the bubble |
| `busy` | `busy` | frozen | running state plus the refusal notice |
| `settings` | `settings` | sheet | the two-column sheet |
| `saved` | `saved` | sheet just after Save | `Saved` in the footer |
| `acp` | `acp` | sheet, ACP provider selected | the agent picker and the agent's fields, no key field |
| `narrow` | `chat` | 820×900 (nudged 819 → 820 after the marker) | tabbed layout, drawer, the `Chat \| Model` pair |
| `1024` | `chat` | 1024×720 | the smallest supported window |
| `wide1100` | `chat` | 1100×760 | the inspector panel and the inspector toggle in the studio |
| `shrink` | `chat` | 1440×900 settled, then resized down to 1100×760 | a live resize reaches the launch layout — the same layout as a launch at that size (`wide1100`); the pair differs by a few pixels at most (this pass the composer caret's 17 px column, earlier passes 12–25 px of anti-aliased text on the breadcrumb row), so the harness allow-lists it instead of asserting byte-equality (§17.7) |
| `guides-off` | `guides` | click the dock's guides toggle | the guides go away, the solid stays |
| `guides-dark` | `guides` | click the theme toggle | the guides part on the dark field |
| `i-theme` | `chat` | click the theme toggle | the dark theme reached by a real click — the same picture as `dark` except that the composer's focus ring is gone, because the click put focus on the toggle |
| `i-typed` | `chat` | type `a 30 mm cube` in the composer | the field takes typed keys and Send comes alive |
| `i-send` | `chat` | type, then click Send | the turn goes out and the offline provider answers |
| `i-suggestion` | `empty` | click the first suggestion card | the card fills the composer |
| `i-copy` | `chat` | click Copy in the code card header | the acknowledgement shows for 1.2 s |
| `i-dock` | `chat` | click the guides toggle in the viewer dock | the dock toggle is live |
| `i-export` | `chat` | click Export in the viewer header | the export menu opens — the same picture as `model` except that the composer's focus ring is gone, because the click put focus on Export |
| `i-new` | `chat` | click `+ New` in the rail | a fresh part starts |
| `i-saved` | `chat` | open Settings, click Save | the footer reads `Saved`, the sheet closes (byte-identical to `saved`) |
| `i-cancel` | `chat` | open Settings, click Cancel | the sheet closes saving nothing — the same picture as `chat` apart from sub-pixel anti-aliasing on one breadcrumb text row (25 px, y 22), plus the composer caret's blink column in a pass where it falls into the other phase (§17.7) |
| `smoke` | `chat` | type → Send → reply → Settings → Save | the whole loop end to end, one frame per step (`smoke-1-typed` … `smoke-5-saved`) |

`verify` fails when two different frames are byte-identical, except inside the
documented classes: `chat`/`light`/`i-cancel`, `dark`/`i-theme`,
`wide1100`/`shrink`, `model`/`i-export`, `saved`/`i-saved`,
`i-typed`/`smoke-1-typed`, `i-send`/`smoke-2-sent` — one picture reached two
ways in each class (a state, and the click or smoke step that lands on it).
The list is an allow-list, not a claim of equality: `saved`/`i-saved` and
`light`/`chat` are identical this pass, while the other classes sit a few
pixels to a couple of thousand apart — the composer focus ring, the caret's
blink column, the scrollbar fade, one anti-aliased text row — which §17.7
classifies one by one.

Seeding is offline: `DemoTransport` answers with the sample part's canned reply
and the turn runs through the real pipeline (extraction, the script engine,
artifacts, journal), so the transcript, the stats and the mesh are what a real
turn produces. The behaviour states (`error`, `attach`, `busy`, `saved`) freeze
the shell in that state directly (`DemoSupport.apply`).

The offline provider reads the **last user message** of the request when it
picks a reply, not the whole body: history carries the seeded reply, which
itself prints `110`. The seeded prompt, the guides prompt and the two repair
prompts answer exactly as before; a message containing `110` returns a
110 mm tall pen holder and one containing `cube` a 30 mm cube; anything else
returns the seeded reply. So a live send changes the transcript *and* the
viewport (`30.0 × 30.0 × 30.0 mm · 12 triangles · 27,000 mm³` for the cube)
while every seeded frame stays byte-identical. `DemoReplyTests` pins the
mapping from request body to reply.

The checks that were run on the captures, and the rule each one held to:

| check | the rule it enforced | result |
|---|---|---|
| colour areas | the ΔE share of field / structure / clay / linen of every frame sits inside its accepted band | the tables in §17.1–17.3 |
| top bar | the right cluster sits inside the padding, no ellipsis, no overlap | 0 of 7 frames failed (§17.4) |
| inputs | one surface per control row, skinned fields in effect | 0 of 4 frames with a nested surface (§17.4) |
| source rules | tokens only, linen bounded, one ink card, one surface per control, no nesting | A, B, C1, C2, D ok; one expected warning (§17.4) |
| repository sweep | strings, env, forbidden names, TODO, thresholds | run during development |

Those measurements were taken during development with throwaway scripts run
against the built binary; the scripts are not shipped. What this repository
reproduces is `swift test` and `Packaging/visual-check.sh`, and the evidence
is the frames in `docs/screenshots/` with their `CAPTURE.txt` (binary md5,
build time, per-frame md5).

---

## 17. Verified measurements

One `all` pass on the frozen binary `2e26449921b6aaca0e3746f06817adaf` (built `2026-12-28 22:32`, pass
`2026-12-28T23:50:20Z`–`2026-12-28T23:59:18Z`, `newer none`) wrote **36 frames** — 31 state
frames plus the five `smoke` steps (`smoke-1-typed`, `smoke-2-sent`,
`smoke-3-reply`, `smoke-4-settings`, `smoke-5-saved`) — to
`Packaging/out/visual/` on a 1440×900 Xvfb screen with the Cairo renderer
(`GSK_RENDERER=cairo`). One state re-ran itself: `i-cancel`'s Cancel click did
not repaint the window within 6 s on the first attempt and the harness re-ran
that state from a fresh window once, which succeeded (the same picture the
first attempt had captured); every other state landed on the first try.
`.manifest` records `binary`, `built`, `newer none`, `done`, `frames 36` and 36
`frame <name> <md5>` lines; `docs/screenshots/CAPTURE.txt` is the same record
with the state → `--preview` remap. `docs/screenshots/` ships the seventeen
named frames below, each md5-equal to the published one:

| shipped frame | md5 | shipped frame | md5 |
|---|---|---|---|
| `1024.png` | `1084bcce224dc1c29ff216db71470f1e` | `photo.png` | `61191d9fbf7effc245c13588f4fc36c7` |
| `acp.png` | `d624f294724f46bb81107686e72af2b0` | `repaired.png` | `27c6f6e58878008ce5a838a2d98d916c` |
| `busy.png` | `a25570d5c37fc1cfccbd2689c4f2dd14` | `running.png` | `9e5b11f37280e73150ab0252d6534ccc` |
| `chat.png` | `2138a85a524f0acb6b2afd45412231f5` | `saved.png` | `577e81852e23b73f25cac049553b7c8d` |
| `dark.png` | `75016598f4d1af7b00d34e28ae7dda39` | `settings.png` | `a084a85d6e7a97321c09312c17a307ca` |
| `empty.png` | `6c587ff4255826a4a8f8e4a1f9f47607` | `wide1100.png` | `4226549a62e9777f0d7bcadf97bf7a93` |
| `error.png` | `c0ab64309f269e028f801ad888382c43` | `guides.png` | `3f64f20a032bdca426b4d03390af95f5` |
| `light.png` | `2138a85a524f0acb6b2afd45412231f5` | `narrow.png` | `ccaf98dc19655460fc47621d82a54621` |
| `model.png` | `6a1dd889afb1608d5b16bad8b19f002f` | | |

Every frame is measured with the ΔE*ab nearest-anchor classifier of
`docs/design.md` §8.1, whose anchor lists are the ones used here: the frame is
downscaled to 320×200 with a box filter, every pixel is converted to CIE Lab
and assigned to the nearest anchor, and the share of each band is compared
with its accepted range. The sheet frames are cropped to the modal rectangle
of `docs/design.md` §8.5 — x 305–1135, y 143–757 of a 1440×900 capture
(830×614 at +305+143) — before that same 320×200 downscale; the scrimmed shell
behind a sheet classifies poorly by design.

### 17.1 The shell, 1440×900

| frame | field | structure (ink + linen) | clay | neutral | verdict |
|---|---|---|---|---|---|
| `chat.png` | 58.0 | 26.3 (26.3 + 0.0) | 8.1 | 7.6 | ok |
| `running.png` | 56.9 | 27.4 (27.4 + 0.0) | 8.1 | 7.6 | ok (phase-variable frame, §17.7) |
| `model.png` | 57.8 | 26.3 (26.3 + 0.0) | 8.1 | 7.8 | ok |
| `light.png` | 58.0 | 26.3 (26.3 + 0.0) | 8.1 | 7.6 | ok (same pixels as `chat`, see below) |
| `dark.png` | 56.5 | 31.3 (dark structure) | 8.3 | 3.9 | ok |
| `empty.png` | 78.2 | ink 14.9, linen 0.0 | 5.2 | 1.7 | ok (sparse floor: field ≤ 80, ink ≥ 14, clay ≥ 4) |

Accepted bands: light field 55–65, ink 25–30, clay 8–12, linen ≤ 5; dark field
55–65, structure 28–36, clay 8–12. The espresso rail is what carries the 30 %:
it is the one large ink mass (18.8 % of a 1280×800 frame on its own), joined by
the ink code card, the user bubble, the primary CTAs and the type.

`light.png` and `chat.png` are byte-identical: the default theme is already
light, so the explicit-light preview is the same picture. The harness keeps the
state for symmetry with `dark` and allow-lists the pair as one picture in
`verify` — it is expected, not two different states collapsing into one.

### 17.2 The sheet (a modal over the shell — different floors)

| frame | modal rect (`docs/design.md` §8.5) | field | ink | linen | clay | neutral | verdict |
|---|---|---|---|---|---|---|---|
| `settings.png` | 830×614 at +305+143 | 81.1 | 2.7 | 5.0 | 6.5 | 4.7 | ok |
| `saved.png` | 830×614 at +305+143 | 81.0 | 2.4 | 5.0 | 6.8 | 4.7 | ok — the `Saved` pill is a real confirmation (67×36 px of `accentSoft`, +0.3 clay over `settings`, §17.5) |
| `acp.png` | 830×614 at +305+143 | 78.4 | 2.7 | 4.5 | 9.8 | 4.7 | ok |

A sheet is mostly its own light body (fields, card), so the shell bands do not
apply inside it: it is judged on the §8.5 gates — field ≥ 55, clay ≤ 15 — and
the linen cap (≤ 5) is met at the cap: 5.0 on `settings`/`saved`, 4.5 on `acp`.

`saved.png` and the harness's `i-saved` are deliberately the same picture — the
acknowledgement reached by state (`--preview saved`) or by a real click on Save;
`verify` allow-lists the pair, and the policy checker prints the exemption note
for it.

### 17.3 Auxiliary states (warnings only)

| frame | field | ink | clay | note |
|---|---|---|---|---|
| `error.png` | 60.4 | 23.4 | 8.5 | ink 1.6 pt under the 25 % floor — a banner adds a clay/neutral surface where the rail's mass is partly covered |
| `busy.png` | 57.4 | 26.8 | 8.1 | ok (phase-variable frame, §17.7) |
| `photo.png` | 66.0 | 18.7 | 8.0 | field 1 pt over 65 — a photo chip's thumbnail is a neutral image on the tray |
| `guides.png` | 56.4 | 23.8 | 8.5 | ink under the floor — the guide overlay's paper-white rules cover part of the ink mass |
| `repaired.png` | 57.8 | 26.3 | 8.1 | ok (linen 0.0) — one assistant card instead of two, so the rail's mass carries the ink share on its own. From this pass like every other frame (it used to be a separate capture) |
| `attach.png` | 57.1 | 26.8 | 8.1 | ok (linen 0.0) — the tray's photo and STL chips |
| `narrow.png` (820×900) | 52.5 | 37.4 | accent 5.4 | bands are locked on 1440×900; a narrow frame is judged on colour roles only (the rail is 8 % of this window, the pane is one column) |

### 17.4 Structural checks

* Top bar: 8–9 elements inside the padding on `chat`, `empty`, `running`,
  `model`, `narrow`, `wide1100`, `1024` — 0 of 7 frames failed.
* Inputs: one surface per control row on `chat`, `empty`, `running`, `model` —
  0 of 4 frames with a nested surface.
* Source rules: A, B, C1, C2, D ok; one warning (E) — `ViewportPanel` has a
  `raised` card that contains an `IconButton` and a `PanelFill` (the export
  menu's own rows on the popover card), which is the intended menu-on-card
  nesting.
* Inspector column: MODEL band, hero volume, Dimensions, Export files, Script,
  Details all end at the same x — verified by pixel row scans; the hero is the
  volume figure (`41,635 mm³`) with the caps label above it.

### 17.5 Feedback dwells, measured on screen

| what | token | painted on screen |
|---|---|---|
| `Saved` (settings sheet footer) | `Metrics.saveFeedbackDwell` **2.0 s** | +0.45…+0.57 s → +2.28…+2.45 s; the sheet closes at ≈2.36–2.45 s |
| `Copied` (code card header) | `Metrics.copyFeedbackDuration` **1.2 s** | +0.25–0.37 s → +1.45–1.62 s |
| notice row (chat column flow) | `Metrics.noticeDwell` **2.4 s** | +0.29 s → ≈+2.8 s |

The save dwell is longer than the copy dwell because its close timer is armed on
the click while the sheet's view graph commits and repaints 0.5–1.0 s later
under the software renderer: the dwell has to outlast the raster, not the click.
At 1.2 s the dwell and the latency were the same size, and the `Saved` frame was
cleared before it was ever painted.

**The `Saved` pill is its own confirmation, never a disabled Save.** The
`SettingsSheet` footer draws a non-clickable `Text(UIText.saved)` in `text` on
`accentSoft` with an `edgeChip` ring, at the medium button's geometry so the
footer does not move — **7.29:1** (`text` on `accentSoft` over `surface`;
measured fill (215,205,200), label (73,54,40)). The generic disabled look (Send
with nothing typed, a stepper at its bound) is deliberately unchanged in this
round; the follow-up is written up in `docs/design.md` §5. Three dwell tokens
exist and no more: `copyFeedbackDuration` 1.2, `saveFeedbackDwell` 2.0,
`noticeDwell` 2.4 — there is no separate long-copy value.

### 17.6 Attachments, proven live

The paperclip's GTK chooser (one `Images and STL` filter, multi-select) now
delivers its accept, proven on this generation by picking three files: a PNG →
a chip carrying the decoded 32 pt thumbnail; a 684 B STL → the pill
`STL · case.stl · 684 B`; a 21 MB STL → the size-refusal notice
`"big-scan.stl" is 21.0 MB — the limit is 20 MB.` and no chip. Ctrl+V and the
window drop are unchanged.

Sizes on the chip and on the sent-message STL badge are `Display.fileSize`:
`0–1023` → `684 B`, under a megabyte as whole KB rounded up (`15 KB`),
otherwise one-decimal MB (`2.1 MB`). Limits and refusal sentences stay in MB.
A file of 1 MiB − 1 byte reads `1024 KB` — an edge pinned by test and kept
deliberately. Sizes under a megabyte no longer read `0.0 MB`.

How the picker is probed: `Ctrl+L` → type the folder (or the full file path —
the inline completion mangles a bare path when a sibling shares the prefix) →
`Return` → click the row (the first row sits at y 87) → **Attach at (780,346)**;
Cancel is at (702,346).

### 17.7 What varies between passes — classify, do not pin

* `running`, `busy`, `i-send`: dots and spinner phase; a capture that lands
  mid-turn can show `starting` where another shows `building`.
* the composer caret: one 17 px, 1 px-wide ink column that blinks while the
  composer holds focus, so a frame may or may not carry it. This pass it is in
  `chat`, `1024`, `narrow`, `wide1100` and `i-cancel`, and not in `i-typed`,
  `smoke-1-typed` or `shrink` — nor in any frame where the click took focus
  off the composer.
* `wide1100` and `shrink` are the same layout, a few pixels apart: this pass the
  caret column alone (17 px at x 156, y 698–714), earlier passes 12–25 px of
  anti-aliasing along the breadcrumb text row (`y 22`), and one pass 0 px. The
  harness allow-lists the pair; it never asserts them equal.
* `i-send` and `smoke-2-sent` are the same post-Send picture reached two ways
  (the state, and `smoke` step 2), the running bubble `building · 0s` still in
  the transcript: this pass 2348 px apart — 2280 px of the 5 px transcript
  scrollbar strip (x 655–659) at a different fade, and 68 px of the three-dot
  indicator one phase step apart. They collided byte-for-byte on the previous
  attempt of the same binary, so the pair is allow-listed like the others.
* `i-typed` and `smoke-1-typed` differ by the caret column alone (17 px at
  x 427, y 838–854): `i-typed`'s caret is in its off phase, `smoke-1-typed`'s on.
* `i-copy` is the first real `Copied` frame ever published: on every earlier
  binary the click landed in the code-card body and captured nothing, which is
  why the frame used to be identical to `chat` (bar the 5 px scrollbar strip).
  The acknowledgement is the right-aligned label widening 12 px to the left
  (ink in x 482–527, y 286–298): the 13×14 box at +482+285 reads 48 light
  pixels on the ack where plain and pressed (`:active`) `Copy` both read 0, and
  hover paints nothing on this control. Against `chat` the frame differs in four
  places — the ack label, the 5 px transcript scrollbar strip (x 655–659,
  y 292–805), the composer's focus ring gone (rows 816–818 and 871–875,
  x 276–647; the border is (73,54,40) in `chat`) and the caret's blink column
  (x 332, y 838–854). The hash moves between runs with the caret and the
  scrollbar fade, so the band, not a hash, is what identifies the ack.

### 17.8 Reproducibility

Only the harness reproduces the published set. A bare `--preview <state>` sweep
with a throwaway `HOME` differs by the 17 px caret blink, and `settings`,
`saved` and `acp` differ by thousands of pixels because the `HOME` changes the
API key and the config-path line in the footer. Harness-only names (`light`,
`guides-off`, `guides-dark`, `narrow`, `1024`, `wide1100`, `shrink`, `i-*`)
silently fall back to `chat` under `--preview`.

### 17.9 Known limits measured on this binary

* **The transcript's pin lands one beat after the row is measured** (§14 point
  17): the viewport is moved by a write queued on the main loop, 160 ms after
  the content changed, so the newest row settles into view about 180 ms after
  it was measured rather than mid-commit. A reply that landed with nothing
  else repainting used to stay cut by the composer tray for good; it now ends
  above the tray, and the follow costs no jump. The native shell scrolls
  natively.
* **A single-line composer cannot show a 45- or 49-character prompt whole**
  (§3.2): the field holds ~32–33 characters at 1440×900. The first suggestion
  (`a 40 mm hexagonal pen holder with a 3 mm wall`, 45) reads
  `a 40 mm hexagonal pen holder with`; the second (`a 30 mm cube with a 12 mm
  hole through the middle`, 49) reads `a 30 mm cube with a 12 mm hole th`; the
  third (`a cable clip for a 5 mm cable`, 29) fits whole. The fill puts the
  caret at the start so the prompt reads from its beginning, `End` goes to the
  tail (`agonal pen holder with a 3 mm wall`), and the whole text is one hover
  away (`.help(composerText)`). The growing multi-line composer is the native
  shell's job.

### 17.10 Not exercised on this binary

* Live providers were never exercised against real endpoints: OpenAI chat and
  Responses, Anthropic, and the ACP agent (`agy`). Everything above ran on the
  offline `DemoTransport`.
* The macOS native SwiftUI shell is deferred; the Linux GTK4 shell is the only
  one captured.
* Windows / WinUI is unverified.
* A real Nautilus XDND drag, and Wayland.
* Software-rendering paint latency: a sheet state change was measured at up to
  ~1.0 s, which is why the save dwell is 2.0 s and the copy's 1.2 s stays where
  it is (§17.5).
