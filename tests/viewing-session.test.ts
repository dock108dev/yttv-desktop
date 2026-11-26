import test, { type TestContext } from 'node:test';
import assert from 'node:assert/strict';
import { planLayout } from '../packages/quadbox/src/geometry';
import { NATIVE_VIEWING_KEY, VIEWING_SETUP_KEY, type NativeViewingOptions } from '../packages/storage/src/viewing-session';
import { harness } from './helpers/viewing-worker';

const remoteUrl = 'chrome-extension://test/remote.html';
const espn = { id: 'yttv:espn2', name: 'ESPN2' };
const espnUrl = 'https://tv.youtube.com/watch?v=espn2&vp=guide';
const cbsUrl = 'https://tv.youtube.com/watch?v=cbs&vp=guide';
const liveUrl = 'https://tv.youtube.com/live';
const primeUrl = 'https://www.amazon.com/gp/video/detail/B0HNDD55JZ';
const displayBounds = { left: -3440, top: -120, width: 3440, height: 1440 };
const workArea = { ...displayBounds, top: displayBounds.top + 26, height: displayBounds.height - 26 };
const bottomEdge = displayBounds.top + Math.floor(displayBounds.height * .65);
const area = { left: -1720, top: workArea.top, width: 1720, height: bottomEdge - workArea.top };
const plan = planLayout(area, 2, 8, 'top-bottom');
assert(plan.ok);

type Fixture = Awaited<ReturnType<typeof harness>>;

function rectangle(window: { left: number; top: number; width: number; height: number }) {
  return { left: window.left, top: window.top, width: window.width, height: window.height };
}

async function until<T>(read: () => T | undefined, description: string) {
  for (let turn = 0; turn < 40; turn++) {
    const value = read();
    if (value !== undefined) return value;
    await new Promise(resolve => setImmediate(resolve));
  }
  assert.fail(description);
}

function withEspn2(h: Fixture, tabId: number, currentChannelId = '', native = false) {
  const [base] = h.observation(tabId).guide;
  const entry = native ? { ...base, channel: espn, target: null, available: false, nativeTune: true,
    programs: [{ title: 'Current ESPN2 listing', context: 'CURRENT' }] } :
    { ...base, channel: espn, target: { ...base.target, channelId: espn.id, url: espnUrl } };
  Object.assign(h.players.get(tabId), { channelId: currentChannelId, extraGuide: [entry] });
  return h.observation(tabId);
}

async function emptyRemote(t: TestContext, legacyOptions?: NativeViewingOptions) {
  const h = await harness();
  h.tabs.delete(1);
  h.windows.delete(1);
  h.tabs.set(90, { id: 90, windowId: 90, url: remoteUrl });
  h.windows.set(90, { id: 90, left: 200, top: 150, width: 380, height: 600, type: 'popup', state: 'normal' });
  h.tabs.set(91, { id: 91, windowId: 91, url: 'https://owner.example/', mutedInfo: { muted: false } });
  h.windows.set(91, { id: 91, left: 100, top: 60, width: 1000, height: 680, type: 'normal', state: 'normal' });
  h.session['yttv-desktop.remote.v1'] = 90;
  h.controls.display = { id: 'philips', name: 'PHL 346E2C', workArea, bounds: displayBounds };
  h.controls.guideSync = true;
  h.controls.hideAmazonUrl = true;
  h.controls.initialUrlHidden = true;
  h.controls.nowOffset = 2000;
  h.controls.playback = async (id, message) => {
    h.players.get(id).playing = message.playing;
    return { ok: true, value: { playing: message.playing } };
  };
  if (legacyOptions) {
    h.local[VIEWING_SETUP_KEY] = { channelId: espn.id, primeUrl, layoutId: '2' };
    h.local[NATIVE_VIEWING_KEY] = legacyOptions;
  }
  h.start();
  t.after(async () => {
    const helpers = [...h.tabs.values()].filter(tab => tab.url?.includes('#yttv-guide-sync='));
    for (const tab of helpers) await h.remove(tab.id);
  });
  let remoteTabId = 90;
  const send = (command: object) => h.sendFrom(command, { id: 'test', url: remoteUrl, tab: h.tabs.get(remoteTabId) });
  const snapshot = () => send({ type: 'GET_SNAPSHOT' });
  const saved = await send({ type: 'SET_TV_AREA', workArea, area, layout: 'top-bottom', displayId: 'philips', plannedCount: 2 });
  assert.equal(saved.ok, true, saved.reason);
  const start = () => send({ type: 'START_SESSION', channelId: espn.id, primeUrl, layoutId: '2' });
  const retry = () => send({ type: 'RETRY_SESSION_PRIME' });
  const reopen = async () => {
    await h.remove(remoteTabId);
    assert.equal((await h.send({ type: 'OPEN_REMOTE' })).ok, true);
    remoteTabId = [...h.tabs.values()].find(tab => tab.url === remoteUrl).id;
  };
  const supplyGuide = async (native = false) => {
    assert.equal((await snapshot()).panes.length, 0);
    const discovery = await until(() => h.log.find(row => row.type === 'tab' && h.tabs.get(row.id)?.url === row.value?.url && row.value?.url?.includes('#yttv-guide-sync=')), 'empty remote did not load the native guide');
    const helper = h.tabs.get(discovery.id);
    const helperWindow = h.log.find(row => row.type === 'create' && row.id === helper.windowId);
    if (helperWindow) assert.equal(helperWindow.row.focused, false);
    else assert.equal(helper.active, false);
    assert.equal(helper.mutedInfo.muted, true);
    await h.observe(helper.id, { ...withEspn2(h, helper.id, '', native), route: 'guide' });
    const entry = (await snapshot()).guide.find((row: any) => row.channel.id === espn.id);
    if (native) {
      assert.equal(entry?.nativeTune, true);
      assert.equal(entry?.target, null);
    } else {
      assert.equal(entry?.target?.url, espnUrl);
    }
    return helper.id;
  };
  return { ...h, send, snapshot, start, retry, reopen, supplyGuide, restartWorker: h.start };
}

