# Development

Use Node.js 24 (`.nvmrc`), Python 3 and the root npm lockfile. CI selects Python 3.14. No environment variables or API keys are needed for the build, tests or fixture preview.

The [native app guide](../apps/native/README.md) covers Swift builds, iPhone signing and the native review path.

## Install dependencies

Run commands from the repository root:

```sh
npm ci
```

## Build and preview

```sh
npm run build
npm run preview
```

The build bundles the Chrome worker, remote, drawer, provider content scripts and monitor drawing window into `dist/chrome-extension`. It audits the exact manifest permissions and writes `build-identity.json`. The preview serves the existing output at `http://127.0.0.1:4173`; rebuild after source edits and stop the server with Ctrl+C. Preview preferences are separate from extension preferences. The preview cannot sign in or play video.

`npm run build -- --check` compiles and checks permissions in memory. It neither prepares preview files nor replaces an existing build. A normal build replaces generated output in place; bundles can be regenerated from source.

## Chrome installation and updates

Open `chrome://extensions`, enable Developer mode, choose **Load unpacked**, and select `dist/chrome-extension`. Click the toolbar icon, then **New show**. Complete provider sign-in in the native window if needed. See [usage](../START_HERE.md) for controls and optional provider access.

For updates, close the remote and any drawing window, rebuild, Reload the existing extension entry, then reopen the remote. Keep the same extension ID and storage. Known surviving windows recover; the remote also detects and connects up to four existing YouTube TV watch players. Overflow, interrupted openings and failed detection remain visible for explicit recovery. Changed browser identities never inherit historical Return placement. Use Retry detection to grant reconnect access, or native controls and normal page refresh when reconnection is unavailable. Do not reinstall or clear storage as a repair.

Chrome's version comes from `apps/chrome-extension/manifest.json`. Root/workspace package versions are package bookkeeping. `build-identity.json` identifies generated inputs; matching version numbers alone do not prove a build matches current source. Neither compilation nor a build fingerprint identifies the revision currently loaded in Chrome.

## Tests

```sh
npm run typecheck
node --import tsx --test tests/ssot.test.ts
npm run docs:check
npm run build -- --check
```

Choose affected test files for a focused change. `npm test` discovers the synthetic TypeScript tests under tests, apps and packages. `npm run verify:source` combines strict TypeScript, that test suite, in-memory compilation and docs checks. `npm run verify` also writes a new extension build. Run `swift test --package-path apps/native` separately for native source changes with full Xcode selected.

See [test coverage](../tests/README.md) and [CI](CI.md) for broader checks and reports. Automated checks use synthetic inputs; native playback, account access, audible output and physical monitor placement require user-operated review. Do not attach browser automation to protected playback.

## Contributing

Keep selectors and controls in service adapters, capacity/audio policy in quadbox, preference validation in storage, and serialized browser mutations in the Chrome worker. [Architecture](ARCHITECTURE.md) describes these boundaries. Preserve saved schemas, native account controls and unrelated tabs/windows.

Keep generated output, credentials and browser state out of Git. Required fixtures and authored assets belong in source control. Use portable repository paths in documentation, and run `npm run docs:check` after changing links or instructions.

## Owner-operated provider review

