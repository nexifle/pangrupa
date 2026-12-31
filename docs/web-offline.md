# Browser CAD: storage, offline use and deployment

## Keep a copy outside the browser

Use **Save** before **Export → Saved project**. The `.pangrupa.json` file contains the saved script, history and references. A pending rename changes the download name and title, not the stored project. Unsaved script changes are not in that backup; **Export → Script** downloads the editor text separately. **Import project** opens a copy with a fresh ID in either Web or Local. Imports are limited to 64 MiB. The same v1 allow-list is applied on import and export: no provider settings, credentials, active jobs, file paths or source IDs. The message text and files themselves may contain sensitive information. Protect these downloads as you would the original project.

Web storage belongs to this browser profile and origin (including the port). Changing host, clearing site data, private browsing or browser eviction may make it unavailable. No project data is kept in the service worker cache.

- IndexedDB `pangrupa` v2 separates `projects` from `histories`. Upgrading v1 moves inline histories in the upgrade transaction. Saving a stale tab fails instead of overwriting a newer revision.
- Imports with attachments or references write the history to a new `pangrupa-v1/<uuid>.json` in OPFS, close it, then commit the pointer and project together. If OPFS is unavailable, the complete history stays in IndexedDB and the same file picker and downloads still work. A missing OPFS file prevents backup rather than silently losing attachments. A failed metadata commit attempts file cleanup; a crash between the two stores can leave an unreferenced file.
- The Parts panel warns at 90% of the estimated origin quota when the browser supplies estimates. A quota error can still occur earlier. If storage is blocked, download your script before reloading. Browser storage is not a substitute for a backup.

## Static deployment

On Linux x86_64 with Swift 6.4.4, run from the repository root:

```sh
bash Packaging/setup-wasm.sh
cd Web
npm ci
npm run build:web
```

Deploy **only** `Web/dist/web` on a dedicated HTTPS origin. The site needs no Local API, Swift process or server-side rendering. `Packaging/web/Caddyfile` is an example for Caddy 2. Set `PANGRUPA_HOST` to the public DNS name, `PANGRUPA_ROOT` to the absolute deployment directory, and run `caddy run --config Packaging/web/Caddyfile --adapter caddyfile` from the repository root. Use a trusted certificate. Never serve source files, test outputs or a directory containing user data. Hash routing requires no HTML fallback for missing assets.

Serve `.wasm` as `application/wasm`, JavaScript as JavaScript and `/`, `/index.html`, `/sw.js` with `Cache-Control: no-cache`. Permit revalidation, not `private` or `no-store`, on these public responses. Use immutable long-lived caching only for hashed `/assets/` URLs. Compression is fine; do not rewrite the decoded bytes. Publish hashed assets before switching the entry and worker together. Keep prior hashed assets available while older tabs may still need to fetch CAD for the first time.

## Offline lifecycle

Open the site online and build a model before disconnecting. Chat alone loads the static shell, not the worker or the two CAD modules. The first build fetches them. Check that a service worker controls the tab and Cache Storage contains both `.wasm` files and the CAD worker. Browser policy, storage pressure or a failed installation can leave online use available without an offline copy. Test by disconnecting and reloading a saved project. Model building, editing, saving and exporting should work without Local or a network. Provider calls still require a network.

Vite writes `sw.js` only for the Web build. It pins a cache generation to the worker source and SHA-256 inventory of emitted assets. Only exact static GET URLs are eligible; the worker requests its own credential-free bytes with integrity checks. Query strings, authorization headers, API requests and non-GET operations are not cached. Installing a new release also fetches its matching engine if the prior cache held CAD. A failed installation keeps the active worker. Close **all** tabs of the site to activate a waiting update; it does not take control in the middle of a session.

## Verification

After building both modes and the Local test binary, run from `Web` with OpenSSL and Chrome installed:

```sh
PANGRUPA_BROWSER=chrome npx playwright test tests/offline.spec.ts
```

The test uses a temporary self-signed HTTPS preview, checks actual requests and cache entries, and stages an incomplete release followed by a complete one. The Local round-trip test uses the existing isolated Local fixture. Set `PANGRUPA_WEB_DIST` to select a separate static build. This test does not validate a public TLS endpoint or the Caddy executable.

### Phase 4 measurements

Linux x86_64, Core i5-12400, 30 GiB RAM, local HTTPS, no Local API. These are single observations on this machine, not network or percentile guarantees. Build and reload timings end at the rendered frame, including renderer readiness. Cancellation measures the click to visible feedback.

| Browser | Renderer | Cold box | Offline saved box reload | Warm lens adapter | Cancel |
| --- | --- | ---: | ---: | ---: | ---: |
| Chrome 158 | WebGL2 | 1,419 ms | 732 ms | 893 ms | 37 ms |
| Firefox 162 | Raster | 1,738 ms | 1,014 ms | 1,052 ms | 179 ms |
| Playwright WebKit 27.2 | WebGL2 | 1,661 ms | 998 ms | 1,577 ms | 58 ms |

Chat requested no WASM. Each browser opened an offset 40 × 30 × 20 mm box, saved it, reloaded without the network (static server stopped for WebKit), exported, changed the script to the lens adapter, saved and reloaded. The Chrome HTTPS suite additionally covered a Local → Web → Local download round trip, migration from v1, OPFS fallback, a stale tab, blocked IndexedDB, a simulated 91% quota estimate and a forced quota exception after staging an OPFS file.

`npm run test:wasm` compared the browser worker with the native CAD process in Chrome, Firefox and Playwright WebKit. The lens adapter’s signed PGM1 volume was 49,361.86652 mm³ versus 49,361.86426 mm³ in the model metadata. Checks included the bounds, component count, watertightness, error propagation and retention of the last good model after a failed boolean operation. Only the deterministic primitive required byte-identical exports.

External readers checked exports from all three browsers. Trimesh 5.2.6 read STL and GLB (metres, Y up); lib3mf 2.5.0 confirmed millimetres and an oriented manifold; OpenCascade 8.0.1.2 read STEP as a valid solid. After coordinate conversion the offset box spanned (−17, −8, 0) to (23, 22, 20) mm, volume 24,000 mm³. The Firefox adapter had 15,192 faces and a valid STEP solid of 49,361.8643 mm³. These are library import checks, not GUI application tests.

| Module | Raw bytes | gzip level 9 | Brotli level 6 |
| --- | ---: | ---: | ---: |
| Swift `-Osize` | 61,125,658 | 21,271,696 | 16,617,174 |
| Manifold | 302,700 | 107,945 | 96,394 |

In each browser an instrumented worker ran eight consecutive lens builds, each followed by mesh retrieval, all four exports and a 300 × 200 PNG. Swift linear memory grew from 71,368,704 bytes after cycle one to 73,531,392 after cycle two, then stayed at 82,247,680 for cycles three through eight. Manifold stayed at 16,777,216 bytes. These figures measure allocated linear memory, not process RSS or live objects.

The Swift and Manifold linear memory limits are 512 and 256 MiB respectively, not a cap on total browser memory. The browser worker reports Manifold failure instead of retrying via the native BSP fallback. Linux WebKit does not qualify Safari on macOS or iOS. Long-session memory growth, repeated cancellation latency across target devices and Safari acceptance remain open. The native `BuiltinTests.testThreadUnionedWithShankIsWatertight` failure also remains unresolved.