test('one Start from an empty remote positions the saved pair before playback confirmation and tolerates repeat clicks', async t => {
  const h = await emptyRemote(t);
  await h.supplyGuide();
  const unchanged = structuredClone({ tab: h.tabs.get(91), window: h.windows.get(91) });
  const launchAt = h.log.length;
  let preparing = 0;
  let releasePrime: (() => void) | undefined;
  h.controls.afterCreate = async () => {
    if (++preparing === 2) await new Promise<void>(resolve => { releasePrime = resolve; });
  };
  const launches = [h.start(), h.start()];
  let topId: number;
  try {
    await until(() => releasePrime, 'the Prime window was never requested');
    topId = await until(() => h.log.find(row => row.type === 'tab' && row.value?.url === espnUrl)?.id, 'selected ESPN2 did not navigate');
    assert.deepEqual(rectangle(h.windows.get(topId)), plan.bounds[0], 'top has its final rectangle while Prime creation is still pending');
    assert(!h.log.slice(launchAt).some(row => row.type === 'playback'), 'window placement did not require a ready player');
  } finally {
    releasePrime?.();
  }
  const results = await Promise.all(launches);
  assert(results.some(result => result.ok), JSON.stringify(results));
  const primeId = await until(() => h.log.find(row => row.type === 'tab' && row.value?.url === primeUrl)?.id, 'Prime event did not navigate');
  await until(() => h.windows.get(primeId).top === plan.bounds[1].top ? true : undefined, 'bottom window did not reach its saved position');
  assert.deepEqual(rectangle(h.windows.get(primeId)), plan.bounds[1]);
  assert.equal(plan.bounds[1].top + plan.bounds[1].height, bottomEdge);
  assert.equal(h.windows.get(primeId).type, 'normal');
  const started = h.log.slice(launchAt);
  assert.equal(started.filter(row => row.type === 'create').length, 2);
  for (const [id, url] of [[topId, espnUrl], [primeId, primeUrl]]) {
    const isolated = started.findIndex(row => row.type === 'tab' && row.id === id && row.value?.muted === true && !row.value.url);
    const navigated = started.findIndex(row => row.type === 'tab' && row.id === id && row.value?.url === url);
    assert(isolated >= 0 && isolated < navigated, `${url} must load only after Chrome confirms tab mute`);
  }
  assert(!started.some(row => row.type === 'inject' && row.request.target.tabId === primeId));

  const player = h.players.get(topId);
  Object.assign(player, { key: 'espn-loading', documentId: 'espn-document', playing: false, readyState: 1 });
  await h.observe(topId, withEspn2(h, topId, espn.id));
  assert.equal(h.log.filter(row => row.type === 'playback').length, 0);
  player.readyState = 4;
  await h.observe(topId, withEspn2(h, topId, 'yttv:cbs'));
  assert.equal(h.log.filter(row => row.type === 'playback').length, 0, 'a ready observation for a different feed does not authorize Play');
  player.key = 'espn-watch';
  await h.observe(topId, withEspn2(h, topId, espn.id));
  await h.observe(topId, withEspn2(h, topId, espn.id));
  const plays = h.log.filter(row => row.type === 'playback');
  assert.equal(plays.length, 1);
  assert.equal(plays[0].id, topId);
  assert.equal(plays[0].message.playerKey, 'espn-watch');
  assert.equal(plays[0].options?.documentId, 'espn-document');
  assert.equal(plays[0].message.mutedStart, true);
  const state = await h.snapshot();
  assert.deepEqual(Array.from(state.panes, (pane: any) => [pane.tabId, pane.service]), [[topId, 'yttv'], [primeId, 'prime-video']]);
  assert.equal(state.panes[0].playbackState, 'playing');
  assert.equal(state.pendingFeedCreations, 0);
  assert.equal(state.viewingSession.primeSlotId, state.mixed.nativePrimeWindowSlotIds[0]);
  assert.match(state.mixed.states[state.viewingSession.primeSlotId], /watch|attention|unverified|native/i);
  assert.deepEqual({ tab: h.tabs.get(91), window: h.windows.get(91) }, unchanged);

  const changed = await h.send({ type: 'REPLACE_PANE', paneId: state.panes[0].id, channelId: 'yttv:cbs' });
  assert.equal(changed.ok, true, changed.reason);
  assert.equal(h.tabs.get(topId).url, cbsUrl, 'Prime attention does not block Change channel on the working feed');
  assert.equal(h.tabs.get(primeId).url, primeUrl);
  assert.deepEqual(rectangle(h.windows.get(topId)), plan.bounds[0]);
});

