# TV Remote

TV Remote has native SwiftUI apps for Mac and iPhone. The Mac app opens and places two windows from YouTube TV, Prime Video, YouTube or Netflix in your signed-in Chrome profile. It uses macOS Accessibility for window placement and runs without a Chrome extension. The iPhone companion supports the original YouTube TV and Prime Video workflow. Sign-in and playback use the provider controls in Chrome.

Build and install the Mac app from the repository root.

```sh
scripts/build-native-mac.sh --install
```

Open **TV Remote** from your user Applications folder and allow window placement when prompted. [Mac installation and first setup](apps/native/README.md#mac)

## Legacy Chrome extension

- Queue supported YouTube TV and ordinary YouTube links, then explicitly play the next item.
- Open, arrange and control up to four native player windows with the compact remote.
- Start a YouTube TV channel and a Prime Video event page together in a saved two-show layout. Start Prime playback in its native window.
- Save screen layouts, manage guide channels and recover known windows after Reload.
- Prime Video and Netflix currently support counted native attention windows; their playback controls and identity remain unavailable.

Chrome development requires Google Chrome, Node.js 24 and Python 3. Watching requires your own provider access. The extension’s four-window software limit is independent of account allowances.

See [usage](START_HERE.md) for controls and [architecture](docs/ARCHITECTURE.md) for implementation boundaries.

## Chrome extension quickstart

From the repository root:

```sh
npm ci
npm run build
npm run preview
```

Open `http://127.0.0.1:4173` for the illustrative fixture preview. It cannot sign in or play video. Building writes `dist/chrome-extension`; rebuild it in place during local development.

Load or update the extension from `dist/chrome-extension` following [development](docs/DEVELOPMENT.md#chrome-installation-and-updates). See [usage](START_HERE.md) for the remote and native sign-in flow.

## Checks

```sh
npm run typecheck
npm test
npm run docs:check
npm run build -- --check
```

The last command compiles in memory without replacing build output. Tests use synthetic data and mocked browsers; they do not prove live playback or entitlements.

[Documentation](docs/README.md) · [Architecture](docs/ARCHITECTURE.md) · [Troubleshooting](docs/ERROR_HANDLING.md) · [Security](docs/SECURITY.md) · [CI](docs/CI.md)
