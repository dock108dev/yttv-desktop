# Using the legacy Chrome extension

For a two-window setup managed by the standalone Mac app, see the [Mac quickstart](apps/native/README.md#mac).

Install or update the extension as described in [development](docs/DEVELOPMENT.md). Click the extension toolbar icon. Existing YouTube TV players connect automatically when the remote opens or detects a newly loaded player. With no players open, use **Pick a channel** for a specific channel or **New show** for the default channel.

## Windows and placement

**New show** opens a new player and starts your last channel when available, otherwise the first available live channel. With no player open, it first loads YouTube TV's Live page to find a channel. If sign-in is needed, finish it in that window and press **New show** again. Further presses add shows up to four.

**Pick a channel** opens a searchable channel/program picker. A short-lived, muted Live tab loads listings outside the managed player slots, including channels below the initial viewport. With no players open, select a current channel. The remote uses the current watch link when YouTube TV supplies one. It can also open Live in the new window and use the matching native Watch control. Use **Reload channels** if listings are missing. **Add current content** can duplicate an owned player's current watch page. Playback position may differ. Existing windows can still be chosen or connected.

The limit is four total managed players, including the original and pending creation. Account concurrency is separate. Each card offers Play/Pause, audio, volume, Change channel, Focus, Expand/Restore and Remove (Return for the original).

**Set TV area** and **Save current positions** are directly below the main controls. **Settings & layout** contains Start, automatic/manual placement and Connection. Add enrolls the original into a saved area when needed. Manual placement stays manual until automatic arrangement is selected. Return restores supported original placement; if its former parent is closed, a normal-window fallback is reported. Remove closes an added player only.

Known windows recover after remote reopen or extension Reload. Open players without surviving ownership records appear in the visible **existing players found** list. Up to four players connect automatically. If more than four are detected, close extras or use **Connect** beside the players you want; the remote does not choose an arbitrary subset. Failed detection or connection shows **Retry detection**. The header distinguishes connected players from detected players waiting to connect. Chrome may request reconnect access; the worker can then refresh a stale extension adapter without reloading the page. Connecting does not move, navigate or change audio. A restored tab with a different ID cannot inherit a historical original Return position.

## Arrange one to four shows

Already placed your players manually? Once automatic connection finishes, press **Save current positions**. Allow monitor access if Chrome asks. This saves the current sizes and positions without moving, focusing or changing sound. All connected players must be separate normal windows fully on one monitor. **Arrange shows** later restores these positions; automatic arrangement stays off.

To choose a different area, press **Set TV area**. You can plan positions before connecting or opening shows:

1. Choose **1–4 shows** and a layout: Best fit, Stacked, Side by side, Grid, a larger show on one side, or **Place each show myself**.
2. Press **Choose monitor** and select the screen you want.
3. Press **Draw on monitor**. A full-size drawing window opens on that screen. Draw one TV area for a preset, or one box for each show in a custom layout. You can fine-tune the numbers and copy the coordinates there. Use **Move controls to bottom/top** when the panel covers the place you want to draw; it fades during a drag. This is a monitor-sized canvas rather than a see-through desktop overlay.
4. Press **Save layout**. Use **New show**, **Pick a channel** or Connect to fill any remaining show slots. Changing the show count in setup plans the layout; it does not create extra players. A saved plan remains available when no shows are open. Saving a plan for a different show count leaves the current windows in place. Saving during first-show startup waits for you to arrange after startup finishes.

For two windows on the upper right of a monitor, choose **2 shows** and **Stacked**. After choosing the monitor, open **Use small preview instead**, press **Use whole screen** to load its coordinates, then open **Fine-tune position**. Move the left edge halfway across, halve the width, and enter the height you want. Leave the top at the monitor's work-area edge. The fields use Chrome's logical desktop coordinates. If you are measuring the bottom edge from the full screen's top, subtract any menu-bar inset from that distance to get the height. Press **Save layout**. Show 1 goes above show 2.

The last monitor, TV area, layout style and custom positions are remembered separately for one, two, three and four shows, including after reopening the remote or restarting Chrome. Counts without custom positions use Best fit until you draw them.

Press **Arrange shows** to apply the last saved setup for the current number of connected shows directly, even if the original window has closed. With three connected shows, this restores the three-show setup without reopening the editor. Older saved areas remain a fallback for counts that have not been saved separately. **Channel** changes a show without moving it to another slot; the replacement starts muted. The original player is show 1. With an enrolled workspace or an explicit saved layout, Expand fills the saved TV area (the bounding area of your custom positions); Restore returns the windows to their prior positions. With Best fit and no enrolled workspace, an added player's Expand/Restore uses native maximize/restore, while the original asks you to start the workspace first. A second player sharing a window with unrelated tabs needs its own Chrome window before arranging.

## Start a saved two-show setup

With both player windows closed, open **Two-show session** in the TV Remote. Use **Choose channel** to select the YouTube TV feed for show 1. Paste a plain Amazon Prime Video detail link for show 2, select the existing two-show layout under **Saved layout**, and press **Start**. In a stacked layout, show 1 is above show 2. The remote remembers the channel, link and layout for next time.

The remote places each owned window in its assigned rectangle as it opens. YouTube TV gets a native Play request once the selected channel is ready. The Prime window counts toward the four-show limit while it waits for you. Use **Focus Prime Video**, finish sign-in there if prompted, and select **Watch** or **Watch Live**. Prime playback and any audio changes are yours to make in the native window.

Use **Focus Prime Video** while the verified Prime window is open. If Prime closes while YouTube TV remains open, **Retry Prime Video** opens only show 2 once closure is confirmed. **Retry YouTube TV** restores show 1 if Prime survives. The other show keeps its position and audio. If the remote reports an uncertain opening, follow the interrupted-window instructions before retrying. Close and reopen the remote to get back to the same setup and its surviving windows.

## Manual video queue

Open **Videos & services → Add video** in the remote. Choose a YouTube TV channel from the loaded guide, or save a supported plain YouTube, Prime Video or Netflix link. Saving and editing the queue does not launch anything or change sound. Enabled regular YouTube can play supported watch links. Prime Video and Netflix open muted native attention windows and retain their queue items; their remote playback controls are unavailable.

Use **Play next in** to select an empty slot or explicitly replace a named slot. Replacements reuse the same player window and start muted, retaining the volume choice. An item leaves the queue only after a matching native player is ready and consumption is saved; readiness does not prove playback. If native Play is refused, use the player's controls. There is no automatic advancement.

Use Up/Down, Edit or Remove for waiting items. Cancel launch first to edit a launching item. Removing a launching item revokes its work; an unresolved opening may retain the item until cleanup or confirmation. Retry revalidates the target and reuses the surviving resource. Focus slot brings up native controls without enabling audio.

After an interruption, inspect the named player and retry explicitly. If an opening may have left an unknown window, close it yourself before choosing **I closed the interrupted window**. Known open resources cannot be released by that button. Failed cleanup still counts toward four players. Closing the remote does not cancel playback or worker operations.

A save error never authorizes launch or consumption. **Retry storage** retries a failed read/migration. Damaged or newer-format records remain preserved and read-only; do not clear storage or reinstall as a shortcut. The fixture preview demonstrates queue editing only and cannot play video.

## Playback and audio

New windows start muted; creating one preserves existing windows' audio and volume. Explicit **Channel** replacement mutes the selected player and its tab before navigation; it retains the volume choice for recovery on the replacement player and leaves other players' audio alone. Use **Enable audio** when you want sound from that replacement. Startup waits up to 15 seconds for a ready player and requests its unique native Play control once. Starting the first show also allows 15 seconds for its Live listings. If the show needs attention, use Play or finish setup in its YouTube TV window. A worker restart cancels waiting startup rather than retrying it.

A new window briefly shows **Preparing your show**, an inert page belonging to the extension. The worker verifies that page and mutes its tab before opening the provider. If an earlier attempt left a blank window, close that window yourself and use **I closed the interrupted window** at the top of the remote before retrying **New show**. Keep any actual player windows open.

Volume changes never unmute. **Enable audio** explicitly transfers audio through mute-all-before-enable-one policy at the selected player's existing volume. Focus, Play/Pause and placement do not transfer audio. Player mute and Chrome tab mute are separate; site mute can be unknown. Readback and advancing clocks do not prove a visible picture or heard sound.

## Guide, Sports and shortcuts

Use Chrome’s extension toolbar icon to open the remote; playback has no floating extension buttons. **Pick a channel** opens channel search in the remote. Native captions, quality, seeking, Library/DVR and account controls remain available.

Sports searches competition, team and program text from native listings. Current/next/upcoming labels describe guide context, not game status. There are no independent live scores. The labeled Fixture Lab is illustrative and cannot Watch/Add.

With focus in the workspace or guide rows, default shortcuts are `w` Watch, `g` Guide, `s` Sports, `q` window controls, `/` search and `p` Previous. Arrows move row focus; Tab reaches controls; Enter activates eligible rows. Editable fields, native controls and browser chords retain their keys. **?** edits bindings; duplicate bindings are rejected, blank disables a binding, and Escape closes the dialog.

## When controls are unavailable

Cached or expired listings cannot authorize navigation. Native controls and Add current content may remain available. **Open native guide for other channels** changes the original view and cannot promise restoration of a paused position. A discovery tab moved or navigated elsewhere is left alone.

Connection can request optional, narrowly scoped reconnect access. Without it, use native controls or a normal page refresh. Do not clear extension storage or reinstall to recover metadata. See [troubleshooting](docs/ERROR_HANDLING.md).

## Regular YouTube

Choose **Enable YouTube** in the remote to grant `www.youtube.com` and scripting access. Add an ordinary `https://www.youtube.com/watch?v=VIDEO_ID` or `https://youtu.be/VIDEO_ID` link, then choose **Play next** and a destination slot. Short links normalize locally without contacting `youtu.be`. Existing eligible native tabs appear as **Connect** choices after enabling access. Connect observes their existing playback and audio; it does not move or restart them. Use Connect again after a changed video/player or restored permission.

YouTube shares the four-player limit, queue receipts, replacement slots and placement controls with YouTube TV. New and replaced players are browser-muted before navigation. Play/Pause requires an available native button and matching readback. Mute and volume require a current player; changing volume preserves mute. **Enable audio** requires every managed player's mute readback. **Native player** focuses the existing tab if remote controls are unavailable.

Ads, buffering and unknown identity do not consume queued intent. Live watch content stays manually controlled and never reports on-demand completion. Advancement is always manual. Shorts, playlists, live-path links, embeds, music/mobile domains and paid catalogs are not supported entry paths. Prime Video and Netflix limitations are described below.

If access is denied or removed, queued links and uncertain windows remain counted. Enable access and explicitly retry or Connect; nothing reopens automatically. Local fixtures do not establish visible playback, heard audio, account entitlement or actual mixed concurrency.

## Prime Video windows

For a stacked pair with YouTube TV, use [the saved two-show setup](#start-a-saved-two-show-setup). To open Prime separately, choose **Prime Video** in **Videos & services → Add video** and paste a plain `https://www.amazon.com/gp/video/detail/TITLE_ID` link. Press **Add to queue**, choose an empty slot under **Play next in**, then press **Open Prime Video**. Amazon links open without granting the extension access to amazon.com.

For a plain `https://www.primevideo.com/detail/TITLE_ID` link, choose **Enable Prime Video** before selecting **Play next**. The window uses one of the four shared slots. Both link types open browser-muted and keep their items pending in the queue. Use **Focus slot** to finish sign-in or choose **Watch** in Prime Video. To hear Prime Video, unmute its tab in Chrome and adjust sound in the native player.

This build cannot verify Prime main-content identity, readiness, Play/Pause, native mute/volume or completion. It never treats a visible video, trailer, title ID or arbitrary episode as the queued main content. **Connect** explains this limitation without adopting a player. No confirmation button can override missing evidence. Native sound remains user-operated; the remote refuses shared audio enable while Prime native mute cannot be verified.

Queue replacement into Prime reuses the selected tab and preserves its Return lineage. For queue replacement out of Prime, close the native window before reusing that slot because the remote cannot reliably read its native volume. The two-show setup provides a focus action for a surviving Prime window. Cancellation retains any resource whose cleanup fails. **Arrange shows** moves the Amazon window while preserving its audio settings. Placement that requires moving an original tab between windows still depends on player continuity readback. Nothing advances automatically.

## Netflix — attention support only

Choose **Enable Netflix** to request only `www.netflix.com` and scripting access. Add `https://www.netflix.com/title/DIGITS` or `https://www.netflix.com/watch/DIGITS` (1–20 digits), then choose **Play next** and a slot. The existing parser removes `trackId` decoration and rejects other parameters/routes. A title is not an episode; a watch link is not proof of ready main content.

The page opens browser-muted and counts toward the shared four-window limit. Its queue item stays pending. **Focus slot** or **Native player** lets you finish profile, sign-in, episode, maturity and account decisions yourself. The remote shows general attention; it cannot distinguish these prompts reliably. Play/Pause, native mute/volume and ended detection remain unknown. Connect explains the missing identity evidence without adopting or changing your player. Shared Enable audio is blocked while Netflix or Prime state is unknown.

Replacement into Netflix reuses the selected tab. Replacement out and Retry are refused before mutation because native volume cannot be preserved reliably; close the native window before reusing its slot. Focus and recovery do not navigate, play, consume intent or change sound. Permission denial/revocation retains intent and counted resources. See [provider boundaries](docs/ARCHITECTURE.md#provider-integration) for the implementation limits.

The remote opens at 380 × 600 pixels. The main view shows connected player controls, New show and layout actions. Videos & services and Settings & layout stay collapsed until opened. Interrupted openings appear above player selection; unconnected native windows do not count as connected controls.