test('session tunes the native ESPN2 control once in its own window and only plays its bound watch document', async t => {
  const h = await emptyRemote(t);
  const helperId = await h.supplyGuide(true);
  const started = await h.start();
  assert.equal(started.ok, true, started.reason);
  const topId = h.log.find(row => row.type === 'tab' && row.value?.url === liveUrl)?.id;
  const primeId = h.log.find(row => row.type === 'tab' && row.value?.url === primeUrl)?.id;
  assert(topId && primeId);
  assert.notEqual(topId, helperId);
  assert.deepEqual(rectangle(h.windows.get(topId)), plan.bounds[0]);
  assert.deepEqual(rectangle(h.windows.get(primeId)), plan.bounds[1]);
  assert.equal(h.tabs.get(topId).mutedInfo.muted, true);
  assert(!h.log.some(row => row.type === 'tab' && row.id === topId && row.value?.url === espnUrl), 'a native placeholder is never used as a direct watch URL');

  const player = h.players.get(topId);
  Object.assign(player, { key: 'guide-preview', documentId: 'owned-guide-doc', route: 'guide', playing: false, readyState: 0 });
  await h.observe(topId);
  const scan = h.log.find(row => row.type === 'guide-command' && row.id === topId && row.message.type === 'SCAN_LIVE_GUIDE');
  assert.equal(scan?.message.channelId, espn.id);
  assert.equal(scan?.options.frameId, 0);
  await h.observe(topId, withEspn2(h, topId, '', true));
  await h.observe(topId, withEspn2(h, topId, '', true));
  const tunes = h.log.filter(row => row.type === 'guide-command' && row.message.type === 'TUNE_LIVE_CHANNEL');
  assert.deepEqual(tunes.map(row => [row.id, row.message.channelId, row.options.frameId]), [[topId, espn.id, 0]]);
  assert(!h.log.some(row => row.type === 'playback'), 'native guide activation is not playback evidence');

  const topTab = h.tabs.get(topId);
  topTab.url = espnUrl;
  h.updated(topId, { url: espnUrl }, topTab);
  Object.assign(player, { key: 'watch-espn2', documentId: 'espn2-watch-doc', route: 'watch', readyState: 4 });
  await h.observe(topId, withEspn2(h, topId, 'yttv:cbs', true));
  assert(!h.log.some(row => row.type === 'playback'), 'a watch URL alone cannot authorize playback for the wrong observed feed');
  await h.sendFrom({ type: 'OBSERVE', observation: withEspn2(h, topId, espn.id, true), playerKey: player.key }, { id: 'test', url: espnUrl, tab: topTab });
  assert(!h.log.some(row => row.type === 'playback'), 'a document-less watch observation cannot authorize playback');
  await h.observe(topId, withEspn2(h, topId, espn.id, true));
  await h.observe(topId, withEspn2(h, topId, espn.id, true));
  const plays = h.log.filter(row => row.type === 'playback');
  assert.deepEqual(plays.map(row => [row.id, row.message.mutedStart, row.options.documentId]), [[topId, true, player.documentId]]);
  assert.equal(h.tabs.get(primeId).url, primeUrl);
});