Review requires a task that includes the relevant installation and live operations. The owner operates protected playback; engineers prepare checks, interpret sanitized observations and implement supported behavior. Do not attach browser automation, inspect credentials/private provider state, or collect protected captures. Follow the [standalone Mac review](../apps/native/README.md#physical-review) when testing the Mac app. During an extension review, keep the existing extension entry and storage.

For capability discovery, compare a known title/detail page, any trailer or ad, and owner-selected main content. Record whether ordinary observable identity distinguishes the intended movie/episode, readiness and completion. Review Play, Pause, mute and volume separately, comparing each supported action with readback; preserve the owner's starting audio choices. Unknown identity remains unknown even if a video is visible or the owner confirms a title. An unavailable capability needs a documented limitation or an owner scope decision, not guessed selectors or a positive fixture fabricated from a negative example.

For delivery review, check each service independently, then repeated services and a four-service mixture where account allowances permit. Exercise queue edits, Play next, full-slot replacement, one/two/three/four-window layouts, explicit sound changes, native fallback, remote reopen and recovery. Check that unrelated tabs, settings and audio survive. Record the reviewed build/version, scenario, observed result, limitation and owner decision in the relevant existing usage/test documentation; keep account details private. A service/account restriction leaves that scenario unresolved rather than passed. Repeat only flows affected by corrections.

### Standalone Mac Prime playback check

On November 25, 2026, the installed development-signed Mac app (`0.1.0`, build `1`) opened two 720 × 405 Chrome windows in the upper-left stack. After Start, the new Prime tab reported audio playing. The tab’s audio indicator cleared after Play / Pause and returned after the second press. The YouTube TV window kept its measured position and remained on the network page. The check used Chrome’s tab-level audio indicator, and the final Prime window was left playing.

### Standalone Mac YouTube and Netflix check

The redesigned Mac app opened a pasted YouTube share link above a pasted Netflix title link without saving the temporary setup. It reported 720 × 405 for each Chrome window in the upper-left stack. Chrome’s YouTube tab audio indicator was present on launch, cleared after the window card’s Play / Pause command, and returned after the second press. The Netflix public title opened and required sign-in. Signed-in Netflix playback and playback controls still need a live check.

### Legacy Chrome extension two-show review

1. Reload the existing extension entry from the rebuilt directory. Reopen the remote, check the generated build identity against the loaded remote and worker, and begin with both playback windows closed.
2. In the remote, select a currently accessible YouTube TV channel, enter an exact URL for an available Prime event, choose a saved two-show layout, and press **Start**.
3. Compare the saved positions with the current display bounds and work areas. Verify each actual window against its selected position and order. The worker reads back the changed bounds and reports any operating-system clamping beyond its two-logical-pixel tolerance or below its minimum player size. Record placement and playback as distinct observations.
4. The owner checks the YouTube TV picture and uses **Watch Live** in Prime if offered, finishing sign-in there if prompted. Verify the intended event picture while YouTube TV remains visible. Record the native action or provider restriction observed.
5. Reopen the remote while YouTube TV is working. Use **Focus Prime Video** on the surviving Prime window. Then close Prime and use **Retry Prime Video** to reopen only its slot. Check that YouTube TV keeps its window, placement and audio. After both close, confirm that the session can start again from the saved setup.

#### Philips layout readback

On November 25, 2026, the Chrome layout editor and macOS display information gave these rectangular bounds for the Philips PHL 346E2C. Values are logical desktop coordinates.

| Rectangle | Left | Top | Width | Height |
| --- | ---: | ---: | ---: | ---: |
| Full macOS display | -1007 | -1440 | 3440 | 1440 |
| Chrome work area | -1007 | -1410 | 3440 | 1410 |
| Saved stacked area | 713 | -1410 | 1720 | 906 |
| Planned YouTube TV window | 713 | -1410 | 1720 | 449 |
| Planned Prime Video window | 713 | -953 | 1720 | 449 |

The saved area starts at the horizontal midpoint and the top usable edge. Its bottom is `-504`, exactly 65% of the way from the full display's top to bottom. The plan divides the area with an 8-pixel gap.

The earlier Chrome picker could offer a cached channel name before the new player’s native Live guide resolved it. The owner-operated Start and Watch Live checks were still pending at that measurement.

#### Historical bridge-based run on November 25, 2026

Before the standalone Mac app, TV Remote 0.1.0 (1) used Chrome extension 0.2.15. Its running remote and worker both reported build `251849941b0dd919` after the in-place Reload. The review used a current named YouTube TV entry and an attributed Prime detail link on the Philips layout.

The first Start placed both windows and exposed two startup errors. The YouTube TV startup bound to a provisional player key and reported that the player had changed. The Prime launch reported an ownership error even though the placed window subsequently verified. The worker now waits for the intended ready watch identity before requesting YouTube TV Play. Prime placement and native attention are reported even if the immediate focus check fails. Explicit Focus still verifies the current window and its only tab before acting.

On the clean rerun, a single Start created two Chrome windows. TV Remote and the macOS window server reported `(713, -1410, 1720, 449)` for YouTube TV above `(713, -953, 1720, 449)` for Prime. The pre-existing Chrome window stayed at its original bounds. Quitting and reopening TV Remote restored the two-slot session through the bridge without another Start. YouTube TV identified the scheduled program and reported it ready and paused. Prime reported native action needed. The owner-operated picture, audio and live recovery checks remain pending.
