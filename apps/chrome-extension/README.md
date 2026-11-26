# Chrome extension

The root build bundles content, background worker, remote, panel and monitor drawing entries into `dist/chrome-extension`. Content mounts an isolated Shadow DOM launcher. The worker owns validated commands, windows and storage; the remote manages up to four native player windows including the original.

**New show** starts from an empty remote using fresh native listings and the last confirmed channel or first available live channel. Further presses add shows; **Pick a channel** opens specific choices. **Arrange shows → Change layout** supports one to four shows, presets and custom per-show rectangles. The worker-owned monitor canvas supplies actual logical screen coordinates without capture or a native overlay.

The manifest requires storage and YouTube TV page access. Optional display access supports area selection. Optional scripting reconnects the designated player using the packaged content script. Native account/player controls stay available.

The standalone Mac app has its own window manager and setup flow. [Mac quickstart](../native/README.md#mac)

The extension’s two-show setup uses one YouTube TV channel and one Prime Video detail page. The worker retains window ownership. Prime Video opens muted in its own window for the native Watch or sign-in step. Retry only recreates its selected slot after confirming closure.

The extension keeps the existing profile’s guide adapter, browser readbacks, capacity and audio policy in one worker.

Amazon documents browser viewing for live events. Its developer playback directives and catalog deep links apply to integrated Fire TV apps. The Chrome path uses ordinary detail links with the on-page Watch or sign-in step. A general Prime browse destination can help the user find a title independently of the managed slot. [Amazon live-event help](https://digprjsurvey.amazon.com/csad/help/node/GMCZKB22TXXZC7H9) · [Amazon Fire TV integration](https://developer.amazon.com/docs/catalog/integrate-with-launcher)

Guide actions require fresh observed watch targets. Added windows are muted before navigation. Explicit audio selection uses shared mute-before-enable policy; focus, recovery and placement preserve audio choices. Worker restart recovers verified ownership rather than recreating players or replaying audio enable.

[Development](../../docs/DEVELOPMENT.md) · [Usage](../../START_HERE.md) · [Architecture](../../docs/ARCHITECTURE.md)