test('remote reopen and Prime-only retry preserve the top player and reuse the verified bottom slot', async t => {
  const h = await emptyRemote(t);
  await h.supplyGuide();
  const started = await h.start();
  assert.equal(started.ok, true, started.reason);
  const topId = await until(() => h.log.find(row => row.type === 'tab' && row.value?.url === espnUrl)?.id, 'ESPN2 did not open');
  const primeId = await until(() => h.log.find(row => row.type === 'tab' && row.value?.url === primeUrl)?.id, 'Prime did not open');
  await until(() => h.windows.get(primeId).top === plan.bounds[1].top ? true : undefined, 'Prime placement did not finish');
  await h.observe(topId, withEspn2(h, topId, espn.id));
  const original = await h.snapshot();
  const slotId = original.viewingSession.primeSlotId;
  assert(slotId);
  h.tabs.get(topId).mutedInfo = { muted: false, reason: 'user' };
  h.players.get(topId).muted = false;
  h.players.get(topId).volume = .37;
  h.tabs.get(primeId).mutedInfo = { muted: false, reason: 'user' };
  h.tabs.get(primeId).url = 'https://www.amazon.com/gp/video/watch';
  const top = structuredClone({ tab: h.tabs.get(topId), window: h.windows.get(topId), player: h.players.get(topId) });
  const reopenAt = h.log.length;
  await h.reopen();
  h.restartWorker();
  const reopened = await h.snapshot();
  assert.deepEqual(Array.from(reopened.panes, (pane: any) => pane.tabId), [topId, primeId]);
  assert.equal(reopened.viewingSession.layoutId, '2');
  assert.equal(reopened.viewingSession.channelId, espn.id);
  assert.equal(reopened.viewingSession.primeUrl, primeUrl);
  assert.equal(reopened.viewingSession.primeSlotId, slotId);
  const reopenWrites = h.log.slice(reopenAt).filter(row => (row.id === topId || row.id === primeId));
  assert.deepEqual(reopenWrites, [], 'reopening the remote and waking the worker does not replay provider controls or placement');

  const focusAt = h.log.length;
  const focused = await h.retry();
  assert.equal(focused.ok, true, focused.reason);
  const focusWrites = h.log.slice(focusAt).filter(row => row.id === topId || row.id === primeId);
  assert(focusWrites.some(row => row.id === primeId && row.type === 'bounds' && row.value.focused === true));
  assert(focusWrites.every(row => row.id === primeId && (row.type === 'bounds' && row.value.focused === true || row.type === 'tab' && row.value.active === true && !row.value.url && row.value.muted === undefined)));
  assert.equal(h.tabs.get(primeId).url, 'https://www.amazon.com/gp/video/watch');
  assert.deepEqual(h.tabs.get(primeId).mutedInfo, { muted: false, reason: 'user' });

  await h.remove(primeId);
  const retryAt = h.log.length;
  const retried = await h.retry();
  assert.equal(retried.ok, true, retried.reason);
  const replacementId = await until(() => h.log.slice(retryAt).find(row => row.type === 'tab' && row.value?.url === primeUrl)?.id, 'Prime retry did not reopen after confirmed closure');
  assert.notEqual(replacementId, primeId);
  await until(() => h.windows.get(replacementId).top === plan.bounds[1].top ? true : undefined, 'replacement did not use the bottom rectangle');
  assert.deepEqual(rectangle(h.windows.get(replacementId)), plan.bounds[1]);
  assert.equal(h.tabs.get(replacementId).mutedInfo.muted, true);
  assert.equal(h.log.slice(retryAt).filter(row => row.type === 'create').length, 1);
  assert.deepEqual(h.log.slice(retryAt).filter(row => row.id === topId), []);
  assert.deepEqual({ tab: h.tabs.get(topId), window: h.windows.get(topId), player: h.players.get(topId) }, top);
  const state = await h.snapshot();
  assert.equal(state.viewingSession.primeSlotId, slotId);
  assert.equal(state.pendingFeedCreations, 0);
  assert.deepEqual(Array.from(state.panes, (pane: any) => pane.tabId), [topId, replacementId]);
});

