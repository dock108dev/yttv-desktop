import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { harness } from './helpers/viewing-worker';
import { MIXED_KEY } from '../packages/storage/src/media-queue';
import { createPrimeVideoConnection } from '../apps/chrome-extension/src/prime-video';
import { planLayout } from '../packages/quadbox/src/geometry';
const content = { service: 'prime-video', kind: 'detail', titleId: 'Ab0123', url: 'https://www.primevideo.com/detail/Ab0123' } as const;
async function setup(empty = false) {
  const h = await harness(); if (empty) h.tabs.delete(1); h.controls.youtubePermission = true; h.controls.primeVideoPermission = true; h.controls.nowOffset = 2000;
  h.tabs.set(99, { id: 99, windowId: 99, url: 'chrome-extension://test/remote.html' }); h.session['yttv-desktop.remote.v1'] = 99; h.start(); if (!empty) await h.observe();
  const sender = { id: 'test', url: 'chrome-extension://test/remote.html', tab: h.tabs.get(99) };
  const snapshot = async () => (await h.send({ type: 'GET_SNAPSHOT' })).mixed;
  const command = async (fields: any) => h.sendFrom({ type: 'QUEUE', intent: { requestId: randomUUID(), revision: (await snapshot()).record.revision, ...fields } }, sender);
  const settle = async () => { for (let i = 0; i < 12; i++) await new Promise(r => setImmediate(r)); };
  const launch = async (slotIndex = empty ? 0 : 1, ref: any = content) => {
    assert.equal((await command({ action: 'enqueue', content: ref, label: ref.service })).ok, true);
    const r = (await snapshot()).record, slot = r.slots[slotIndex];
    const result = await command({ action: 'play', itemId: r.items.at(-1).id, slotId: slot.id, generation: slot.generation });
    await settle(); return { result, id: h.local[MIXED_KEY].ownership.find((o: any) => o.slotId === slot.id)?.tabId, slot };
  };
  return { ...h, sender, snapshot, command, settle, launch };
}
test('Prime starts empty muted, retains intent/claim and reports attention; restart performs no launch, consumption or audio writes', async () => {
  const h = await setup(true), { result, id, slot } = await h.launch(); assert(result.ok); assert.equal(id, 2);
  assert.equal(h.tabs.get(id).mutedInfo.muted, true); assert.equal(h.local[MIXED_KEY].items.length, 1); assert.equal(h.local[MIXED_KEY].claims.length, 1);
  assert.match((await h.snapshot()).states[slot.id], /identity unverified/);
  const injection = h.log.find(x => x.type === 'inject'); assert.deepEqual(JSON.parse(JSON.stringify(injection.request)), { target: { tabId: id, frameIds: [0] }, files: ['prime-video-content.js'] });
  const before = h.log.length; h.start(); await h.snapshot(); await h.settle();
  assert.equal(h.local[MIXED_KEY].items.length, 1); assert.equal(h.local[MIXED_KEY].receipts.length, 0);
  assert(!h.log.slice(before).some(x => x.type === 'create' || x.type.includes('control') || x.type === 'player' || x.value?.url || x.value?.muted !== undefined));
});
test('U.S. Prime game opens in slot two without host access and arranges below YouTube TV', async () => {
  const h = await setup();
  h.controls.primeVideoPermission = false;
  h.controls.hideAmazonUrl = true;
  const workArea = { left: -3440, top: 26, width: 3440, height: 1414 };
  const area = { left: workArea.left + 1720, top: workArea.top, width: 1720, height: Math.floor(workArea.height * .65) };
  h.controls.display = { id: 'philips', name: 'PHL 346E2C', workArea };
  Object.assign(h.tabs.get(1), { index: 0, pinned: false });
  const unrelated = { id: 9, windowId: 1, index: 1, url: 'https://owner.example/' };
  h.tabs.set(unrelated.id, unrelated);
  const originalWindow = structuredClone(h.windows.get(1));
  const titleId = 'B0HNDD55JZ', url = 'https://www.amazon.com/gp/video/detail/B0HNDD55JZ';
  const launchAt = h.log.length;
  const { result, id, slot } = await h.launch(1, { service: 'prime-video', kind: 'detail', titleId, url });
  assert(result.ok, result.reason);
  const prime = h.tabs.get(id);
  assert.equal(prime.url, url);
  assert.equal(prime.mutedInfo.muted, true);
  assert.equal(h.windows.get(prime.windowId).type, 'normal');
  assert.deepEqual([...h.tabs.values()].filter(tab => tab.windowId === prime.windowId), [prime]);
  const launchOperations = h.log.slice(launchAt);
  const isolatedAt = launchOperations.findIndex(row => row.type === 'tab' && row.id === id && row.value.muted === true && !row.value.url);
  const navigatedAt = launchOperations.findIndex(row => row.type === 'tab' && row.id === id && row.value.url === url);
  assert(isolatedAt >= 0 && navigatedAt > isolatedAt);
  assert(!launchOperations.some(row => row.type === 'inject' || row.type === 'player' || row.type === 'playback' || row.type.includes('control')));
  assert.equal(h.tabs.get(1).mutedInfo.muted, false);

  // The owner controls playback and may unmute in Chrome. Geometry preserves that choice.
  prime.url = 'https://www.amazon.com/gp/video/watch';
  prime.mutedInfo = { muted: false, reason: 'user' };
  const beforeArrange = h.log.length;
  const layout = await h.sendFrom({ type: 'SET_TV_AREA', workArea, area, displayId: 'philips', layout: 'top-bottom', plannedCount: 2 }, h.sender);
  assert(layout.ok, layout.reason);
  const arrange = () => h.sendFrom({ type: 'APPLY_LAYOUT' }, h.sender);
  const arranged = await arrange();
  assert(arranged.ok, arranged.reason);
  const state = await h.send({ type: 'GET_SNAPSHOT' });
  const plan = planLayout(area, 2, 8, 'top-bottom');
  assert(plan.ok);
  assert.deepEqual(JSON.parse(JSON.stringify(state.workspace.actual.map((row: any) => row.bounds))), plan.bounds);
  assert.deepEqual(Array.from(state.panes, (pane: any) => pane.tabId), [1, id]);
  assert.deepEqual(Array.from(state.mixed.nativePrimeWindowSlotIds), [slot.id]);
  assert.equal(state.pendingFeedCreations, 0);
  assert.equal(state.mixed.record.items.length, 1);
  assert.equal(state.mixed.record.receipts.length, 0);
  assert(!h.log.slice(beforeArrange).some(row => row.type === 'tab' || row.type === 'inject' || row.type === 'player' || row.type === 'playback'));
  assert.deepEqual(h.windows.get(1), originalWindow, 'the window containing the unrelated tab was preserved');
  assert.deepEqual(h.tabs.get(9), unrelated);
  assert.deepEqual(prime.mutedInfo, { muted: false, reason: 'user' });

  const beforeRestart = h.log.length;
  h.start();
  const recovered = await h.send({ type: 'GET_SNAPSHOT' });
  assert.deepEqual(Array.from(recovered.panes, (pane: any) => pane.tabId), [1, id]);
  assert.deepEqual(Array.from(recovered.mixed.nativePrimeWindowSlotIds), [slot.id]);
  assert.equal(h.log.length, beforeRestart, 'worker wake does not replay placement, navigation or playback');
  assert((await arrange()).ok);

  // Browser restart loses session-only evidence, even if durable queue records remain.
  for (const key of Object.keys(h.session)) delete h.session[key];
  h.start();
  const afterBrowserRestart = await h.send({ type: 'GET_SNAPSHOT' });
  assert(!afterBrowserRestart.panes.some((pane: any) => pane.tabId === id));
  assert(afterBrowserRestart.mixed.record.ownership.some((owner: any) => owner.tabId === id));
  assert.equal(afterBrowserRestart.mixed.record.items.length, 1);
});
test('denial, save failure and explicit Connect cannot consume or adopt an unverified Prime player', async () => {
  const h = await setup(); h.controls.primeVideoPermission = false; assert.equal((await h.launch()).result.code, 'PRIME_VIDEO_ACCESS_REQUIRED'); assert(!h.log.some(x => x.type === 'create'));
  h.controls.primeVideoPermission = true; h.controls.localFails = true;
  const r = (await h.snapshot()).record; assert.equal((await h.command({ action: 'play', itemId: r.items[0].id, slotId: r.slots[1].id, generation: 0 })).code, 'SAVE_FAILED');
  h.controls.localFails = false; h.tabs.set(50, { id: 50, windowId: 50, url: content.url });
  assert.equal((await h.sendFrom({ type: 'CONNECT_PRIME_VIDEO', tabId: 50 }, h.sender)).code, 'MAIN_CONTENT_IDENTITY_UNVERIFIED');
  h.tabs.get(50).url = 'https://www.amazon.com/detail/Ab0123'; assert.equal((await h.sendFrom({ type: 'CONNECT_PRIME_VIDEO', tabId: 50 }, h.sender)).code, 'UNSUPPORTED_URL');
  assert.equal(h.local[MIXED_KEY].ownership.length, 1); assert(!h.log.some(x => x.type === 'inject' || x.type === 'create'));
});
test('all three providers share four slots; replacement into Prime reuses a tab and unknown Prime audio blocks replacing out', async () => {
  const h = await setup(); const prime = await h.launch(1);
  const youtube = await h.launch(2, { service: 'youtube', kind: 'video', videoId: 'abcdefghijk', url: 'https://www.youtube.com/watch?v=abcdefghijk' }); await h.youtubeChanged(youtube.id); await h.settle();
  await h.launch(3); assert.equal(h.local[MIXED_KEY].ownership.length, 4); assert.equal(h.log.filter(x => x.type === 'create').length, 3);
  // Unknown native volume cannot be overwritten using stale previous-provider choices.
  const replaced = await h.launch(1, { service: 'youtube', kind: 'video', videoId: 'abcdefghijk', url: 'https://www.youtube.com/watch?v=abcdefghijk' }); assert.equal(replaced.result.code, 'PRIME_IDENTITY_UNVERIFIED'); assert.equal(replaced.id, prime.id);
  const back = await h.launch(2); assert(back.result.ok); assert.equal(back.id, youtube.id); assert.equal(h.log.filter(x => x.type === 'create').length, 3);
  const r = (await h.snapshot()).record, item = r.items.at(-1), slot = r.slots[2];
  assert.equal((await h.command({ action: 'play', itemId: item.id, slotId: slot.id, generation: slot.generation })).code, 'PRIME_IDENTITY_UNVERIFIED'); await h.settle();
  assert.equal(h.log.filter(x => x.type === 'create').length, 3); assert(h.local[MIXED_KEY].items.some((i: any) => i.id === item.id));
  const before = h.log.length; const audio = await h.send({ type: 'AUDIO', paneId: 'main', muted: false }); assert.equal(audio.ok, false); assert.notEqual(audio.code, 'INVALID_COMMAND');
  assert(!h.log.slice(before).some(x => x.value?.muted === false || x.message?.muted === false));
});
test('revocation cancels unbound creation and late callbacks cannot navigate; known ownership remains counted on revocation', async () => {
  const h = await setup(); let release!: () => void; h.controls.afterCreate = () => new Promise<void>(r => { release = r; });
  await h.launch(); h.revokePrimeVideo(); await h.settle(); release(); await h.settle(); assert.equal(h.tabs.has(2), false); assert.equal(h.local[MIXED_KEY].items.length, 1); assert(!h.log.some(x => x.id === 2 && x.value?.url));
  h.controls.afterCreate = undefined; h.controls.primeVideoPermission = true; const { id } = await h.launch(); h.revokePrimeVideo(); await h.settle();
  assert(h.local[MIXED_KEY].ownership.some((o: any) => o.tabId === id)); assert.equal(h.local[MIXED_KEY].receipts.length, 0);
});
test('Prime connection rejects stale nonces, wrong origin/frame/document, changed identity and cross-service replies', async () => {
  for (const mutation of ['nonce', 'service', 'player', 'origin', 'document', 'frame']) {
    let raw: any, serial = 0; const revoked: number[] = []; let tab = { id: 1, windowId: 2, url: content.url as string };
    const api = { runtime: { id: 'ext' }, permissions: { contains: async () => true }, scripting: { executeScript: async () => [{ frameId: 0, documentId: 'doc' }] }, tabs: { get: async () => tab, sendMessage: async (_id: number, m: any) => {
      if (m.type === 'bind') raw = { nonce: m.nonce, result: { status: 'ok', value: { binding: { ...m.binding, playerKey: 'key' }, content, observedAt: Date.now(), sequence: ++serial } } };
      else { raw.result.value.sequence = ++serial; if (mutation === 'nonce') raw.nonce = 'forged'; if (mutation === 'service') raw.result.value.content = { ...content, service: 'youtube' }; if (mutation === 'player') raw.result.value.binding.playerKey = 'changed'; }
      return structuredClone(raw);
    } } } as unknown as typeof chrome;
    const c = createPrimeVideoConnection(api, id => revoked.push(id)); await c.connect({ service: 'prime-video', tabId: 1, windowId: 2, documentId: '', playerKey: '', slotId: 'slot', generation: 1, workerEpoch: 'epoch' }, content.url);
    if (mutation === 'origin') tab = { ...tab, url: 'https://www.amazon.com/detail/Ab0123' };
    if (mutation === 'document' || mutation === 'frame') assert.equal(await c.sender({ id: 'ext', tab, url: content.url, frameId: mutation === 'frame' ? 1 : 0, documentId: mutation === 'document' ? 'changed' : 'doc' } as chrome.runtime.MessageSender, raw.nonce), false);
    else { assert.equal(await c.observe(1), undefined); assert.equal(revoked.length, 1); }
  }
});
test('exact manifest rejects extra Prime account/regional origins, protected-stream and broad permissions', async () => {
  const { auditManifest } = await import(new URL('../scripts/permission-audit.mjs', import.meta.url).href);
  const manifest = JSON.parse(await readFile('apps/chrome-extension/manifest.json', 'utf8')); auditManifest(manifest);
  for (const origin of ['https://*.primevideo.com/*', 'https://www.amazon.com/*', 'https://account.netflix.com/*']) { const m = structuredClone(manifest); m.optional_host_permissions.push(origin); assert.throws(() => auditManifest(m)); }
  for (const permission of ['cookies', 'tabs', 'webRequest', 'tabCapture', 'activeTab']) { const m = structuredClone(manifest); m.optional_permissions.push(permission); assert.throws(() => auditManifest(m)); }
});

