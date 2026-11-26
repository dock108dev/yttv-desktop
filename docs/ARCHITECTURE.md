# Architecture

Chrome hosts the signed-in provider windows. The native SwiftUI Mac app owns its window launches, placement, saved setups and layouts, combines the guide sources and serves its active session to the iPhone. The separate Chrome extension uses its own Manifest V3 worker for the React remote and isolated page drawer. Video, sign-in and account controls stay in the provider’s Chrome windows. The fixture preview uses illustrative data.

## Native apps

`TVRemoteCore` contains the Swift guide, layout and remote protocol values. `TVRemoteCatalog` reconciles provider destinations and attributed supplemental listings. `TVRemoteMac` owns persistence and serializes commands from the Mac and paired phone. `TVRemoteNetworking` provides Bonjour discovery and paired TLS transport. `TVRemotePhone` renders one adaptive guide and session across compact and wide layouts.

Native Start uses two independently selected destinations from YouTube TV, Prime Video, YouTube or Netflix. The Mac sends Chrome a unique local preparation URL for each new window. It identifies and places the matching top-level window through macOS Accessibility before the local page redirects to the selected provider. Ownership is held in memory while the Mac app runs. Focus uses the owned window, and Retry can reopen a closed slot. The provider page handles playback and audio. [Native setup](../apps/native/README.md) · [Link sources](NATIVE_CATALOG.md)

Mac layouts can stack or split the pair in a chosen display area or store an independent rectangle and display for each window. Existing layouts without an arrangement decode as stacked. The Mac resolves saved fractions against display bounds and usable work areas and reads back the resulting Chrome window bounds. **Arrange Active Windows** acts on the currently owned pair.

## Agreed delivery requirements

The agreed goal is one reusable remote, one ordered mixed-service queue and one to four native player windows arranged in a selected screen area, using YouTube TV, regular YouTube, Prime Video and Netflix, including repeated services. Arranged native windows are the accepted surface; a single containing playback window is not required. The screen/area is independent of the remote's position.

The delivery must support deliberate enqueue, manual Play next, explicit replacement when full, safe existing-player connection, supported playback/audio controls, saved placement and recovery. Native sign-in, profile, episode, purchase and entitlement decisions remain with the owner. Queue items do not consume capacity; active, pending and uncertain windows do. Restart and queue edits must not launch playback, and focus, placement and recovery must preserve audio. No silent eviction or automatic advancement is required.

Completion requires supported main-content identity/readiness, controls and readback, safe title-to-episode association where needed, queue consumption, Connect and replacement in both directions for each service, plus mixed lifecycle verification and owner-operated ordinary-use review. Ended classification must distinguish main content from ads and live content; it does not authorize automatic advancement. A confirmation may resolve intended association only when observable identity supports it; confirmation cannot manufacture missing player authority.

The existing YouTube TV experience is the owner-reported working baseline. Preserve its guide, remote, settings, Return and layout behavior rather than restarting a standalone acceptance campaign. The current Prime/Netflix attention-only behavior below does **not** meet the full four-service goal. If required capabilities cannot be supported within the security boundaries, an explicit owner scope decision is necessary; native fallback alone does not establish completion.

### Optional backlog

Automatic queue advancement, a universal catalog, broader regional and alternate URL forms, and literal single-window composition remain optional for the Chrome remote. The separate native workflow covers the mixed two-slot case.

## Module ownership