test('the regular Chrome remote reuses a preexisting Prime-first layout and its exact slot on retry', async t => {
  const options: NativeViewingOptions = { topProvider: 'primeVideo', layout: { slots: [
    { displayId: 'philips', x: 0, y: .125, width: .5, height: .25 },
    { displayId: 'philips', x: .5, y: .5, width: .5, height: .375 },
  ] } };
  const h = await emptyRemote(t, options);
  await h.supplyGuide();
  const started = await h.start();
  assert.equal(started.ok, true, started.reason);
  const prime = [...h.tabs.values()].find(tab => tab.url === primeUrl);
  const youtube = [...h.tabs.values()].find(tab => tab.url === espnUrl);
  assert(prime && youtube);
  const primeBounds = { left: -3440, top: 60, width: 1720, height: 360 };
  assert.deepEqual(rectangle(h.windows.get(prime.windowId)), primeBounds);
  assert.deepEqual(rectangle(h.windows.get(youtube.windowId)), { left: -1720, top: 600, width: 1720, height: 540 });

  const savedYoutube = structuredClone({ tab: youtube, window: h.windows.get(youtube.windowId) });
  await h.remove(prime.id);
  assert((await h.retry()).ok);
  const replacement = [...h.tabs.values()].find(tab => tab.url === primeUrl);
  assert(replacement);
  assert.notEqual(replacement.id, prime.id);
  assert.deepEqual(rectangle(h.windows.get(replacement.windowId)), primeBounds);
  assert.deepEqual({ tab: h.tabs.get(youtube.id), window: h.windows.get(youtube.windowId) }, savedYoutube);
  assert.deepEqual(h.local[NATIVE_VIEWING_KEY], options);
});

test('a previously saved program title cannot start either slot when the guide identifies it as upcoming', async t => {
  const h = await emptyRemote(t, { topProvider: 'youtubeTV', programTitle: 'Upcoming fixture listing' });
  const start = h.start();
  const helper = await until(() => [...h.tabs.values()].find(tab => tab.url?.includes('#yttv-guide-sync=')), 'no fresh guide for the saved title');
  const guide = withEspn2(h, helper.id, '', true);
  guide.guide.at(-1).programs.push({ title: 'Upcoming fixture listing', context: 'NEXT' });
  await h.observe(helper.id, { ...guide, route: 'guide' });
  await h.remove(helper.id);
  const result = await start;
  assert.equal(result.code, 'TARGET_UNAVAILABLE');
  assert.match(result.reason, /named program is on now/);
  assert(!h.log.some(row => [espnUrl, liveUrl, primeUrl].includes(row.value?.url)));
});

test('Prime placement survives unconfirmed focus while Chrome commits its detail page', async t => {
  const h = await emptyRemote(t);
  await h.supplyGuide();
  const playerStart = 'chrome-extension://' + 'a'.repeat(32) + '/player-start.html';
  let pendingRead = false;
  h.interceptTabRead(tab => {
    if (tab.url !== primeUrl) return tab;
    pendingRead = true;
    return { ...tab, url: playerStart };
  });
  const started = await h.start();
  h.interceptTabRead(undefined);
  assert(pendingRead, 'initial focus saw the still-committed preparation page');
  assert.equal(started.ok, true, started.reason);
  assert.match(started.message, /Focus the Prime Video window manually/);
  const prime = [...h.tabs.values()].find(tab => tab.url === primeUrl);
  assert(prime);
  assert.deepEqual(rectangle(h.windows.get(prime.windowId)), plan.bounds[1]);
  assert(!h.log.some(row => row.id === prime.windowId && row.value?.focused === true));
  assert((await h.retry()).ok);
  assert(h.log.some(row => row.id === prime.windowId && row.value?.focused === true));
  assert.equal(h.log.filter(row => row.type === 'create').length, 2);
});

