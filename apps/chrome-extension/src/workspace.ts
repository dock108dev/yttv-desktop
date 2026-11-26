import { CURRENT_MANAGED_FEED_LIMIT, isManagedFeedCount } from '../../../packages/quadbox/src/policy';
import { sanitizeWorkspaceLayout, WORKSPACE_LAYOUT_KEY } from '../../../packages/storage/src/index';
import type { NativeViewingLayout } from '../../../packages/storage/src/viewing-session';
import { recoveredSession, saveWorkspaceSession } from './recovery';
import { areaIntent, boundingArea, normalizeSlots, contains, planLayout, readIntent, resolveArea, validRect, MIN_PLAYER, type LayoutMode, type AreaIntent, type Rect } from '../../../packages/quadbox/src/geometry';
import type { ActionResult } from '../../../packages/ui/src/types';
import type { FailureCode } from './diagnostics';
import { isPlayerStart } from './player-window';
export const AREA_KEY = 'yttv-desktop.tv-area.v1';
const RETURN_KEY = 'yttv-desktop.main-return.v1';
const EXPANDED_KEY = 'yttv-desktop.expanded-bounds.v1';
const PLACEMENT_KEY = 'yttv-desktop.placement.v1';
const REMOTE_KEY = 'yttv-desktop.remote.v1';
interface Player { id: string; tabId: number; windowId: number }
interface Origin { tabId: number; windowId: number; index: number; pinned: boolean; bounds: Rect; dedicatedWindowId?: number }
type SavedPlan = { ok: true; bounds: Rect[]; area: Rect; displayId?: string } | { ok: false; code: string; reason: string };
const success = (message: string): ActionResult => ({ ok: true, message });
const failure = (code: string, reason: string): ActionResult => ({ ok: false, code, reason });
function bounds(w: chrome.windows.Window): Rect {
  const r = { left: w.left!, top: w.top!, width: w.width!, height: w.height! };
  if (!validRect(r)) throw new Error('Window bounds unavailable'); return r;
}
/** Geometry has no audio/navigation port. Callers serialize mutations with feed lifecycle. */
export function createWorkspace(
  api: typeof chrome,
  players: () => Promise<Player[]>,
  report: (code: FailureCode) => void = () => {},
  placementMatches: (player: Player, tab: chrome.tabs.Tab) => boolean = () => true,
) {
  let available = true;
  let layout = sanitizeWorkspaceLayout(null);
  let fallback: { intent: AreaIntent | null; mode: LayoutMode } = { intent: null, mode: 'auto' };
  let intent: AreaIntent | null = null, origin: Origin | undefined, remoteId: number | undefined;
  let notice = 'Choose This screen or a monitor, then Start TV workspace.';
  let actual: { id: string; bounds: Rect }[] = [];
  let placement: { player: Player; rect: Rect }[] = [];
  let expanded: { players: Player[]; bounds: Rect[] } | undefined;
  let remoteQueue: Promise<unknown> = Promise.resolve();
  const ready = (async () => {
    intent = readIntent((await api.storage.local.get(AREA_KEY))[AREA_KEY]);
    layout = sanitizeWorkspaceLayout((await api.storage.local.get(WORKSPACE_LAYOUT_KEY))[WORKSPACE_LAYOUT_KEY]);
    fallback = { intent, mode: layout.mode };
    const session = await recoveredSession(api, [RETURN_KEY, REMOTE_KEY, EXPANDED_KEY, PLACEMENT_KEY]);
    const raw = session[RETURN_KEY] as Origin;
    if (raw && Number.isInteger(raw.tabId) && Number.isInteger(raw.windowId) && Number.isInteger(raw.index) && raw.index >= 0 && typeof raw.pinned === 'boolean' && validRect(raw.bounds) && (raw.dedicatedWindowId === undefined || Number.isInteger(raw.dedicatedWindowId))) {
      origin = { tabId: raw.tabId, windowId: raw.windowId, index: raw.index, pinned: raw.pinned, bounds: { ...raw.bounds }, dedicatedWindowId: raw.dedicatedWindowId };
    }
    const saved = session[EXPANDED_KEY] as typeof expanded;
    if (saved && Array.isArray(saved.players) && Array.isArray(saved.bounds) && saved.players.length <= CURRENT_MANAGED_FEED_LIMIT && saved.players.length === saved.bounds.length && saved.bounds.every(validRect) && saved.players.every((p: Player) => typeof p.id === 'string' && p.id.length <= 200 && Number.isInteger(p.tabId) && Number.isInteger(p.windowId)))
      expanded = { players: saved.players.map((p: Player) => ({ id: p.id, tabId: p.tabId, windowId: p.windowId })), bounds: saved.bounds.map((r: Rect) => ({ left: r.left, top: r.top, width: r.width, height: r.height })) };
    const placed = session[PLACEMENT_KEY];
    if (Array.isArray(placed) && placed.length <= CURRENT_MANAGED_FEED_LIMIT && placed.every(r => validRect(r?.rect) && typeof r?.player?.id === 'string' && r.player.id.length <= 200 && Number.isInteger(r.player.tabId) && Number.isInteger(r.player.windowId)))
      placement = placed.map(r => ({ player: { id: r.player.id, tabId: r.player.tabId, windowId: r.player.windowId }, rect: { left: r.rect.left, top: r.rect.top, width: r.rect.width, height: r.rect.height } }));
    if (Number.isInteger(session[REMOTE_KEY])) remoteId = session[REMOTE_KEY] as number;
  })().catch(() => { available = false; notice = 'Workspace storage unavailable; prior records preserved. Use native controls.'; });
  const saveExpanded = () => saveWorkspaceSession(api, { [EXPANDED_KEY]: expanded ?? null });
  const saveOrigin = () => saveWorkspaceSession(api, { [RETURN_KEY]: origin ?? null });
  function verifyPlacement(p: Player, tab: chrome.tabs.Tab) {
    if (!placementMatches(p, tab)) throw new Error('Player window changed. Use native positioning.');
  }
  async function dedicated(p: Player) {
    const tab = await api.tabs.get(p.tabId);
    if (tab.windowId !== p.windowId) throw new Error('Player moved; reconnect explicitly before arranging.');
    const tabs = await api.tabs.query({ windowId: p.windowId });
    if (tabs.length !== 1 || tabs[0].id !== p.tabId) throw new Error(p.id === 'main' ? 'Original player shares an owner window. Use Start TV workspace.' : 'Player shares a window with other tabs. Move it to its own Chrome window before arranging, or use native positioning.');
    if (p.id === 'main' && (origin?.tabId !== p.tabId || origin.dedicatedWindowId !== p.windowId)) throw new Error('Original player is not enrolled. Use Start TV workspace.');
    verifyPlacement(p, tab);
  }
  async function currentArea(mode = layout.mode, selectedIntent = intent, strictMonitor = mode !== 'auto'): Promise<Rect | null> {
    if (!selectedIntent) { notice = 'Choose a TV area first.'; return null; }
    if (mode !== 'auto' && !selectedIntent.displayId) { notice = 'Choose monitor and confirm your TV rectangle for this layout. Native positioning remains available.'; return null; }
    if (selectedIntent.displayId) {
      let displays: chrome.system.display.DisplayUnitInfo[] = [];
      try { if (await api.permissions.contains({ permissions: ['system.display'] })) displays = await api.system.display.getInfo(); } catch { /* fallback below */ }
      const display = displays.find(d => d.id === selectedIntent!.displayId);
      if (!display || !validRect(display.workArea)) {
        if (strictMonitor) { notice = 'Saved monitor or monitor access unavailable. Choose monitor and reselect the TV area; players remain unchanged. Use native positioning meanwhile.'; return null; }
        const fallback = displays.find(d => validRect(d.workArea));
        if (fallback) { notice = 'Selected monitor disconnected. Recovered placement on an available monitor; choose and Apply a new TV area.'; return resolveArea(selectedIntent, fallback.workArea); }
        notice = 'Selected monitor is unavailable. Choose This screen to recover placement; players remain unchanged.';
        return null;
      }
      if (strictMonitor && (['left', 'top', 'width', 'height'] as const).some(k => display.workArea[k] !== selectedIntent!.workArea[k])) { notice = 'Saved monitor work area changed. Reselect and confirm the TV area before arranging; players remain unchanged.'; return null; }
      return resolveArea(selectedIntent, display.workArea);
    }
    return resolveArea(selectedIntent);
  }
  async function focusRemote() {
    if (!remoteId) return;
    try {
      const tabs = await api.tabs.query({ windowId: remoteId });
      if (tabs.length === 1 && tabs[0].url === api.runtime.getURL('remote.html')) await api.windows.update(remoteId, { focused: true });
    } catch { /* Closing the remote never recreates it. */ }
  }
  async function apply(rows: Player[], targets: Rect[], checkSavedPlan?: () => Promise<boolean>) {
    const previous: { player: Player; rect: Rect; state?: chrome.windows.Window['state'] }[] = [];
    const attempted: typeof previous = [];
    const priorActual = actual;
    let keepRemote = false;
    try { if (remoteId) keepRemote = (await api.windows.get(remoteId)).focused === true; } catch { /* closed remote */ }
    try {
      for (const p of rows) { await dedicated(p); const w = await api.windows.get(p.windowId); previous.push({ player: p, rect: bounds(w), state: w.state }); }
      actual = [];
      for (let i = 0; i < rows.length; i++) {
        const p = rows[i]; await dedicated(p);
        attempted.push(previous[i]);
        await api.windows.update(p.windowId, { state: 'normal' });
        await dedicated(p);
        await api.windows.update(p.windowId, targets[i]);
        const rect = bounds(await api.windows.get(p.windowId)); await dedicated(p);
        actual.push({ id: p.id, bounds: rect });
        if (!contains(targets[i], rect, 2) || !contains(rect, targets[i], 2) || rect.width < MIN_PLAYER.width || rect.height < MIN_PLAYER.height) throw new Error('OS clamped player bounds. Enlarge the TV area or use fewer feeds.');
      }
      if (checkSavedPlan ? !await checkSavedPlan() : layout.mode !== 'auto' && !await currentArea()) throw new Error('Saved monitor or work area changed during placement. Reselect the TV area.');
      const nextPlacement = rows.map((player, i) => ({ player: { id: player.id, tabId: player.tabId, windowId: player.windowId }, rect: { ...actual[i].bounds } }));
      if (checkSavedPlan) {
        const otherPlayers = await players();
        nextPlacement.push(...placement.filter(old => otherPlayers.some(player => player.id === old.player.id && player.tabId === old.player.tabId && player.windowId === old.player.windowId)
          && !rows.some(row => row.id === old.player.id || row.tabId === old.player.tabId)));
        actual = [...priorActual.filter(old => !rows.some(row => row.id === old.id)), ...actual];
      }
      await saveWorkspaceSession(api, { [PLACEMENT_KEY]: nextPlacement });
      placement = nextPlacement;
      return success('Actual player bounds checked. Playback and audio choices preserved.');
    } catch (error) {
      const failures: string[] = [];
      for (const old of attempted) try {
        await dedicated(old.player); await api.windows.update(old.player.windowId, { state: 'normal' }); await api.windows.update(old.player.windowId, old.rect);
        if (old.state === 'maximized' || old.state === 'fullscreen') await api.windows.update(old.player.windowId, { state: old.state });
        const restored = bounds(await api.windows.get(old.player.windowId));
        if (old.state === 'normal' && (!contains(old.rect, restored, 2) || !contains(restored, old.rect, 2))) failures.push(old.player.id);
      } catch { failures.push(old.player.id); }
      actual = checkSavedPlan ? priorActual : []; notice = `${error instanceof Error ? error.message : 'Arrangement failed.'}${failures.length ? ` Restoration incomplete for ${failures.join(', ')}; use native positioning.` : ' Previous bounds restored.'}`;
      return failure('LAYOUT_UNAVAILABLE', notice);
    } finally {
      // Chrome can focus a player during state/bounds changes. Preserve an initiating remote.
      if (keepRemote) await focusRemote();
    }
  }
  function activateSavedLayout(count: number) {
    const saved = layout.savedLayouts?.[count] ?? fallback;
    if (saved.intent) { intent = { ...saved.intent, autoArrange: intent?.autoArrange ?? saved.intent.autoArrange }; layout = { ...layout, mode: saved.mode }; }
  }
  async function arrange() {
    await ready; if (!available) return failure('STORAGE_UNAVAILABLE', 'Workspace records unavailable; preserved for recovery. Use native controls.');
    const rows = await players(); activateSavedLayout(rows.length);
    const area = await currentArea(); if (!area) return failure('AREA_UNAVAILABLE', notice);
    if (!rows.length) { notice = 'No managed players remain. Choose an existing player in the remote to start a new workspace.'; return failure('PLAYERS_UNAVAILABLE', notice); }
    const plan = planLayout(area, rows.length, 8, layout.mode, layout.customLayouts?.[rows.length]);
    if (!plan.ok) { notice = plan.reason; return failure('AREA_TOO_SMALL', notice); }
    const result = await apply(rows, plan.bounds);
    if (result.ok && expanded) { expanded = undefined; await saveExpanded(); }
    notice = result.reason ?? `${notice.includes('disconnected') ? notice + ' ' : ''}${plan.description}. ${result.message}`; return result;
  }
  async function validateLayout(count: number) {
    await ready; if (!available) return failure('STORAGE_UNAVAILABLE', notice);
    const saved = layout.savedLayouts?.[count] ?? fallback, mode = saved.mode;
    const area = await currentArea(mode, saved.intent); if (!area) return failure('AREA_UNAVAILABLE', notice);
    const plan = planLayout(area, count, 8, mode, layout.customLayouts?.[count]);
    return plan.ok ? success('Saved area and layout ready.') : failure('AREA_TOO_SMALL', plan.reason);
  }
  async function savedPlan(count: number, nativeLayout?: NativeViewingLayout): Promise<SavedPlan> {
    if (nativeLayout) {
      const regions = 'slots' in nativeLayout ? nativeLayout.slots : [nativeLayout];
      const displays = await displayGeometry();
      const rectangles: Rect[] = [];
      // Imported pixel bounds can land a fraction of a point off their original integer edge.
      const snapEdge = (value: number) => Math.abs(value - Math.round(value)) <= 1e-8 ? Math.round(value) : value;
      for (const region of regions) {
        const matching = displays.filter(row => row.id === region.displayId);
        if (matching.length !== 1) return { ok: false, code: 'AREA_UNAVAILABLE', reason: 'The selected monitor or display permission is unavailable. Reconnect the monitor or choose another layout.' };
        const { bounds: frame, workArea } = matching[0];
        const left = Math.ceil(Math.max(workArea.left, frame.left, snapEdge(frame.left + region.x * frame.width)));
        const top = Math.ceil(Math.max(workArea.top, frame.top, snapEdge(frame.top + region.y * frame.height)));
        const right = Math.floor(Math.min(workArea.left + workArea.width, frame.left + frame.width, snapEdge(frame.left + (region.x + region.width) * frame.width)));
        const bottom = Math.floor(Math.min(workArea.top + workArea.height, frame.top + frame.height, snapEdge(frame.top + (region.y + region.height) * frame.height)));
        rectangles.push({ left, top, width: right - left, height: bottom - top });
      }
      if ('slots' in nativeLayout) {
        if (rectangles.length !== count) return { ok: false, code: 'LAYOUT_UNAVAILABLE', reason: 'Choose one saved position for each window.' };
        if (rectangles.some(rect => !validRect(rect) || rect.width < MIN_PLAYER.width || rect.height < MIN_PLAYER.height)) {
          return { ok: false, code: 'AREA_TOO_SMALL', reason: 'A saved window is too small on its display. Make that position larger or choose another layout.' };
        }
        const [first, second] = nativeLayout.slots;
        return { ok: true, bounds: rectangles, area: boundingArea(rectangles), ...(first.displayId === second.displayId ? { displayId: first.displayId } : {}) };
      }
      const area = rectangles[0];
      const plan = planLayout(area, count, 8, nativeLayout.mode ?? 'top-bottom');
      return plan.ok ? { ok: true, bounds: plan.bounds, area, displayId: nativeLayout.displayId } : { ok: false, code: 'AREA_TOO_SMALL', reason: plan.reason };
    }
    const saved = layout.savedLayouts?.[count];
    if (!available || !saved?.intent) return { ok: false, code: 'LAYOUT_UNAVAILABLE', reason: 'Save a layout for two shows in Set TV area first.' };
    const area = await currentArea(saved.mode, saved.intent, true);
    if (!area) return { ok: false, code: 'AREA_UNAVAILABLE', reason: notice };
    const plan = planLayout(area, count, 8, saved.mode, layout.customLayouts?.[count]);
    return plan.ok ? { ok: true, bounds: plan.bounds, area, displayId: saved.intent.displayId } : { ok: false, code: 'AREA_TOO_SMALL', reason: plan.reason };
  }
  async function displayGeometry() {
    try {
      if (await api.permissions.contains({ permissions: ['system.display'] })) {
        return (await api.system.display.getInfo()).filter(d => validRect(d.bounds) && validRect(d.workArea))
          .map(({ id, name, bounds, workArea }) => ({ id, name, bounds, workArea }));
      }
    } catch { /* The existing extension has an explicit display setup flow. */ }
    return [];
  }
  async function planStillMatches(expected: Rect[], count: number, nativeLayout?: NativeViewingLayout) {
    const latest = await savedPlan(count, nativeLayout);
    return latest.ok && latest.bounds.length === expected.length &&
      latest.bounds.every((rect, index) => contains(expected[index], rect) && contains(rect, expected[index]));
  }
  async function restore() {
    await ready; if (!available) return failure('STORAGE_UNAVAILABLE', notice);
    if (!expanded) return success('No expanded arrangement to restore.');
    activateSavedLayout(expanded.players.length);
    if (layout.mode !== 'auto' && !await currentArea()) return failure('AREA_UNAVAILABLE', notice);
    const saved = expanded;
    const live = await players();
    const remaining = saved.players.map((p, i) => ({ p, r: saved.bounds[i] })).filter(({ p }) => live.some(x => x.id === p.id && x.tabId === p.tabId && x.windowId === p.windowId));
    const result = await apply(remaining.map(x => x.p), remaining.map(x => x.r));
    if (result.ok) { expanded = undefined; await saveExpanded(); } return result;
  }
  return {
    ready, focusRemote, validateLayout, savedPlan,
    async placeSavedSlot(count: number, order: number, player: Player, nativeLayout?: NativeViewingLayout) {
      const plan = await savedPlan(count, nativeLayout);
      if (!plan.ok) return plan;
      const target = plan.bounds[order];
      if (!target) return failure('LAYOUT_UNAVAILABLE', 'The saved layout has no position for this show.');
      if (player.id === 'main' && !origin) {
        // This worker-created window is already dedicated. Capture its lineage without moving the tab.
        const tab = await api.tabs.get(player.tabId), w = await api.windows.get(player.windowId);
        const group = await api.tabs.query({ windowId: player.windowId });
        if (!isPlayerStart(api, tab.url) || tab.windowId !== player.windowId || group.length !== 1 || group[0].id !== player.tabId)
          return failure('PLAYER_MOVED', 'The new player window changed before placement.');
        const next = { tabId: player.tabId, windowId: player.windowId, index: tab.index, pinned: tab.pinned, bounds: bounds(w), dedicatedWindowId: player.windowId };
        await saveWorkspaceSession(api, { [RETURN_KEY]: next });
        origin = next;
      }
      const result = await apply([player], [target], () => planStillMatches(plan.bounds, count, nativeLayout));
      if (result.ok) notice = 'Saved slot bounds checked in Chrome.';
      return result;
    },
    async isRemoteSender(sender: chrome.runtime.MessageSender) {
      if (sender.id !== api.runtime.id || sender.url !== api.runtime.getURL('remote.html')) return false;
      let tabId = sender.tab?.windowId === remoteId ? sender.tab?.id : undefined;
      if (!tabId && sender.documentId && api.runtime.getContexts) {
        const contexts = await api.runtime.getContexts({ documentIds: [sender.documentId] });
        tabId = contexts.find(c => c.documentUrl === api.runtime.getURL('remote.html') && c.windowId === remoteId)?.tabId;
      }
      if (!tabId) return false;
      const tab = await api.tabs.get(tabId).catch(() => undefined);
      return tab?.windowId === remoteId && tab?.url === api.runtime.getURL('remote.html');
    },
    snapshot: (count?: number) => {
      const selected = count ? layout.savedLayouts?.[count] ?? fallback : { mode: layout.mode, intent };
      return { savedLayouts: layout.savedLayouts, layout: selected.mode, customLayouts: layout.customLayouts, available,
        intent: selected.intent ? { ...selected.intent, autoArrange: intent?.autoArrange ?? selected.intent.autoArrange } : null,
        enrolled: Boolean(origin), notice, actual, expanded: Boolean(expanded) };
    },
    async releaseClosedOriginal() {
      await ready;
      if (!available) return failure('STORAGE_UNAVAILABLE', notice);
      if (!origin) return success('No previous original return record.');
      // A failed get alone is not proof of closure. Confirm absence without adopting any tab.
      const live = await api.tabs.query({});
      if (live.some(tab => tab.id === origin!.tabId)) return failure('ORIGINAL_EXISTS', 'Previous original still exists. Return or reconnect it before choosing another player.');
      await saveWorkspaceSession(api, {
        'yttv-desktop.closed-original.v1': { origin, expanded: expanded ?? null, placement },
        [RETURN_KEY]: null, [EXPANDED_KEY]: null,
      });
      origin = undefined; expanded = undefined; actual = [];
      notice = 'Previous original was closed. Choose a new original explicitly; its position and audio stay unchanged.';
      return success(notice);
    },
    async openRemote() {
      const next = remoteQueue.catch(() => undefined).then(async () => {
        await ready;
        if (!available) { report('REMOTE_STORAGE_UNAVAILABLE'); return failure('STORAGE_UNAVAILABLE', 'Workspace records unavailable; preserved for recovery. Use native controls.'); }
        let remoteExists = false;
        if (remoteId) try {
          const tabs = await api.tabs.query({ windowId: remoteId });
          remoteExists = tabs.length === 1 && tabs[0].url === api.runtime.getURL('remote.html');
        } catch { /* closed */ }
        if (remoteExists) {
          try { await api.windows.update(remoteId!, { focused: true }); return success('Remote focused.'); }
          catch { report('REMOTE_FOCUS_FAILED'); return failure('REMOTE_FOCUS_FAILED', 'The remote exists, but Chrome could not bring it forward. Select TV remote from Chrome’s Window menu.'); }
        }
        let w: chrome.windows.Window | undefined;
        try { w = await api.windows.create({ url: api.runtime.getURL('remote.html'), type: 'popup', width: 380, height: 600, focused: true }); }
        catch { report('REMOTE_CREATE_FAILED'); return failure('REMOTE_CREATE_FAILED', 'Chrome could not open the remote window. Native player controls remain available.'); }
        if (!w?.id) { report('REMOTE_CREATE_FAILED'); return failure('REMOTE_CREATE_FAILED', 'Chrome did not confirm a remote window. Inspect existing windows before retrying.'); }
        remoteId = w.id;
        try { await saveWorkspaceSession(api, { [REMOTE_KEY]: remoteId }); }
        catch { report('REMOTE_SAVE_FAILED'); return failure('REMOTE_SAVE_FAILED', 'The remote opened, but its recovery record could not be saved. Keep that window open and use native controls if needed.'); }
        return success('Remote opened. Closing it leaves playback intact.');
      }); remoteQueue = next; return next;
    },
    async setArea(work: Rect, area: Rect, displayId?: string, mode?: LayoutMode, customSlots?: Rect[], plannedCount?: number) {
      await ready; if (!available) return failure('STORAGE_UNAVAILABLE', 'Workspace records unavailable; preserved for recovery. Use native controls.');
      mode ??= layout.mode;
      if (mode !== 'auto' && !displayId) return failure('DISPLAY_REQUIRED', 'Choose monitor, then draw or confirm your TV rectangle. Native positioning remains available.');
      const next = areaIntent(work, mode === 'custom' ? work : area, intent?.autoArrange ?? true, displayId);
      if (!next) return failure('INVALID_AREA', 'Area must fit within the selected usable screen.');
      if (displayId) {
        if (!await api.permissions.contains({ permissions: ['system.display'] })) return failure('DISPLAY_PERMISSION', mode !== 'auto' ? 'Monitor access unavailable. Choose monitor to reselect the fixed area, or use native positioning.' : 'Monitor access unavailable. Use This screen.');
        const display = (await api.system.display.getInfo()).find(d => d.id === displayId);
        if (!display || (['left', 'top', 'width', 'height'] as const).some(key => display.workArea[key] !== work[key])) return failure('DISPLAY_CHANGED', 'Monitor changed. Refresh monitor selection before applying.');
      }
      const count = (await players()).length;
      const previewCount = plannedCount ?? customSlots?.length ?? Math.max(1, count);
      const plan = planLayout(resolveArea(next), previewCount, 8, mode, customSlots ?? layout.customLayouts?.[previewCount]);
      if (!plan.ok) return failure('AREA_TOO_SMALL', plan.reason);
      const prior = intent, priorLayout = layout, priorFallback = fallback;
      const savedLayouts = { ...layout.savedLayouts };
      if (intent && isManagedFeedCount(count) && !savedLayouts[count]) savedLayouts[count] = { mode: layout.mode, intent };
      savedLayouts[previewCount] = { mode, intent: next };
      const nextLayout = sanitizeWorkspaceLayout({ ...layout, savedLayouts, version: 1, mode, ...(customSlots ? { customLayouts: { ...layout.customLayouts, [customSlots.length]: customSlots } } : {}) });
      await api.storage.local.set({ [AREA_KEY]: next, [WORKSPACE_LAYOUT_KEY]: nextLayout }); intent = next; layout = nextLayout; fallback = { intent: next, mode };
      notice = 'TV area saved. Only enrolled player windows will move.';
      if (!count || previewCount !== count) {
        notice = !count ? `Layout saved for ${previewCount} shows. Use New show or Connect when ready.` : `Layout saved for ${previewCount} shows. Use Arrange shows when you have ${previewCount} connected.`;
        return { ...success(notice), code: 'LAYOUT_SAVED' };
      }
      if (origin && intent.autoArrange) { const result = await arrange(); if (!result.ok) { await api.storage.local.set({ [AREA_KEY]: priorFallback.intent, [WORKSPACE_LAYOUT_KEY]: { ...priorLayout, mode: priorFallback.mode } }); intent = prior; layout = priorLayout; fallback = priorFallback; } return result; } return success(notice);
    },
    async saveCurrentPositions() {
      await ready;
      if (!available) return failure('STORAGE_UNAVAILABLE', 'Saved layouts are unavailable; current windows remain unchanged.');
      if (expanded) return failure('EXPANDED', 'Restore the expanded player before saving positions.');
      const rows = await players(), main = rows.find(p => p.id === 'main');
      if (!isManagedFeedCount(rows.length)) return failure('PLAYERS_UNAVAILABLE', 'Connect your existing players first.');
      if (!await api.permissions.contains({ permissions: ['system.display'] })) return failure('DISPLAY_PERMISSION', 'Allow monitor access to save current positions.');
      try {
        const capture = async () => {
          const captured = [];
          for (const p of rows) {
            const tab = await api.tabs.get(p.tabId), siblings = await api.tabs.query({ windowId: p.windowId }), w = await api.windows.get(p.windowId);
            if (tab.windowId !== p.windowId || siblings.length !== 1 || siblings[0].id !== p.tabId || w.state !== 'normal')
              throw Error('Each player must be in its own normal Chrome window. Current windows were not changed.');
            verifyPlacement(p, tab);
            // Compare placement and Return identity, not changing playback metadata
            // such as audible, title or lastAccessed.
            const identity = { url: tab.url, pendingUrl: tab.pendingUrl, index: tab.index, pinned: tab.pinned };
            captured.push({ player: { id: p.id, tabId: p.tabId, windowId: p.windowId }, tab: identity, rect: bounds(w) });
          }
          return captured;
        };
        const captured = await capture();
        const display = (await api.system.display.getInfo()).find(d => validRect(d.workArea) && captured.every(r => contains(d.workArea, r.rect)));
        if (!display) return failure('DISPLAY_UNAVAILABLE', 'Place all connected players fully on one monitor, then save their positions.');
        const slots = normalizeSlots(display.workArea, captured.map(r => r.rect));
        const plan = planLayout(display.workArea, rows.length, 8, 'custom', slots);
        if (!plan.ok) return failure('INVALID_AREA', plan.reason);
        const nextIntent = areaIntent(display.workArea, display.workArea, false, display.id)!;
        const nextLayout = sanitizeWorkspaceLayout({ ...layout, version: 1, mode: 'custom', savedLayouts: { ...layout.savedLayouts, [rows.length]: { mode: 'custom', intent: nextIntent } }, customLayouts: { ...layout.customLayouts, [rows.length]: slots } });
        const original = captured.find(r => r.player.id === 'main')!;
        if (main && origin && origin.tabId !== main.tabId) return failure('MAIN_CHANGED', 'The original player changed. Reconnect it before saving positions.');
        const nextOrigin: Origin | undefined = !main ? origin : origin ? { ...origin, dedicatedWindowId: main.windowId } : { tabId: main.tabId, windowId: main.windowId, index: original.tab.index, pinned: original.tab.pinned, bounds: original.rect, dedicatedWindowId: main.windowId };
        // Recheck identities and bounds before saving; saving never moves or focuses a window.
        if (JSON.stringify(await capture()) !== JSON.stringify(captured)) return failure('PLAYER_MOVED', 'A player moved while saving. Try Save current positions again.');
        const nextPlacement = captured.map(r => ({ player: r.player, rect: r.rect }));
        const prior = { intent, layout, origin, placement, fallback };
        try {
          await api.storage.local.set({ [AREA_KEY]: nextIntent, [WORKSPACE_LAYOUT_KEY]: nextLayout });
          await saveWorkspaceSession(api, { [RETURN_KEY]: nextOrigin ?? null, [PLACEMENT_KEY]: nextPlacement });
        } catch {
          try {
            await api.storage.local.set({ [AREA_KEY]: prior.fallback.intent, [WORKSPACE_LAYOUT_KEY]: { ...prior.layout, mode: prior.fallback.mode } });
            await saveWorkspaceSession(api, { [RETURN_KEY]: prior.origin ?? null, [PLACEMENT_KEY]: prior.placement });
          } catch { available = false; }
          return failure('SAVE_FAILED', 'Positions could not be saved. Current windows were not changed.');
        }
        intent = nextIntent; layout = nextLayout; fallback = { intent: nextIntent, mode: 'custom' }; origin = nextOrigin; placement = nextPlacement;
        actual = captured.map(r => ({ id: r.player.id, bounds: r.rect }));
        notice = 'Current positions saved. Arrange shows restores this arrangement; automatic arrangement is off.';
        return success(notice);
      } catch (error) { return failure('PLAYER_UNAVAILABLE', error instanceof Error ? error.message : 'Current positions unavailable.'); }
    },
    async validatePlayers() {
      await ready;
      const rows = await players();
      if (!isManagedFeedCount(rows.length)) return failure('PLAYERS_UNAVAILABLE', 'Connect one to four shows first.');
      activateSavedLayout(rows.length);
      const checked = await validateLayout(rows.length); if (!checked.ok) return checked;
      try { for (const p of rows) if (p.id !== 'main' || origin) await dedicated(p); }
      catch (error) { return failure('PLAYER_MOVED', error instanceof Error ? error.message : 'Use native positioning.'); }
      return success('Shows and layout ready.');
    },
    async setAuto(enabled: boolean) {
      await ready; if (!available) return failure('STORAGE_UNAVAILABLE', 'Workspace records unavailable; preserved for recovery. Use native controls.'); if (!intent) return failure('AREA_UNAVAILABLE', 'Choose a TV area first.');
      if (enabled && origin && layout.mode !== 'auto') { const checked = await validateLayout((await players()).length); if (!checked.ok) return checked; }
      const next = { ...intent, autoArrange: enabled }, nextFallback = { ...fallback.intent!, autoArrange: enabled }; await api.storage.local.set({ [AREA_KEY]: nextFallback }); intent = next; fallback = { ...fallback, intent: nextFallback };
      return enabled && origin ? arrange() : success('Manual positioning enabled. Arrange now still works.');
    },
    async enroll(arrangeAfter = true) {
      await ready; if (!available) return failure('STORAGE_UNAVAILABLE', 'Workspace records unavailable; preserved for recovery. Use native controls.');
      if (layout.mode !== 'auto' && !await currentArea()) return failure('AREA_UNAVAILABLE', notice);
      const p = (await players()).find(p => p.id === 'main'); if (!p) return failure('MAIN_UNAVAILABLE', 'Original player unavailable.');
      if (origin) { try { await dedicated(p); return success('Original player already enrolled.'); } catch { return failure('MAIN_MOVED', 'Original player changed windows. Return it before enrolling again.'); } }
      const tab = await api.tabs.get(p.tabId), w = await api.windows.get(tab.windowId);
      origin = { tabId: p.tabId, windowId: tab.windowId, index: tab.index, pinned: tab.pinned, bounds: bounds(w) };
      // Retain recovery identity before any move. No URL, navigation or audio mutation.
      await saveOrigin();
      try {
        const created = await api.windows.create({ tabId: p.tabId, type: 'popup', focused: false, width: 960, height: 640 });
        const moved = await api.tabs.get(p.tabId);
        if (!created?.id || moved.windowId !== created.id) throw new Error('Same-tab enrollment was not confirmed.');
        origin.dedicatedWindowId = created.id; await saveOrigin();
        const result = arrangeAfter && intent?.autoArrange ? await arrange() : success('Same original tab enrolled. Player continuity still needs installed observation.');
        return result;
      } catch {
        try { await api.tabs.move(p.tabId, { windowId: origin.windowId, index: origin.index }); await api.tabs.update(p.tabId, { pinned: origin.pinned }); origin = undefined; await saveOrigin(); }
        catch { await saveOrigin(); }
        return failure('MAIN_MOVE_FAILED', 'Original player move failed. Use Return original player or native tab controls; playback was not navigated.');
      }
    },
    async returnMain() {
      await ready; if (!available) return failure('STORAGE_UNAVAILABLE', 'Workspace records unavailable; preserved for recovery. Use native controls.'); if (!origin) return success('Original player has not been moved.');
      const p = (await players()).find(p => p.id === 'main');
      if (!p || p.tabId !== origin.tabId) return failure('MAIN_UNAVAILABLE', 'Captured original tab is unavailable; no other tab was adopted.');
      const tab = await api.tabs.get(p.tabId);
      if (origin.dedicatedWindowId && tab.windowId !== origin.dedicatedWindowId && tab.windowId !== origin.windowId) return failure('MAIN_MOVED', 'Original tab was moved manually; return it through native tab controls.');
      let fallback = false;
      try { await api.windows.get(origin.windowId); } catch { fallback = true; }
      if (fallback) await api.windows.create({ tabId: p.tabId, type: 'normal', ...origin.bounds });
      else await api.tabs.move(p.tabId, { windowId: origin.windowId, index: origin.index });
      await api.tabs.update(p.tabId, { pinned: origin.pinned });
      const returned = await api.tabs.get(p.tabId);
      if (!fallback && returned.windowId !== origin.windowId) return failure('RETURN_FAILED', 'Same-tab return was not confirmed.');
      origin = undefined; expanded = undefined; placement = []; actual = []; await saveOrigin(); await saveExpanded(); await saveWorkspaceSession(api, { [PLACEMENT_KEY]: [] });
      return success(fallback ? 'Same original tab returned to a normal window; original parent no longer exists.' : 'Same original tab returned to its captured parent/index. Owner window bounds were untouched.');
    },
    arrange, restore,
    async reflow() { await ready; if (!available) return failure('STORAGE_UNAVAILABLE', 'Workspace records unavailable; preserved for recovery. Use native controls.'); if (origin && intent?.autoArrange) {
      // Read actual windows before automatic reflow, including after worker restart.
      // A user drag/resize disables automatic placement; explicit Arrange remains available.
      if (!expanded) for (const row of await players()) {
        const prior = placement.find(p => p.player.id === row.id && p.player.tabId === row.tabId && p.player.windowId === row.windowId);
        if (!prior) continue;
        const live = bounds(await api.windows.get(row.windowId));
        if (!contains(prior.rect, live, 2) || !contains(live, prior.rect, 2)) {
          const next = { ...intent, autoArrange: false }, nextFallback = { ...fallback.intent!, autoArrange: false }; await api.storage.local.set({ [AREA_KEY]: nextFallback }); intent = next; fallback = { ...fallback, intent: nextFallback };
          notice = 'Manual window positions preserved. Auto arrange is off; use Arrange now or enable Auto arrange to reflow.';
          return success(notice);
        }
      }
      return arrange();
    } return success('Manual positions preserved.'); },
    async expand(id: string) {
      await ready; if (!available) return failure('STORAGE_UNAVAILABLE', 'Workspace records unavailable; preserved for recovery. Use native controls.'); activateSavedLayout((await players()).length); const area = await currentArea(); if (!area) return failure('AREA_UNAVAILABLE', notice);
      if (expanded) { const result = await restore(); if (!result.ok) return result; }
      const rows = await players(), p = rows.find(p => p.id === id); if (!p) return failure('PANE_UNAVAILABLE', 'Player unavailable.');
      const saved: Rect[] = []; for (const row of rows) { await dedicated(row); saved.push(bounds(await api.windows.get(row.windowId))); }
      expanded = { players: rows, bounds: saved }; await saveExpanded();
      const customPlan = layout.mode === 'custom' ? planLayout(area, rows.length, 8, 'custom', layout.customLayouts?.[rows.length]) : undefined;
      const target = customPlan?.ok ? boundingArea(customPlan.bounds) : area;
      const result = await apply([p], [target]);
      if (!result.ok) { expanded = undefined; await saveExpanded(); }
      else await api.windows.update(p.windowId, { focused: true });
      return result;
    },
  };
}