| Responsibility | Authoritative module | Callers |
| --- | --- | --- |
| Ordinary URL/content validation and shared contracts | `packages/core/src/index.ts`, `media.ts` | Adapters, storage, queue and worker |
| Native DOM identity, guide eligibility and player controls | Service adapter packages | Content bridges and worker |
| Capacity and audio transfer | `packages/quadbox/src/policy.ts`, `index.ts` | Worker, geometry, validation and UI |
| Layout planning | `packages/quadbox/src/geometry.ts` | Workspace, remote and monitor drawing |
| Preferences, history and layout sanitation | `packages/storage/src/index.ts` | Worker IPC and fixture preview |
| Mixed queue persistence | `packages/storage/src/media-queue.ts` | Mixed workspace |
| Pure queue edits, claims and consumption | `packages/quadbox/src/queue.ts` | Mixed workspace and preview |
| Browser identities, mutations and cancellation | `apps/chrome-extension/src/background.ts` | Extension commands and browser events |
| Queue launch and recovery coordination | `apps/chrome-extension/src/mixed-workspace.ts` | Worker |
| Optional-provider content transport | `apps/chrome-extension/src/provider-content.ts` | YouTube, Prime Video and Netflix content entries |
| Optional-provider document/slot connections | `apps/chrome-extension/src/provider-connection.ts` | Service configurations and worker |
| Observation sanitation and retained guide | `apps/chrome-extension/src/observations.ts` | Worker |
| Cached guide presentation | `packages/storage/src/guide-cache.ts` | Worker |
| Temporary native guide discovery | `apps/chrome-extension/src/guide-sync.ts` | Worker |
| Placement, enrollment and Return | `apps/chrome-extension/src/workspace.ts` | Worker |
| Bounded automatic player discovery/connection | `apps/chrome-extension/src/auto-connect.ts` | Worker; identity validation and serialized mutations remain in the worker |
| New-window preparation identity | `apps/chrome-extension/src/player-window.ts`, `packages/core/src/player-start.ts` | Worker and mixed workspace; storage validates the saved URL shape |
| Durable recovery and stored bounds | `apps/chrome-extension/src/recovery.ts` | Worker and workspace |
| Static diagnostic counters and log sanitation | `apps/chrome-extension/src/diagnostics.ts` | Worker and lifecycle |
| Monitor drawing and coordinate preparation | `area-picker-session.ts`, `area-picker.ts`, `area-selection.ts` in the Chrome app | Worker and drawing window |
| UI rendering and snapshot subscription | `packages/ui/src`, Chrome `remote.tsx` | Drawer, panel, remote and fixture preview |
| Manifest permissions and bundled entries | `scripts/permission-audit.mjs`, `scripts/build.mjs` | Build and CI |

## Browser authority and audio

The worker serializes managed operations. Ownership binds tab/window identity; native controls also bind document/player identity before dispatch and after readback. Navigation, source replacement, removal and explicit controls cancel obsolete startup or recovery work. Unknown identities never acquire authority through a cached listing or a saved layout.

Quadbox's four-total limit includes owned tabs and pending or uncertain creation. Account concurrency is independent. Focus and geometry never enable audio. New and replaced players are muted before navigation. Explicit audio enable mutes all managed players before enabling the selected one, requires readback, and attempts compensation on failure. Volume changes preserve mute. Native controls remain the fallback when a provider cannot establish capability.

YouTube TV startup uses a fresh native listing and makes at most one native Play request after readiness and channel identity match. The muted Live helper scans the native guide's scrolling viewport within its existing deadline. Cold startup uses a fresh ordinary watch link when available. When the provider exposes a labeled Watch control with a placeholder link, the prepared player opens Live, scrolls to the exact current channel, and invokes its unique enabled native control once. The worker requires the matching watch document and channel before requesting Play. Cached names can select a channel for fresh resolution in the muted guide. Only the exact owned helper tab is cleaned up, and ordinary links still require allowlisted routes and fresh channel-bound observations.

## Queue and persistence

Queue edits do not launch playback. A manual launch saves a claim before browser creation, persists ownership before navigation, verifies matching readiness and durably records consumption before requesting Play once. Browser creation runs outside the serialized mutation section; completion re-enters with operation, generation and worker-epoch guards. Distinct tabs and unbound claims count toward capacity, without counting a bound claim twice. There is no automatic queue advancement or restart playback.

Cancellation revokes pending work but retains uncertain resources until exact cleanup or explicit closed-window confirmation. Failed cleanup still consumes capacity. Replacement keeps the selected slot, tab, geometry and legitimate Return lineage. A provider that cannot report native volume cannot safely be replaced out of its slot; close its native window instead.

Preferences use a serialized store. Live edits from both IPC and preview use storage-owned validation and patch merging. Confirmed switches alone update current/previous/recent channel history. Cached guide data contains presentation metadata, never watch targets. Mixed queue records use a separate bounded versioned envelope; unreadable or newer records remain read-only rather than being reset.

Session records and durable local backups recover known ownership and geometry. Recovery observes audio without replaying enable/mute, Play or navigation. The remote automatically connects detected YouTube TV watch players within the four-player limit, with fresh adapter validation and visible overflow/failure recovery. Changed browser IDs cannot inherit historical Return authority. Legacy saved-layout identifiers remain readable, but saved targets and the retired mute-lock field grant no control authority. Browser mutations and storage writes are separate operations, so a failure does not imply complete rollback.