test('saved setup can start again after the remote and both player windows close', async t => {
  const h = await emptyRemote(t);
  await h.supplyGuide();
  const started = await h.start();
  assert.equal(started.ok, true, started.reason);
  const first = await h.snapshot();
  const firstIds: number[] = Array.from(first.panes, (pane: any) => pane.tabId);
  assert.equal(firstIds.length, 2);
  for (const tabId of firstIds) await h.remove(tabId);
  await h.reopen();
  h.restartWorker();
  const { channelId, primeUrl: savedPrimeUrl, layoutId } = (await h.snapshot()).viewingSession;
  assert.deepEqual([channelId, savedPrimeUrl, layoutId], [espn.id, primeUrl, '2']);
  const restartAt = h.log.length;
  const pending = h.send({ type: 'START_SESSION', channelId, primeUrl: savedPrimeUrl, layoutId });
  assert.equal((await h.snapshot()).panes.length, 0, 'saved setup cannot open a player using cached channel metadata');
  assert(!h.log.slice(restartAt).some(row => row.value?.url === espnUrl || row.value?.url === primeUrl));
  await h.supplyGuide();
  const result = await pending;
  assert.equal(result.ok, true, result.reason);
  const reopened = await h.snapshot();
  const reopenedIds: number[] = Array.from(reopened.panes, (pane: any) => pane.tabId);
  assert.equal(reopenedIds.length, 2);
  assert(reopenedIds.every(tabId => !firstIds.includes(tabId)));
  assert.deepEqual(reopenedIds.map(tabId => h.tabs.get(tabId).url), [espnUrl, primeUrl]);
  assert.deepEqual(reopenedIds.map(tabId => rectangle(h.windows.get(tabId))), plan.bounds);
});

test('cold Pick a channel starts the selected fresh listing directly', async t => {
  const h = await emptyRemote(t);
  await h.supplyGuide();
  const launchAt = h.log.length;
  const selected = await h.send({ type: 'CREATE_PANE', channelId: espn.id });
  assert.equal(selected.ok, true, selected.reason);
  const id = await until(() => h.log.slice(launchAt).find(row => row.type === 'tab' && row.value?.url === espnUrl)?.id, 'picked channel did not navigate to ESPN2');
  h.players.get(id).playing = false;
  await h.observe(id, withEspn2(h, id, espn.id));
  assert.equal(h.log.slice(launchAt).filter(row => row.type === 'create').length, 1);
  assert.deepEqual(h.log.slice(launchAt).filter(row => row.id === id && row.value?.url).map(row => row.value.url), [espnUrl]);
  assert.equal(h.log.slice(launchAt).filter(row => row.id === id && row.type === 'playback').length, 1);
});

test('a rejected bottom placement leaves ESPN2 working and Retry only creates the missing Prime window', async t => {
  const h = await emptyRemote(t);
  await h.supplyGuide();
  h.controls.windowUpdateFails = (_, update) => update.top === plan.bounds[1].top;
  const result = await h.start();
  assert.equal(result.ok, false);
  assert.match(result.reason, /bounds/i);
  const topId = h.log.find(row => row.type === 'tab' && row.value?.url === espnUrl)?.id;
  assert(topId);
  assert.equal(h.log.some(row => row.type === 'tab' && row.value?.url === primeUrl), false);
  assert.deepEqual(rectangle(h.windows.get(topId)), plan.bounds[0]);
  const snapshot = await h.snapshot();
  assert.deepEqual(Array.from(snapshot.panes, (pane: any) => pane.tabId), [topId]);
  assert.equal(snapshot.viewingSession.canRetryPrime, true);
  assert.equal(snapshot.pendingFeedCreations, 0);

  h.controls.windowUpdateFails = undefined;
  const retryAt = h.log.length;
  const retried = await h.retry();
  assert.equal(retried.ok, true, retried.reason);
  const newPrimeId = await until(() => h.log.slice(retryAt).find(row => row.type === 'tab' && row.value?.url === primeUrl)?.id, 'Prime did not recover after the bounds failure');
  assert.deepEqual(rectangle(h.windows.get(newPrimeId)), plan.bounds[1]);
  assert.equal(h.log.slice(retryAt).filter(row => row.type === 'create').length, 1);
  assert.deepEqual(h.log.slice(retryAt).filter(row => row.id === topId), []);
});

test('a changed saved-monitor work area prevents a session launch before reserving or navigating any player', async t => {
  const h = await emptyRemote(t);
  await h.supplyGuide();
  const prior = await h.snapshot();
  h.controls.display = { ...h.controls.display!, workArea: { ...workArea, left: workArea.left + 80, width: workArea.width - 80 } };
  const launchAt = h.log.length;
  const result = await h.start();
  assert.equal(result.ok, false);
  assert.match(result.reason, /work area changed|reselect/i);
  assert.deepEqual(h.log.slice(launchAt), []);
  const state = await h.snapshot();
  assert.equal(state.panes.length, 0);
  assert.equal(state.mixed.record.revision, prior.mixed.record.revision);
});