test('cancelled Prime cleanup failure remains counted and blocks audio even after its claim is removed', async () => {
  const h = await setup(), { id } = await h.launch(); h.controls.removeFails = true;
  const item = (await h.snapshot()).record.items[0]; assert((await h.command({ action: 'cancel', itemId: item.id })).ok); await h.settle();
  assert.equal(h.local[MIXED_KEY].claims.length, 0); assert(h.local[MIXED_KEY].ownership.some((o: any) => o.tabId === id));
  const before = h.log.length; const result = await h.send({ type: 'AUDIO', paneId: 'main', muted: false }); assert.equal(result.ok, false); assert.notEqual(result.code, 'INVALID_COMMAND');
  assert(!h.log.slice(before).some(x => x.value?.muted === false || x.message?.muted === false));
});
test('cross-origin navigation revokes Prime authority, retains capacity and permits native focus without adoption', async () => {
  const h = await setup(), { id, slot } = await h.launch();
  h.tabs.get(id).url = 'https://www.amazon.com/detail/Ab0123'; h.updated(id, { url: h.tabs.get(id).url }, h.tabs.get(id)); await h.settle();
  const r = (await h.snapshot()).record; assert.equal(r.items.length, 1); assert(r.ownership.some((o: any) => o.tabId === id));
  const before = h.log.length;
  assert((await h.command({ action: 'focus', slotId: slot.id, generation: r.slots[1].generation })).ok); await h.settle();
  assert(!h.log.slice(before).some(x => x.type === 'inject' || x.type.includes('control') || x.value?.url || x.value?.muted !== undefined));
});