The saved two-show setup keeps the YouTube TV channel ID, ordinary Amazon detail link and saved layout selection. Start uses the worker's serialized ownership and placement paths. Each exact owned window can be placed in its assigned rectangle while its player is still loading. A verified Prime window counts toward capacity and can be focused while native playback remains pending. YouTube TV channel changes and independent player controls remain available. Prime retry focuses a surviving verified window or recreates its assigned slot after confirmed closure. Uncertain ownership uses the normal interrupted-window recovery path. Reopening the remote reads the session and surviving slots without relaunching them.

## Layout and drawing

Geometry, storage, command counts and UI share quadbox's supported one-to-four-show counts. Layouts include Best fit, stacked, side by side, grid, larger-main and custom positions. Custom rectangles are normalized to a selected monitor work area. The additive workspace layout record saves the last monitor, area, mode and custom rectangles separately per show count. Explicit Arrange selects the current count’s setup; legacy global settings remain a fallback. Surviving owned windows can be arranged and their channels changed without designating a new original. Missing custom positions use a labeled Best fit fallback. Fixed layouts require the selected monitor and matching work area.

The monitor drawing page is a temporary extension window, not a screen capture or transparent desktop overlay. Its commands bind the exact owned page/tab/window. Cancel leaves saved intent unchanged; save uses workspace placement with readback and rollback. A valid layout can be saved with no players or a different current count without moving windows. Explicit Arrange applies it later.

Save current positions records connected single-player windows on one monitor as a custom layout without moving them or changing audio. It checks stable tab/window identity, Return fields and bounds twice; changing titles and audio observations do not invalidate placement. Automatic arrangement stays off until explicitly enabled.

With an enrolled workspace or explicit layout, Expand/Restore uses workspace geometry. In Best fit without enrollment, added players use native maximize/restore; the original requires enrollment. Return uses captured original placement or reports a normal-window fallback. Windows shared with unrelated tabs are not silently rearranged.

## Provider integration

Each adapter implements the service/content/capability/observation contracts in `core/media.ts`. URL recognition, identity, readiness and individual controls are separate capabilities. An ordinary URL or visible video alone cannot prove main-content identity, entitlement or audible output.

- **YouTube TV:** native guide and player DOM drive channel navigation and supported controls. Selectors stay in `packages/yttv-adapter`; the content bridge also owns drawer and native-volume notifications.
- **YouTube:** ordinary watch identity and supported controls use `packages/youtube-adapter`. Ads/loading/unknown identity cannot consume queue intent. Live content does not report on-demand completion. DOM assumptions are fixture-tested, not a stable provider API or proof of live playback.
- **Prime Video and Netflix:** URL recognition, optional permissions and native attention-window lifecycles exist. The U.S. Amazon Prime detail route can open, place and focus a dedicated native window without Amazon host access. The worker verifies the exact browser-session tab/window for placement and focus. Sign-in and the Watch action stay in the native Prime window. Main-content/episode identity, readiness, Play/Pause, native mute/volume and completion remain unavailable. Connect refuses adoption, queue items stay pending, and shared audio enable is blocked when mute readback is unknown. Adapters do not guess selectors or inspect private provider state.

Optional providers share top-frame installation, protocol namespaces, sender/nonce checks and rebind invalidation. Pending replies keep their request nonce across rebinding. Worker connections additionally check permission, current URL, browser document, tab/window, player key, monotonic observations and slot generation. Lost access revokes control but retains intent and uncertain capacity. See [usage](../START_HERE.md#regular-youtube) for accepted link forms and [security](SECURITY.md#optional-access) for exact permissions.

## Structural constraints

Keep the worker's original-player identity, volume epochs, first-start cancellation and browser callbacks under one serialized coordinator. Further extraction needs explicit state/port interfaces; independently stateful handlers or shared writable maps would hide cancellation and commit ordering. Pure sanitation, geometry, provider transport and queue policy belong in their existing modules.

The shared UI keeps surface selection, keyboard dispatch and focus-sensitive controls together; snapshot subscription and shortcut drafts have separate owners. UI tests share a controlled DOM lifecycle. The stylesheet is an ordered cascade with later responsive overrides used by both drawer and preview; component extraction must preserve that order and scope.

The Safari and event-resolver workspaces are non-executable placeholders. The Chrome extension’s adapters handle its provider-specific controls. The standalone Mac app uses native window management and ordinary provider links.
