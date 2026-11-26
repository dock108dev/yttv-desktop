# TV Remote for Mac and iPhone

Use TV Remote to save a viewing setup and place two Chrome windows. The Mac app runs without a Chrome extension or Native Messaging host. Provider sign-in, playback and audio use Chrome’s native pages.

## Mac

1. [Install TV Remote](#local-builds-and-install), then launch it from your user Applications folder. Sign in to the providers in the Chrome profile you use for watching.
2. Choose **Allow Window Placement**. In **System Settings → Privacy & Security**, enable TV Remote under **Device Control and Data Access** (called **Accessibility** on some macOS versions).
3. On **Remote**, choose a source for each window. Either window can use YouTube TV, Prime Video, YouTube or Netflix. Use the window menu to add a title or watch link, or find a saved or imported destination in **Guide**.
4. Choose **Placement** and press **Start** to open the current selections. Use **Save Setup** to keep the pair for reuse. In a stacked layout Window 1 appears above Window 2. TV Remote requests Play when a Prime title exposes a clear Play or Watch control. Choose the live feed on a YouTube TV network page, or select a title from a YouTube or Netflix browsing page. Complete any provider sign-in in Chrome.

Use **New Layout** or **Edit Layout** to choose a display and draw an area for **Stacked** or **Side by Side**. With **Custom**, choose a display and draw a rectangle for each window. For a corner stack, drag the outline to the top left and resize it in the preview. The percentage fields let you fine-tune the placement. TV Remote uses macOS display bounds and clips placement to the usable desktop. Chrome enforces its own minimum window size. Enlarge the area if the app reports that a rectangle is too small.

Use the layout action on **Remote** to apply a layout to the open pair. **Focus** brings the selected window forward. **Retry** focuses a surviving window or reopens the selected slot after it closes. The window cards show the reported placement.

Use **Play / Pause**, **Back** and **Forward** on an open Prime Video, YouTube or Netflix window card. Use an exact YouTube video or Netflix watch link to open the provider player directly. Netflix title links open the title page. Play / Pause dispatches only when the remote can verify the watch destination and focus. Back and Forward use the selected Chrome window’s history. If the remote asks you to use Chrome, choose **Focus** and complete the step there. [Prime Video shortcuts](https://www.primevideo.com/help?nodeId=GE4VW9VWJD7FM6DR&tr=nl) · [YouTube shortcuts](https://support.google.com/youtube/answer/7631406?hl=en) · [Netflix shortcuts](https://help.netflix.com/en/node/24855)

The guide combines public provider destinations, added links and an optional [supplemental listings file](../../docs/NATIVE_CATALOG.md). Use **Import listings** to load attributed data. Use YouTube TV’s Live page for the current schedule in your market.

Previously saved ESPN channel selections now open ESPN’s YouTube TV network page. If another saved setup asks for a direct destination, add the provider link in **Guide**, assign it to the affected window and save the setup again.

TV Remote can manage the Chrome windows it opened during its current run. After quitting and reopening TV Remote, close any previous pair before starting the saved setup again.

## iPhone

Open **iPhone** on the Mac and press **Pair iPhone**. On the same local network, allow local network access in the phone app and scan the short-lived Mac invitation. The Mac restores one paired phone from Keychain. **Revoke Pairing** drops its active connection and clears its credential. Use the phone’s Session screen to see the per-slot status and supported controls. **Retry** acts on the selected slot. If that slot still owns a usable native window, Retry focuses it for the provider action.

The protocol uses Bonjour, a one-time 256-bit pairing secret, and authenticated TLS. Pairing rotates the invitation into a separate Keychain credential. Mac availability, permission denial and disconnected last-known state appear in the companion. The same state drives the compact and wide layouts.

## Local builds and install

From the repository root, use the Mac build script with full Xcode selected.

```sh
scripts/build-native-mac.sh --install
```

The script installs TV Remote in your user Applications folder. For repeated local builds, set `TV_REMOTE_MAC_SIGN_IDENTITY` to the same Apple Development signing identity each time so macOS can recognize updates. Changing from an ad hoc signature to a development signature requires a new permission grant.

Use XcodeGen and the existing Xcode signing team to build and run on a provisioned phone.

```sh
xcodegen generate --spec apps/native/project.yml
open apps/native/TVRemote.xcodeproj
```

Choose the **TVRemotePhone** scheme and the connected Duo, set **Signing & Capabilities → Team** to the existing development team, and Run. Accept the current Xcode license and finish first-launch setup if Xcode requires it. A direct Swift build of the simulator bundle is available through `scripts/build-native-phone.sh simulator`. The `device` variant links the arm64 app without provisioning and cannot be installed as-is. The shared Swift tests are available through `swift test --package-path apps/native` with full Xcode selected.

## Physical review

Start with both playback windows closed and the legacy extension disabled in Chrome. Choose two accessible provider destinations, press **Start**, and compare the two reported bounds with the chosen layout. Try a YouTube watch link and a Netflix title or watch link as a mixed pair. Complete any provider prompt in Chrome. Use **Play / Pause** on a supported active window and confirm the result while its sibling keeps its position and audio choice. Try **Back** and **Forward** when the window has browser history. Close one window and use **Retry** for that slot. To check placement changes, choose another layout and apply it to the open pair. [Owner-operated playback review](../../docs/DEVELOPMENT.md#owner-operated-provider-review)

On Duo, pair on the same network and select a program. Change between the available compact and expanded layout states and verify the selection and session remain visible. Close one playback window and retry that slot from Duo. Check the other window’s placement, playback and audio stayed as you left them. Quit and reopen either app and check that it reads the surviving session without sending Start.
