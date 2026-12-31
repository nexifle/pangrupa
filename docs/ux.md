# The Pangrupa workspace

[Web](web-offline.md) and [Local](api-local.md) use the same [React workspace](../Web/src/Workspace.tsx). Web runs CAD in a browser worker; Local opens the browser from a native loopback server. The [previous UX plan](https://github.com/nexifle/pangrupa/blob/85e50b93baf825e02345d0a63cbf76c8e39d823e/docs/ux.md) records earlier decisions, not current instructions.

## Start without an account

Choose **Open editor** in the empty viewport or **Edit script** in the toolbar, paste the following and choose **Build**:

```pgs
let part = Box(64, 36, 14) - Cylinder(10, 40)
dimensions()
```

The hole should pass through the plate. The inspector should show 64 × 36 × 14 mm and a watertight mesh. Enter a part name, save, then open the project from **Parts**. A failed build is not a saved revision. Correct the script or cancel and keep the draft.

## Work with a model

- **Parts and Conversation** share the left panel. Search the saved parts or choose **New part**. The conversation belongs to the active part. Hide the panel to make room for the model.
- **Viewport**: drag to orbit, select **Pan** to move the view, wheel to zoom, and press Home with the viewport focused to fit the model. **View** changes display and projection. **Guides** toggles display-only annotations. A renderer change should preserve the camera.
- **Inspector**: check dimensions, volume, triangles, bodies, watertightness and bed contact. Switch to script and details for the source and build metadata. These checks do not certify a printable or safe design.
- **Export**: download STL, 3MF, STEP or GLB for another tool, or Script for editable code. Save first, then choose **Saved project** for a portable `.pangrupa.json` including conversation and references. **Import project** creates a copy in either mode. Backups may contain sensitive text and files. See [storage limits and recovery](web-offline.md).

At 1100 CSS pixels and up both panels can flank the viewport. Drag a divider or focus it and use the arrow keys. Double-click to reset. At 820–1099 pixels, opening Inspector temporarily replaces the left panel; closing it restores that panel. Below 820 pixels use the drawers. Changing width must not reset the draft, selected part or camera. See [resize tests](../Web/tests/panel-resize.spec.ts).

## Optional AI

In **Settings**, choose OpenAI, Responses or Anthropic, check the endpoint before entering a key, then fetch models or enter a model ID. Start with one model for text and images. Enable **Separate vision model** only if needed. Save to apply changes. Settings also contains **Licenses**.

Prompts and attached material go to the selected provider. During generation, send an instruction to steer the turn or choose **Stop**. On failure, review the error before using **Retry**. The script remains available for manual changes. The application does not supply a provider account.

- **Web:** requests go directly from the browser. If CORS or a provider policy blocks access, use Local. The default is session-only credentials. Optional password protection encrypts stored provider settings, but cannot protect unlocked credentials from malicious code on the page. Clearing site data may remove both projects and saved settings.
- **Local:** the Swift server contacts providers. A trusted ACP agent installed on the machine can also run over stdio. Closing the tab does not stop the server. Relaunch Pangrupa or choose **Open** from the tray to reopen it. Choose **Quit** in Settings or the tray to shut it down. Do not share the launch URL.

## Reproduce the gallery and interaction checks

With both production builds and a Playwright browser available, run from the repository root:

```sh
PANGRUPA_BROWSER=chrome sh Packaging/visual-check.sh all
```

Omit `PANGRUPA_BROWSER` for Playwright's bundled Chromium. Use `web` or `local` instead of `all` for one mode. By default the script reads `Web/dist/web` and `Packaging/out/local/bin/pangrupa`. Override with `PANGRUPA_WEB_DIST` and `PANGRUPA_TEST_BINARY` (absolute or relative to the repository root). It never rebuilds either product. The Local fixture uses embedded assets and a fresh workspace, not `--assets` or the user's data.

The script prints the capture directory under `Packaging/out/visual/`. Set `PANGRUPA_SHOTS` to a fresh directory to keep evidence elsewhere. Inspect `Web/` and `Local/` against the [state map](fase-6-visual.md). Review the six PNGs in `gallery/` at full size before copying them into `docs/screenshots/`. The [gallery test](../Web/tests/gallery.spec.ts) supplies deterministic loopback replies with the repository's lens adapter and nightstand scripts. Both modes build and render these models; no screenshots are composited or drawn by the test. Settings is captured before any provider configuration.

For motion, contrast and gestures, follow the [design checks](design.md); still images alone cannot verify them.
