import test from 'node:test';
import assert from 'node:assert/strict';
import { build } from 'esbuild';
import { Window } from 'happy-dom';
import { resolve } from 'node:path';
import { areaIntent } from '../packages/quadbox/src/geometry';
import { createDemoBridge } from '../packages/ui/src/demo';
import type { DesktopSnapshot } from '../packages/ui/src/types';
import type { GuideEntry } from '../packages/core/src/index';
const bundle = build({ stdin: { contents: "export { mountRemote } from './apps/chrome-extension/src/remote.tsx'; export { act } from 'react';", resolveDir: resolve(process.cwd()), loader: 'tsx' }, bundle: true, write: false, format: 'iife', globalName: 'RemoteUI', platform: 'browser', loader: { '.css': 'empty' }, define: { 'process.env.NODE_ENV': '"development"' } });
function espn2Guide(): GuideEntry {
  const now = new Date().toISOString();
  return { channel: { id: 'yttv:espn2', name: 'ESPN2' }, observedAt: now, available: true, evidenceClass: 'LIVE',
    target: { kind: 'navigation', channelId: 'yttv:espn2', url: 'https://tv.youtube.com/watch?v=sampleESPN2', verifiedAt: now, evidenceClass: 'LIVE' } };
}
test('New show and the selected-channel picker work from an empty remote and reflect startup and capacity', async () => {
  const window = new Window({ url: 'http://127.0.0.1/', settings: { enableJavaScriptEvaluation: true, suppressInsecureJavaScriptEnvironmentWarning: true } });
  Object.defineProperty(window, 'MessageChannel', { value: class { port1 = { onmessage: null as null | (() => void) }; port2 = { postMessage: () => window.setTimeout(() => this.port1.onmessage?.(), 0) }; } });
  window.console.timeStamp = () => {};
  const commands: any[] = [];
  (window as any).chrome = { runtime: { sendMessage: async (command: any) => { commands.push(command); return { ok: true, message: 'Opening your first show.' }; } } };
  window.eval(`${(await bundle).outputFiles[0].text}\nwindow.RemoteUI = RemoteUI;`); window.document.body.innerHTML = '<div id="test-root"></div>';
  const api = (window as any).RemoteUI, bridge = createDemoBridge(), base = await bridge.getSnapshot();
  let state = { ...base, mode: 'extension' as const, panes: [] as typeof base.panes, openingDefaultShow: false };
  let listener = () => {}, dispose = () => {}; bridge.getSnapshot = () => structuredClone(state); bridge.subscribe = fn => { listener = fn; return () => {}; }; bridge.refresh = async () => { listener(); return { ok: true }; };
  const picks: string[] = [];
  bridge.refreshChannels = async () => { picks.push('refresh'); state.guide = [espn2Guide()]; listener(); return { ok: true }; };
  bridge.createPane = async channelId => { picks.push(channelId); return { ok: true }; };
  const button = (text: string) => [...window.document.querySelectorAll('button')].find(b => b.textContent === text)!;
  try {
    await api.act(async () => { dispose = api.mountRemote(window.document.getElementById('test-root'), bridge); });
    assert.equal(button('New show').disabled, false); assert.equal(button('Pick a channel').disabled, false);
    assert.equal(button('Arrange shows').disabled, false, 'layout planning is available before creating shows');
    assert.match(window.document.querySelector('.first-use')!.textContent!, /start your last channel/);
    await api.act(async () => button('Pick a channel').click());
    assert.equal(button('Choose ESPN2').disabled, false);
    await api.act(async () => button('Choose ESPN2').click());
    assert.deepEqual(picks, ['refresh', 'yttv:espn2']);
    assert.equal(window.document.activeElement, button('Pick a channel'));
    await api.act(async () => button('New show').click());
    assert.deepEqual(commands.map(c => c.type), ['NEW_SHOW']);
    state.openingDefaultShow = true; await api.act(async () => listener()); assert.equal(button('Opening…').disabled, true);
    state.openingDefaultShow = false; state.panes = [{ id: 'main', isMain: true, channelId: 'yttv:cbs', channelName: 'CBS', muted: true }]; await api.act(async () => listener());
    assert.equal(button('New show').disabled, false); assert(button('Pick a channel'));
    state.panes = [2, 3, 4].map(n => ({ id: `pane-${n}`, isMain: false, feedNumber: n, channelId: 'yttv:cbs', channelName: 'CBS', muted: true }));
    await api.act(async () => listener());
    assert.equal(window.document.querySelector('.window-count')!.textContent, '3 connected');
    assert.equal(window.document.querySelector('.window-count')!.getAttribute('title'), 'Up to 4 players');
    assert.deepEqual([...window.document.querySelectorAll('.player-state')].map(node => node.textContent!.split(' · ')[0]), ['Window 1', 'Window 2', 'Window 3']);
    assert.equal(window.document.querySelector('.first-use'), null, 'surviving players must not show empty-remote instructions');
    assert.equal(button('New show').disabled, false);
    state.panes = Array.from({ length: 4 }, (_, i) => ({ ...state.panes[0], id: i === 0 ? 'main' : `pane-${i}`, isMain: i === 0 }));
    await api.act(async () => listener()); assert.equal(button('New show').disabled, true);
  } finally { await api.act(async () => dispose()); await window.happyDOM.abort(); }
});

test('closed-window remote starts the saved ESPN2 and Prime setup once, keeps window controls available, and reuses the saved inputs', async () => {
  const window = new Window({ url: 'http://127.0.0.1/', settings: { enableJavaScriptEvaluation: true, suppressInsecureJavaScriptEnvironmentWarning: true } });
  Object.defineProperty(window, 'MessageChannel', { value: class { port1 = { onmessage: null as null | (() => void) }; port2 = { postMessage: () => window.setTimeout(() => this.port1.onmessage?.(), 0) }; } });
  window.console.timeStamp = () => {};
  const commands: Record<string, unknown>[] = [];
  const workArea = { left: -3440, top: 24, width: 3440, height: 1416 };
  const intent = areaIntent(workArea, { left: -1720, top: 24, width: 1720, height: 912 }, false, 'philips')!;
  const primeUrl = 'https://www.amazon.com/gp/video/detail/B0HNDD55JZ';
  const bridge = createDemoBridge(), base = await bridge.getSnapshot(), record = base.mixed!.record!, primeSlot = record.slots[1];
  const state: DesktopSnapshot = { ...base, mode: 'extension', workerBuild: 'worker-test', guide: [espn2Guide()], panes: [],
    workspace: { actual: [], enrolled: false, available: true, expanded: false, intent: null, notice: '', savedLayouts: { 2: { mode: 'top-bottom', intent } } } };
  let releaseStart!: (response: { ok: boolean }) => void;
  const startResult = new Promise<{ ok: boolean }>(resolveStart => { releaseStart = resolveStart; });
  let listener = () => {}, dispose = () => {};
  (window as any).chrome = { permissions: { contains: async () => true }, system: { display: { getInfo: async () => [{ id: 'philips', name: 'Philips PHL 346E2C', workArea }] } },
    runtime: { sendMessage: async (command: Record<string, unknown>) => {
      commands.push(command);
      return command.type === 'START_SESSION' ? startResult : { ok: true };
    } } };
  window.eval(`${(await bundle).outputFiles[0].text}\nwindow.RemoteUI = RemoteUI;`);
  window.document.body.innerHTML = '<div id="test-root"></div>';
  const api = (window as any).RemoteUI;
  bridge.getSnapshot = () => structuredClone(state);
  bridge.subscribe = callback => { listener = callback; return () => {}; };
  bridge.refresh = async () => { listener(); return { ok: true }; };
  bridge.queueIntent = async queueIntent => { commands.push(queueIntent); return { ok: true }; };
  const button = (label: string) => [...window.document.querySelectorAll('button')].find(element => element.textContent === label)!;
  const click = async (label: string) => {
    const control = button(label); assert(control && !control.disabled, label);
    await api.act(async () => control.click());
  };
  const input = () => window.document.querySelector<InstanceType<typeof window.HTMLInputElement>>('.session input[type=url]')!;
  const layout = () => window.document.querySelector<InstanceType<typeof window.HTMLSelectElement>>('.session select')!;
  const mount = async () => api.act(async () => { dispose = api.mountRemote(window.document.getElementById('test-root'), bridge); });
  try {
    await mount();
    assert.equal(button('Start').disabled, true);
    assert.match(layout().textContent!, /Philips PHL 346E2C · Stacked · 2 shows/);
    await click('Choose channel'); await click('Choose ESPN2');
    assert.equal(window.document.activeElement, button('ESPN2'));
    assert.equal(commands.length, 0, 'draft selection never opens a player');
    Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value')!.set!.call(input(), primeUrl);
    await api.act(async () => input().dispatchEvent(new window.Event('input', { bubbles: true })));
    layout().value = '2';
    await api.act(async () => layout().dispatchEvent(new window.Event('change', { bubbles: true })));
    assert.equal(button('Start').disabled, false);
    await api.act(async () => {
      button('Start').click();
      button('Start').click();
    });
    assert.equal(commands.length, 1);
    assert.deepEqual(JSON.parse(JSON.stringify(commands[0])), { namespace: 'yttv-desktop.v1', type: 'START_SESSION', channelId: 'yttv:espn2', primeUrl, layoutId: '2' });
    state.panes = [{ id: 'main', channelId: 'yttv:espn2', channelName: 'ESPN2', muted: true, isMain: true }];
    state.viewingSession = { channelId: 'yttv:espn2', primeUrl, layoutId: '2', starting: true };
    await api.act(async () => listener());
    assert.equal(button('Channel').disabled, false, 'Prime opening cannot disable the existing channel controls');
    state.viewingSession = { ...state.viewingSession, starting: false, primeSlotId: primeSlot.id, canRetryPrime: true };
    record.ownership.push({ slotId: primeSlot.id, service: 'prime-video', tabId: 9, windowId: 10, ordinaryUrl: primeUrl, createdHere: true });
    await api.act(async () => releaseStart({ ok: true }));
    await api.act(async () => dispose()); await mount();
    assert.match(window.document.querySelector('.session')!.textContent!, /Watch LIVE/);
    await click('Focus Prime Video');
    assert.equal(commands[1].action, 'focus'); assert.equal(commands[1].slotId, primeSlot.id);
    assert.equal(commands[1].generation, primeSlot.generation);
    assert.equal(button('Retry Prime Video'), undefined, 'a surviving window offers focus');
    record.ownership = [];
    state.viewingSession.primeSlotId = undefined;
    await api.act(async () => listener());
    await click('Retry Prime Video');
    assert.equal(commands[2].type, 'RETRY_SESSION_PRIME');
    state.panes = [{ id: 'prime', service: 'prime-video', channelId: 'native-video', channelName: 'Prime Video', muted: true }];
    state.viewingSession = { ...state.viewingSession, canRetryTop: true, primeSlotId: primeSlot.id };
    record.ownership.push({ slotId: primeSlot.id, service: 'prime-video', tabId: 9, windowId: 10, ordinaryUrl: primeUrl, createdHere: true });
    await api.act(async () => listener());
    await click('Retry YouTube TV');
    assert.deepEqual(commands[3], commands[0], 'retry fills the missing top slot using the original session inputs');
    assert.match(window.document.body.textContent!, /Remote build source · Worker build worker-test/);
    state.panes = []; record.ownership = [];
    state.viewingSession = { channelId: 'yttv:espn2', primeUrl, layoutId: '2', starting: false };
    await api.act(async () => dispose()); await mount();
    assert.equal(input().value, primeUrl);
    assert.equal(layout().value, '2');
    assert(button('ESPN2'));
    assert.equal(button('Start').disabled, false, 'the saved session is ready from closed windows');
    assert.equal(commands.length, 4, 'neither reopen launched a window');
  } finally { await api.act(async () => dispose()); await window.happyDOM.abort(); }
});

test('compact remote reconnects snapshot, separates focus/audio, searches with keyboard-accessible controls and cancels area without writes', async () => {
  const window = new Window({ url: 'http://127.0.0.1/', settings: { enableJavaScriptEvaluation: true, suppressInsecureJavaScriptEnvironmentWarning: true } });
  Object.defineProperty(window, 'MessageChannel', { value: class { port1 = { onmessage: null as null | (() => void) }; port2 = { postMessage: () => window.setTimeout(() => this.port1.onmessage?.(), 0) }; } });
  window.console.timeStamp = () => {};
  Object.assign(window.screen, { availWidth: 1440, availHeight: 900, availLeft: -1440, availTop: 30 });
  const commands: any[] = []; let refuseArea = false;
  (window as any).chrome = { runtime: { sendMessage: async (c: any) => { commands.push(c); return refuseArea && c.type === 'SET_TV_AREA' ? { ok: false, reason: 'Area could not be saved.' } : { ok: true }; } }, permissions: { request: async () => { commands.push('permission'); return false; } } };
  window.eval(`${(await bundle).outputFiles[0].text}\nwindow.RemoteUI = RemoteUI;`);
  window.document.body.innerHTML = '<div id="test-root"></div>';
  const api = (window as any).RemoteUI, bridge = createDemoBridge(), base = await bridge.getSnapshot(), calls: string[] = [];
  bridge.getSnapshot = async () => ({ ...base, mode: 'extension', panes: [{ id: 'main', isMain: true, channelId: base.guide[0].channel.id, channelName: 'Original player', muted: true, volume: .37 }], activePaneId: 'main' });
  bridge.focusPane = async id => { calls.push(`focus:${id}`); return { ok: true }; };
  bridge.selectPane = async id => { calls.push(`audio:${id}`); return { ok: true }; };
  let dispose: () => void = () => {};
  const click = async (text: string) => { const button = [...window.document.querySelectorAll('button')].find(b => b.textContent === text)!; assert(button); await api.act(async () => button.click()); };
  try {
    await api.act(async () => { dispose = api.mountRemote(window.document.getElementById('test-root'), bridge); });
    assert.match(window.document.body.textContent!, /1 connected/); assert.equal(commands.length, 0);
    await click('Focus'); assert.deepEqual(calls, ['focus:main']); await click('Pick a channel');
    const search = window.document.querySelector('input[type=search]')!;
    Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value')!.set!.call(search, 'nonmatching channel');
    await api.act(async () => search.dispatchEvent(new window.Event('input', { bubbles: true })));
    assert.match(window.document.body.textContent!, /No available matches yet/); assert(window.document.querySelector('[aria-label="Content picker"]'));
    await click('TV area'); assert.equal(window.document.querySelectorAll('input[type=number]').length, 4);
    assert.equal(window.document.activeElement?.textContent, 'Cancel');
    assert(window.document.querySelector('[role=dialog]'));
    await click('Cancel'); assert.equal(commands.length, 0);
    assert.equal(window.document.activeElement?.textContent, 'TV area');
    await click('TV area');
    await click('Apply and start workspace');
    assert.deepEqual(commands.map(c => c.command?.type ?? c.type), ['SET_TV_AREA', 'START_WORKSPACE']);
    assert.equal(window.document.querySelector('[role=dialog]'), null); commands.length = 0;
    refuseArea = true; await click('TV area'); await click('Apply and start workspace');
    assert.deepEqual(commands.map(c => c.command?.type ?? c.type), ['SET_TV_AREA']);
    assert(window.document.querySelector('[role=dialog]')); assert.match(window.document.body.textContent!, /Area could not be saved/);
    await click('Cancel'); commands.length = 0; refuseArea = false;
    await click('TV area'); await click('Choose monitor'); assert.deepEqual(commands, ['permission']); assert.match(window.document.body.textContent!, /denied/);
    await click('Cancel'); await api.act(async () => dispose());
    await api.act(async () => { dispose = api.mountRemote(window.document.getElementById('test-root'), bridge); });
    assert.match(window.document.body.textContent!, /Original player/); assert.equal(calls.filter(x => x.startsWith('audio')).length, 0);
    await api.act(async () => dispose());
    const monitorWork = { left: -1007, top: -1410, width: 3440, height: 1410 };
    const custom = { left: -900, top: -1350, width: 3200, height: 1280 };
    const intent = areaIntent(monitorWork, custom, false, 'saved-monitor')!;
    (window as any).chrome.permissions.contains = async () => true;
    (window as any).chrome.system = { display: { getInfo: async () => [{ id: 'first', name: 'Monitor', workArea: { left: 0, top: 30, width: 1440, height: 900 } }, { id: 'saved-monitor', name: 'Monitor', workArea: monitorWork }] } };
    bridge.getSnapshot = async () => ({ ...base, workspace: { available: true, enrolled: false, expanded: false, actual: [], notice: 'Saved area', intent }, panes: [{ id: 'main', isMain: true, channelId: base.guide[0].channel.id, channelName: 'Original player', muted: true }], activePaneId: 'main' });
    await api.act(async () => { dispose = api.mountRemote(window.document.getElementById('test-root'), bridge); });
    commands.length = 0; await click('TV area');
    const values = () => [...window.document.querySelectorAll('input[type=number]')].map(x => Number((x as any).value));
    assert.deepEqual(values(), [-900, -1350, 3200, 1280], 'opening editor retains saved monitor and custom rectangle');
    assert.equal((window.document.querySelector('[role=dialog] select') as any).value, '1');
    assert.match(window.document.body.textContent!, /Monitor 2/); assert.deepEqual(commands, [], 'granted display read requests no permission or writes');
    await click('Cancel'); await click('TV area'); await click('Apply');
    const applied = JSON.parse(JSON.stringify(commands))[0]; assert.equal(applied.displayId, 'saved-monitor'); assert.deepEqual(applied.area, custom);
    assert.equal(commands.length, 1);
    commands.length = 0; (window as any).chrome.permissions.contains = async () => false;
    await click('TV area'); assert.deepEqual(values(), [-900, -1350, 3200, 1280]);
    assert.match(window.document.body.textContent!, /Saved monitor unavailable/); await click('Cancel'); assert.deepEqual(commands, []);

  } finally { await api.act(async () => dispose()); await window.happyDOM.abort(); }
});

test('remote keeps picker drafts and focus, uses observed playback toggles, and retains failures separately from success', async () => {
  const window = new Window({ url: 'http://127.0.0.1/', settings: { enableJavaScriptEvaluation: true, suppressInsecureJavaScriptEnvironmentWarning: true } });
  Object.defineProperty(window, 'MessageChannel', { value: class { port1 = { onmessage: null as null | (() => void) }; port2 = { postMessage: () => window.setTimeout(() => this.port1.onmessage?.(), 0) }; } });
  window.console.timeStamp = () => {};
  const successTimers: (() => void)[] = [], originalTimer = window.setTimeout.bind(window);
  window.setTimeout = ((fn: any, delay?: number, ...args: any[]) => { if (delay === 5000) successTimers.push(fn); return originalTimer(fn, delay, ...args); }) as typeof window.setTimeout;
  window.eval(`${(await bundle).outputFiles[0].text}\nwindow.RemoteUI = RemoteUI;`);
  window.document.body.innerHTML = '<div id="test-root"></div>';
  const api = (window as any).RemoteUI, bridge = createDemoBridge(), base = await bridge.getSnapshot();
  let state = { ...base, audioError: 'Native audio connection unavailable.', panes: [{ id: 'main', isMain: true, channelId: 'fixture-channel:espn', channelName: 'ESPN', muted: true, volume: .37, playbackState: 'paused' as 'paused' | 'playing' | 'unavailable' }] };
  let listener = () => {}, dispose = () => {}; const playback: boolean[] = [];
  bridge.getSnapshot = () => structuredClone(state);
  bridge.subscribe = fn => { listener = fn; return () => {}; };
  bridge.refresh = async () => { listener(); return { ok: true }; };
  bridge.setPlayback = async (_, playing) => { playback.push(playing); state.panes[0].playbackState = playing ? 'playing' : 'paused'; return { ok: true, message: 'Playback updated.' }; };
  bridge.setPaneAudio = async () => ({ ok: false, reason: 'Synthetic audio refusal. Use native controls.' });
  bridge.duplicatePane = async () => ({ ok: true, message: 'Window added.' });
  const button = (text: string) => [...window.document.querySelectorAll('button')].find(b => b.textContent === text)!;
  const click = async (text: string) => { assert(button(text)); await api.act(async () => button(text).click()); };
  try {
    await api.act(async () => { dispose = api.mountRemote(window.document.getElementById('test-root'), bridge); });
    assert.equal(button('Pause'), undefined, 'observed paused state needs only Play');
    await click('Play'); assert.equal(button('Play'), undefined); assert(button('Pause')); assert.deepEqual(playback, [true]);
    assert.match(window.document.querySelector('[role=alert]')!.textContent!, /Native audio connection unavailable/, 'routine success cannot hide audio errors');
    await api.act(async () => successTimers.at(-1)!()); assert.equal(window.document.querySelector('.feedback.success'), null);
    await click('Enable audio'); assert.match(window.document.querySelector('.feedback.error')!.textContent!, /Synthetic audio refusal/);
    const timerCount = successTimers.length; await api.act(async () => listener()); assert.equal(successTimers.length, timerCount, 'failures are not automatically dismissed');
    await click('Pick a channel'); const search = window.document.querySelector('input[type=search]')!;
    assert.equal(window.document.activeElement, search);
    Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value')!.set!.call(search, 'ESPN');
    await api.act(async () => search.dispatchEvent(new window.Event('input', { bubbles: true })));
    await api.act(async () => listener()); assert.equal((search as any).value, 'ESPN'); assert.equal(window.document.activeElement, search);
    await api.act(async () => search.dispatchEvent(new window.KeyboardEvent('keydown', { key: 'Escape', bubbles: true })));
    assert.equal(window.document.querySelector('[aria-label="Content picker"]'), null); assert.equal(window.document.activeElement, button('Pick a channel'));
    await click('Pick a channel'); await click('Add current Original · ESPN'); assert.equal(window.document.activeElement, button('Pick a channel'), 'successful asynchronous choice restores trigger focus after busy clears');
    state.panes[0].playbackState = 'unavailable'; await api.act(async () => listener()); assert(button('Play')); assert(button('Pause'), 'unknown state keeps both native action choices');
  } finally { await api.act(async () => dispose()); await window.happyDOM.abort(); }
});

test('layout setup gives simple steps, supports all counts and sends full-size drawing to the chosen monitor', async () => {
  const window = new Window({ url: 'http://127.0.0.1/', settings: { enableJavaScriptEvaluation: true, suppressInsecureJavaScriptEnvironmentWarning: true } });
  Object.defineProperty(window, 'MessageChannel', { value: class { port1 = { onmessage: null as null | (() => void) }; port2 = { postMessage: () => window.setTimeout(() => this.port1.onmessage?.(), 0) }; } });
  window.console.timeStamp = () => {}; Object.assign(window.screen, { availWidth: 1920, availHeight: 1040, availLeft: 0, availTop: 30 });
  const commands: any[] = [], work = { left: 0, top: 30, width: 1920, height: 1040 };
  (window as any).chrome = { runtime: { sendMessage: async (c: any) => { commands.push(c); return { ok: true }; } }, permissions: { contains: async () => true, request: async () => true }, system: { display: { getInfo: async () => [{ id: 'monitor', name: 'Chosen display', workArea: work }] } } };
  window.eval(`${(await bundle).outputFiles[0].text}\nwindow.RemoteUI = RemoteUI;`); window.document.body.innerHTML = '<div id="test-root"></div>';
  const api = (window as any).RemoteUI, bridge = createDemoBridge(), base = await bridge.getSnapshot();
  let state = { ...base, workspace: { intent: null as ReturnType<typeof areaIntent>, layout: 'auto' as 'auto' | 'top-bottom', enrolled: false, expanded: false, notice: '', actual: [] }, unassignedPlayers: [{ tabId: 8, label: 'Intended existing show' }], panes: [{ id: 'main', isMain: true, channelId: 'original', channelName: 'Original', muted: true }] };
  let listener = () => {}, dispose = () => {}; bridge.getSnapshot = () => structuredClone(state); bridge.subscribe = fn => { listener = fn; return () => {}; }; bridge.refresh = async () => { listener(); return { ok: true }; };
  const button = (text: string) => [...window.document.querySelectorAll('button')].find(b => b.textContent === text)!;
  const click = async (text: string) => { assert(button(text)); await api.act(async () => button(text).click()); };
  try {
    await api.act(async () => { dispose = api.mountRemote(window.document.getElementById('test-root'), bridge); });
    await click('Arrange shows'); assert.equal(window.document.activeElement?.textContent, 'Cancel');
    await api.act(async () => window.dispatchEvent(new window.KeyboardEvent('keydown', { key: 'Tab', shiftKey: true, cancelable: true })));
    assert.equal(window.document.activeElement?.textContent, 'Use small preview instead', 'closed preview fields stay out of the modal tab order');
    await api.act(async () => window.dispatchEvent(new window.KeyboardEvent('keydown', { key: 'Tab', cancelable: true })));
    assert.equal(window.document.activeElement?.textContent, 'Cancel');
    assert.equal(button('Save layout').disabled, true); assert.equal(window.document.querySelectorAll('.slot-preview').length, 0, 'first use has no assumed full-monitor rectangle');
    await api.act(async () => window.dispatchEvent(new window.KeyboardEvent('keydown', { key: 'Escape' })));
    assert.equal(window.document.querySelector('[role=dialog]'), null); assert.equal(window.document.activeElement, button('Arrange shows')); assert.equal(commands.length, 0);
    await click('Arrange shows'); await click('Choose monitor');
    assert.equal(button('Save layout').disabled, true, 'monitor selection alone does not assume full screen');
    const layout = window.document.querySelector('select[aria-label="Show layout"]')!;
    (layout as any).value = 'top-bottom'; await api.act(async () => layout.dispatchEvent(new window.Event('change', { bubbles: true })));
    const count = window.document.querySelector('select[aria-label="Number of shows"]')!;
    (count as any).value = '2'; await api.act(async () => count.dispatchEvent(new window.Event('change', { bubbles: true })));
    assert.deepEqual([...window.document.querySelectorAll('.setup-step')].map(e => e.textContent), ['1. Choose your layout', '2. Choose your monitor', '3. Draw and save']);
    (window.document.querySelector('.mini-area-editor summary') as any).click();
    const values = [900, 100, 1000, 950], inputs = [...window.document.querySelectorAll('input[type=number]')];
    for (const [i, input] of inputs.entries()) { Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value')!.set!.call(input, String(values[i])); await api.act(async () => input.dispatchEvent(new window.Event('input', { bubbles: true }))); }
    assert.deepEqual([...window.document.querySelectorAll('.slot-preview')].map(e => e.textContent), ['Show 1', 'Show 2']);
    assert.equal(button('Save layout').disabled, false); await click('Save layout');
    assert.deepEqual(commands.map(c => c.type), ['SET_TV_AREA', 'APPLY_LAYOUT']); assert.equal(commands[0].layout, 'top-bottom'); assert.equal(commands[0].displayId, 'monitor'); assert.equal(commands[1].type, 'APPLY_LAYOUT');
    assert.equal(window.document.querySelector('[aria-label="Content picker"]'), null, 'existing players are offered for connection before Add');
    state.workspace.intent = areaIntent(work, { left: 900, top: 100, width: 1000, height: 950 }, true, 'monitor'); state.workspace.layout = 'top-bottom'; await api.act(async () => listener());
    commands.length = 0; await click('Arrange shows'); assert.deepEqual(commands.map(c => c.type), ['APPLY_LAYOUT']);
    await click('Connect'); assert.equal(commands.at(-1).type, 'CONNECT_PANE'); assert.equal(commands.at(-1).tabId, 8);
    state.unassignedPlayers = []; state.panes.push({ id: 'connected-8', isMain: false, channelId: 'second', channelName: 'Second', muted: true }); await api.act(async () => listener());
    commands.length = 0; await click('Arrange shows'); assert.deepEqual(commands.map(c => c.type), ['APPLY_LAYOUT']); assert.equal(window.document.querySelector('[role=dialog]'), null);
    assert.match(window.document.querySelector('.window-cards')!.textContent!, /Top · Original.*Bottom · /s);
    await click('Set TV area');
    const countAgain = window.document.querySelector('select[aria-label="Number of shows"]')!;
    const layoutAgain = window.document.querySelector('select[aria-label="Show layout"]')!;
    (countAgain as any).value = '4'; await api.act(async () => countAgain.dispatchEvent(new window.Event('change', { bubbles: true })));
    (layoutAgain as any).value = 'custom'; await api.act(async () => layoutAgain.dispatchEvent(new window.Event('change', { bubbles: true })));
    commands.length = 0; await click('Draw on monitor');
    assert.equal(commands[0].type, 'OPEN_AREA_PICKER'); assert.equal(commands[0].count, 4); assert.equal(commands[0].mode, 'custom'); assert.equal(commands[0].displayId, 'monitor');
    assert.equal(window.document.querySelector('[role=dialog]'), null);
    await api.act(async () => dispose()); commands.length = 0; await api.act(async () => { dispose = api.mountRemote(window.document.getElementById('test-root'), bridge); }); assert.equal(commands.length, 0);
  } finally { await api.act(async () => dispose()); await window.happyDOM.abort(); }
});

test('queue editing is keyboard accessible, preserves focus after removal, requires replacement choice and reports unavailable storage honestly', async () => {
  const window = new Window({ url: 'http://127.0.0.1/', settings: { enableJavaScriptEvaluation: true, suppressInsecureJavaScriptEnvironmentWarning: true } });
  Object.defineProperty(window, 'MessageChannel', { value: class { port1 = { onmessage: null as null | (() => void) }; port2 = { postMessage: () => window.setTimeout(() => this.port1.onmessage?.(), 0) }; } });
  window.console.timeStamp = () => {};
  window.eval(`${(await bundle).outputFiles[0].text}\nwindow.RemoteUI = RemoteUI;`);
  window.document.body.innerHTML = '<div id="test-root" style="width:320px"></div>';
  const api = (window as any).RemoteUI, bridge = createDemoBridge();
  let dispose = () => {};
  const click = async (text: string) => { const b = [...window.document.querySelectorAll('button')].find(b => b.textContent === text)!; assert(b); assert(!b.disabled); await api.act(async () => b.click()); };
  try {
    await api.act(async () => { dispose = api.mountRemote(window.document.getElementById('test-root'), bridge); });
    assert.match(window.document.body.textContent!, /No videos queued/);
    await click('Add to queue'); await click('Add to queue');
    assert.equal(window.document.querySelectorAll('.mixed-queue li').length, 2);
    await click('Down'); await click('Edit');
    assert.equal(window.document.activeElement?.tagName, 'SELECT');
    await click('Cancel edit'); await click('Remove');
    assert.equal(window.document.activeElement?.textContent, 'Queue (1/100)');
    await click('Play next'); assert.match(window.document.querySelector('.mixed-queue [role=alert]')!.textContent!, /Fixture preview only/);
    await api.act(async () => dispose());
    const state = await bridge.getSnapshot();
    state.mixed!.record!.ownership = state.mixed!.record!.slots.map((s, index) => ({ slotId: s.id, service: 'yttv', tabId: index + 1, windowId: index + 1, ordinaryUrl: 'about:blank', createdHere: true }));
    bridge.getSnapshot = () => state;
    await api.act(async () => { dispose = api.mountRemote(window.document.getElementById('test-root'), bridge); });
    const select = window.document.querySelector('[aria-label="Queue destination"]')! as any;
    assert.equal(select.value, ''); assert.match(select.textContent, /Choose a replacement/);
    assert.equal([...window.document.querySelectorAll('button')].find(b => b.textContent === 'Play next')!.disabled, true);
    await api.act(async () => dispose());
    state.mixed = { writable: false, error: 'Saved queue unavailable.', states: {} };
    await api.act(async () => { dispose = api.mountRemote(window.document.getElementById('test-root'), bridge); });
    assert.match(window.document.querySelector('.mixed-queue [role=alert]')!.textContent!, /unavailable/);
    assert.doesNotMatch(window.document.querySelector('.mixed-queue')!.textContent!, /No videos queued/);
  } finally { await api.act(async () => dispose()); await window.happyDOM.abort(); }
});

test('YouTube enable is a direct permission gesture; denial retains queue and unavailable controls expose native fallback', async () => {
  const window = new Window({ url: 'http://127.0.0.1/', settings: { enableJavaScriptEvaluation: true, suppressInsecureJavaScriptEnvironmentWarning: true } });
  Object.defineProperty(window, 'MessageChannel', { value: class { port1 = { onmessage: null as null | (() => void) }; port2 = { postMessage: () => window.setTimeout(() => this.port1.onmessage?.(), 0) }; } });
  window.console.timeStamp = () => {};
  let granted = false; const requests: any[] = [], commands: any[] = [];
  (window as any).chrome = { permissions: { request: (request: any) => { requests.push(request); return Promise.resolve(granted); } }, runtime: { sendMessage: async (c: any) => { commands.push(c); return { ok: true }; } } };
  window.eval(`${(await bundle).outputFiles[0].text}\nwindow.RemoteUI = RemoteUI;`); window.document.body.innerHTML = '<div id="test-root"></div>';
  const api = (window as any).RemoteUI, bridge = createDemoBridge(), base = await bridge.getSnapshot();
  let state = { ...base, youtubeEnabled: false, youtubeCandidates: [{ tabId: 55, label: 'Native YouTube' }], panes: [{ id: 'main', channelId: 'abcdefghijk', channelName: 'YouTube', service: 'youtube' as const, muted: null, providerCapabilities: null }] };
  let listener = () => {}, dispose = () => {}; bridge.getSnapshot = () => structuredClone(state); bridge.subscribe = fn => { listener = fn; return () => {}; }; bridge.refresh = async () => { state.youtubeEnabled = granted; listener(); return { ok: true }; };
  const button = (text: string) => [...window.document.querySelectorAll('button')].find(b => b.textContent === text)!;
  try {
    await api.act(async () => { dispose = api.mountRemote(window.document.getElementById('test-root'), bridge); });
    const before = JSON.stringify(state.mixed);
    await api.act(async () => button('Enable YouTube').click());
    assert.deepEqual(JSON.parse(JSON.stringify(requests)), [{ permissions: ['scripting'], origins: ['https://www.youtube.com/*'] }]);
    assert.match(window.document.body.textContent, /access denied/); assert.equal(JSON.stringify(state.mixed), before);
    assert.equal(button('Play').disabled, true); assert.equal(button('Enable audio').disabled, true); assert.equal(button('Native player').disabled, false);
    granted = true; await api.act(async () => button('Enable YouTube').click()); assert.equal(button('Enable YouTube'), undefined);
    await api.act(async () => button('Connect Native YouTube').click()); assert.equal(commands.at(-1).type, 'CONNECT_YOUTUBE'); assert.equal(commands.at(-1).tabId, 55);
  } finally { await api.act(async () => dispose()); await window.happyDOM.abort(); }
});

test('Prime Video enable is a direct permission gesture; denial retains queue and unavailable controls expose native fallback', async () => {
  const window = new Window({ url: 'http://127.0.0.1/', settings: { enableJavaScriptEvaluation: true, suppressInsecureJavaScriptEnvironmentWarning: true } });
  Object.defineProperty(window, 'MessageChannel', { value: class { port1 = { onmessage: null as null | (() => void) }; port2 = { postMessage: () => window.setTimeout(() => this.port1.onmessage?.(), 0) }; } });
  window.console.timeStamp = () => {};
  let granted = false; const requests: any[] = [], commands: any[] = [];
  (window as any).chrome = { permissions: { request: (request: any) => { requests.push(request); return Promise.resolve(granted); } }, runtime: { sendMessage: async (c: any) => { commands.push(c); return { ok: true }; } } };
  window.eval(`${(await bundle).outputFiles[0].text}\nwindow.RemoteUI = RemoteUI;`); window.document.body.innerHTML = '<div id="test-root"></div>';
  const api = (window as any).RemoteUI, bridge = createDemoBridge(), base = await bridge.getSnapshot();
  let state = { ...base, primeVideoEnabled: false, primeVideoCandidates: [{ tabId: 55, label: 'Native Prime Video' }], panes: [{ id: 'main', channelId: 'abcdefghijk', channelName: 'Prime Video', service: 'prime-video' as const, muted: null, providerCapabilities: null }] };
  let listener = () => {}, dispose = () => {}; bridge.getSnapshot = () => structuredClone(state); bridge.subscribe = fn => { listener = fn; return () => {}; }; bridge.refresh = async () => { state.primeVideoEnabled = granted; listener(); return { ok: true }; };
  const button = (text: string) => [...window.document.querySelectorAll('button')].find(b => b.textContent === text)!;
  try {
    await api.act(async () => { dispose = api.mountRemote(window.document.getElementById('test-root'), bridge); });
    const before = JSON.stringify(state.mixed);
    await api.act(async () => button('Enable Prime Video').click());
    assert.deepEqual(JSON.parse(JSON.stringify(requests)), [{ permissions: ['scripting'], origins: ['https://www.primevideo.com/*'] }]);
    assert.match(window.document.body.textContent, /access denied/); assert.equal(JSON.stringify(state.mixed), before);
    assert.equal(button('Play').disabled, true); assert.equal(button('Enable audio').disabled, true); assert.equal(button('Native player').disabled, false);
    granted = true; await api.act(async () => button('Enable Prime Video').click()); assert.equal(button('Enable Prime Video'), undefined);
    await api.act(async () => button('Connect Native Prime Video').click()); assert.equal(commands.at(-1).type, 'CONNECT_PRIME_VIDEO'); assert.equal(commands.at(-1).tabId, 55);
  } finally { await api.act(async () => dispose()); await window.happyDOM.abort(); }
});

test('Netflix enable is a direct permission gesture; denial retains queue and unavailable controls expose native fallback', async () => {
  const window = new Window({ url: 'http://127.0.0.1/', settings: { enableJavaScriptEvaluation: true, suppressInsecureJavaScriptEnvironmentWarning: true } });
  Object.defineProperty(window, 'MessageChannel', { value: class { port1 = { onmessage: null as null | (() => void) }; port2 = { postMessage: () => window.setTimeout(() => this.port1.onmessage?.(), 0) }; } });
  window.console.timeStamp = () => {};
  let granted = false; const requests: any[] = [], commands: any[] = [];
  (window as any).chrome = { permissions: { request: (request: any) => { requests.push(request); return Promise.resolve(granted); } }, runtime: { sendMessage: async (c: any) => { commands.push(c); return { ok: true }; } } };
  window.eval(`${(await bundle).outputFiles[0].text}\nwindow.RemoteUI = RemoteUI;`); window.document.body.innerHTML = '<div id="test-root"></div>';
  const api = (window as any).RemoteUI, bridge = createDemoBridge(), base = await bridge.getSnapshot();
  let state = { ...base, netflixEnabled: false, netflixCandidates: [{ tabId: 55, label: 'Native Netflix' }], panes: [{ id: 'main', channelId: 'abcdefghijk', channelName: 'Netflix', service: 'netflix' as const, muted: null, providerCapabilities: null }] };
  let listener = () => {}, dispose = () => {}; bridge.getSnapshot = () => structuredClone(state); bridge.subscribe = fn => { listener = fn; return () => {}; }; bridge.refresh = async () => { state.netflixEnabled = granted; listener(); return { ok: true }; };
  const button = (text: string) => [...window.document.querySelectorAll('button')].find(b => b.textContent === text)!;
  try {
    await api.act(async () => { dispose = api.mountRemote(window.document.getElementById('test-root'), bridge); });
    const before = JSON.stringify(state.mixed);
    await api.act(async () => button('Enable Netflix').click());
    assert.deepEqual(JSON.parse(JSON.stringify(requests)), [{ permissions: ['scripting'], origins: ['https://www.netflix.com/*'] }]);
    assert.match(window.document.body.textContent, /access denied/); assert.equal(JSON.stringify(state.mixed), before);
    assert.equal(button('Play').disabled, true); assert.equal(button('Enable audio').disabled, true); assert.equal(button('Native player').disabled, false);
    granted = true; await api.act(async () => button('Enable Netflix').click()); assert.equal(button('Enable Netflix'), undefined);
    await api.act(async () => button('Connect Native Netflix').click()); assert.equal(commands.at(-1).type, 'CONNECT_NETFLIX'); assert.equal(commands.at(-1).tabId, 55);
  } finally { await api.act(async () => dispose()); await window.happyDOM.abort(); }
});

test('interrupted opening is recoverable above collapsed extras and does not count unconnected players', async () => {
  const window = new Window({ url: 'http://127.0.0.1/', settings: { enableJavaScriptEvaluation: true, suppressInsecureJavaScriptEnvironmentWarning: true } });
  Object.defineProperty(window, 'MessageChannel', { value: class { port1 = { onmessage: null as null | (() => void) }; port2 = { postMessage: () => window.setTimeout(() => this.port1.onmessage?.(), 0) }; } });
  window.console.timeStamp = () => {};
  window.eval(`${(await bundle).outputFiles[0].text}\nwindow.RemoteUI = RemoteUI;`);
  window.document.body.innerHTML = '<div id="test-root"></div>';
  const api = (window as any).RemoteUI, bridge = createDemoBridge(), state = await bridge.getSnapshot();
  state.panes = []; state.openPlayerWindowCount = 2; state.originalMissing = true;
  state.originalCandidates = [{ tabId: 8, label: 'Existing game' }];
  state.unassignedPlayers = [{ tabId: 8, label: 'Existing game' }, { tabId: 9, label: 'Another game' }];
  const record = state.mixed!.record!, slot = record.slots[0];
  record.claims.push({ source: 'legacy', operationId: crypto.randomUUID(), requestId: crypto.randomUUID(), slotId: slot.id, generation: slot.generation, phase: 'claimed' });
  state.pendingFeedCreations = 1; // Capacity reservation is not proof an opening is still running.
  const intents: any[] = []; let fail = true;
  bridge.getSnapshot = () => structuredClone(state);
  bridge.queueIntent = async intent => {
    intents.push(intent);
    if (fail) return { ok: false, reason: 'That window is still open.' };
    record.claims = []; state.pendingFeedCreations = 0; return { ok: true };
  };
  let dispose = () => {};
  const button = (text: string) => [...window.document.querySelectorAll('button')].find(b => b.textContent === text)!;
  try {
    await api.act(async () => { dispose = api.mountRemote(window.document.getElementById('test-root'), bridge); });
    assert.equal(window.document.querySelector('.window-count')!.textContent, '0 connected · 2 found');
    assert.equal((window.document.querySelector('.queue-tools') as any).open, false);
    assert.equal(window.document.querySelector('[aria-label="Existing windows"]'), null, 'no duplicate disabled connection list');
    const recovery = window.document.querySelector('.launch-recovery')!;
    assert.equal(recovery.closest('details'), null);
    assert(recovery.compareDocumentPosition(window.document.querySelector('.existing-players')!) & 4, 'recovery precedes original choice');
    assert.equal(button('New show').disabled, true); assert.equal(button('Connect').disabled, true);
    await api.act(async () => button('I closed the interrupted window').click());
    assert.match(recovery.textContent!, /still open/); assert.equal(record.claims.length, 1);
    assert.equal(intents[0].action, 'confirm-closed'); assert.equal(intents[0].slotId, slot.id); assert.equal(intents[0].revision, record.revision); assert.equal(intents[0].generation, slot.generation);
    fail = false; await api.act(async () => button('I closed the interrupted window').click());
    assert.equal(window.document.querySelector('.launch-recovery'), null);
    assert.equal(button('New show').disabled, false); assert.equal(button('Connect').disabled, false);
    assert.equal((window.document.querySelector('.queue-tools') as any).open, false, 'recovery never requires opening service setup');
  } finally { await api.act(async () => dispose()); await window.happyDOM.abort(); }
});

test('all detected players are visible and Connect all chooses the original then connects the others before saving positions', async () => {
  const window = new Window({ url: 'http://127.0.0.1/', settings: { enableJavaScriptEvaluation: true, suppressInsecureJavaScriptEnvironmentWarning: true } });
  Object.defineProperty(window, 'MessageChannel', { value: class { port1 = { onmessage: null as null | (() => void) }; port2 = { postMessage: () => window.setTimeout(() => this.port1.onmessage?.(), 0) }; } });
  window.console.timeStamp = () => {};
  window.eval(`${(await bundle).outputFiles[0].text}\nwindow.RemoteUI = RemoteUI;`); window.document.body.innerHTML = '<div id="test-root"></div>';
  const api = (window as any).RemoteUI, bridge = createDemoBridge(), state = await bridge.getSnapshot(), calls: any[] = [];
  state.panes = []; state.originalMissing = true; state.unassignedPlayers = [{ tabId: 8, label: 'First game' }, { tabId: 9, label: 'Second game' }]; state.originalCandidates = [...state.unassignedPlayers];
  let listener = () => {}, dispose = () => {};
  bridge.getSnapshot = () => structuredClone(state); bridge.subscribe = fn => { listener = fn; return () => {}; }; bridge.refresh = async () => { listener(); return { ok: true }; };
  (window as any).chrome = { permissions: { request: async (r: any) => { calls.push(r); return true; } }, runtime: { sendMessage: async (c: any) => {
    calls.push(c);
    if (c.type === 'CHOOSE_MAIN' || c.type === 'CONNECT_PANE') { state.panes.push({ id: c.type === 'CHOOSE_MAIN' ? 'main' : 'second', tabId: c.tabId, channelId: 'test', channelName: 'Game', muted: true }); state.unassignedPlayers = state.unassignedPlayers!.filter(p => p.tabId !== c.tabId); state.originalCandidates = []; }
    return { ok: true };
  } } };
  const button = (text: string) => [...window.document.querySelectorAll('button')].find(b => b.textContent === text)!;
  try {
    await api.act(async () => { dispose = api.mountRemote(window.document.getElementById('test-root'), bridge); });
    assert.equal(window.document.querySelectorAll('.existing-player').length, 2);
    assert.equal(window.document.querySelector('.existing-players select'), null, 'both players are visible without opening a dropdown');
    assert.equal(button('Save current positions').disabled, true); assert.equal(button('Set TV area').closest('details'), null);
    await api.act(async () => button('Connect all').click());
    assert.deepEqual(calls.map(c => c.type ?? c.permissions[0]), ['scripting', 'CHOOSE_MAIN', 'CONNECT_PANE']);
    assert.equal(calls[1].tabId, 8); assert.equal(calls[2].tabId, 9);
    assert.equal(window.document.querySelectorAll('.existing-player').length, 0);
    assert.equal(button('Save current positions').disabled, false);
    await api.act(async () => button('Save current positions').click());
    assert.deepEqual(calls.slice(-2).map(c => c.type ?? c.permissions[0]), ['system.display', 'SAVE_CURRENT_LAYOUT']);
  } finally { await api.act(async () => dispose()); await window.happyDOM.abort(); }
});

test('remote automatically detects on mount, reports failure without a retry loop and retries on a direct gesture', async () => {
  const window = new Window({ url:'http://127.0.0.1/',settings:{enableJavaScriptEvaluation:true,suppressInsecureJavaScriptEnvironmentWarning:true} });
  Object.defineProperty(window,'MessageChannel',{value:class {port1={onmessage:null as null|(()=>void)};port2={postMessage:()=>window.setTimeout(()=>this.port1.onmessage?.(),0)};}});
  window.console.timeStamp=()=>{};
  window.eval(`${(await bundle).outputFiles[0].text}\nwindow.RemoteUI=RemoteUI;`);window.document.body.innerHTML='<div id="test-root"></div>';
  const api=(window as any).RemoteUI, bridge=createDemoBridge(); let calls=0, granted=0, listener=()=>{},dispose=()=>{};
  bridge.autoConnect=async()=>{calls++;return calls===1?{ok:false,reason:'Five players found. Choose four.'}:{ok:true}};
  bridge.subscribe=fn=>{listener=fn;return()=>{}};
  (window as any).chrome={permissions:{request:async()=>{granted++;return true}}};
  try{
    await api.act(async()=>{dispose=api.mountRemote(window.document.getElementById('test-root'),bridge)});
    assert.equal(calls,1);assert.match(window.document.body.textContent!,/Five players found/);
    await api.act(async()=>{listener();listener()});assert.equal(calls,1,'failed detections are not retried on every observation');
    const retry=[...window.document.querySelectorAll('button')].find(b=>b.textContent==='Retry detection')!;
    await api.act(async()=>retry.click());assert.equal(calls,2);assert.equal(granted,1);assert.doesNotMatch(window.document.body.textContent!,/Five players found/);
  }finally{await api.act(async()=>dispose());await window.happyDOM.abort()}
});

test('surviving players can load and change channels and Arrange uses the saved setup without reopening the editor', async () => {
  const window = new Window({ url: 'http://127.0.0.1/', settings: { enableJavaScriptEvaluation: true, suppressInsecureJavaScriptEnvironmentWarning: true } });
  Object.defineProperty(window, 'MessageChannel', { value: class { port1 = { onmessage: null as null | (() => void) }; port2 = { postMessage: () => window.setTimeout(() => this.port1.onmessage?.(), 0) }; } });
  window.console.timeStamp = () => {};
  window.eval(`${(await bundle).outputFiles[0].text}\nwindow.RemoteUI = RemoteUI;`); window.document.body.innerHTML = '<div id="test-root"></div>';
  const api = (window as any).RemoteUI, bridge = createDemoBridge(), base = await bridge.getSnapshot();
  const work = { left: 0, top: 0, width: 1920, height: 1080 };
  const saved = areaIntent(work, { ...work, width: 1700 }, false, 'monitor')!;
  let state: typeof base = { ...base, mode: 'extension', guide: [], panes: [2, 3, 4].map(n => ({ id: `pane-${n}`, channelId: 'yttv:espn', channelName: 'ESPN', muted: true })),
    workspace: { ...base.workspace!, intent: null, enrolled: false, savedLayouts: { 3: { mode: 'top-bottom', intent: saved } } } };
  let listener = () => {}, dispose = () => {}, loads = 0;
  const commands: any[] = [], replacements: unknown[] = [];
  (window as any).chrome = { runtime: { sendMessage: async (command: any) => { commands.push(command); return { ok: true }; } }, permissions: { contains: async () => true }, system: { display: { getInfo: async () => [{ id: 'monitor', name: 'Monitor', workArea: work }] } } };
  bridge.getSnapshot = () => structuredClone(state); bridge.subscribe = fn => { listener = fn; return () => {}; };
  bridge.refresh = async () => { listener(); return { ok: true }; };
  bridge.refreshChannels = async () => { loads++; state.guideSyncStatus = 'loading'; listener(); return { ok: true }; };
  bridge.replacePane = async (paneId, channelId) => { replacements.push([paneId, channelId]); return { ok: true }; };
  const button = (name: string) => [...window.document.querySelectorAll('button')].find(b => b.textContent === name)!;
  try {
    await api.act(async () => { dispose = api.mountRemote(window.document.getElementById('test-root'), bridge); });
    await api.act(async () => button('Arrange shows').click());
    assert.deepEqual(commands.map(c => c.type), ['APPLY_LAYOUT']); assert.equal(window.document.querySelector('[role=dialog]'), null);
    assert.equal(button('Save current positions').disabled, false);
    await api.act(async () => button('Set TV area').click());
    assert.equal((window.document.querySelector('select[aria-label="Show layout"]') as any).value, 'top-bottom');
    assert.equal((window.document.querySelector('select[aria-label="Number of shows"]') as any).value, '3');
    await api.act(async () => button('Cancel').click());
    await api.act(async () => button('Channel').click());
    assert.equal(loads, 1); assert.equal(button('Reload channels').disabled, true);
    const now = new Date().toISOString();
    state.guide = [{ channel: { id: 'yttv:espn', name: 'ESPN' }, evidenceClass: 'LIVE', available: true, observedAt: now,
      target: { kind: 'navigation', channelId: 'yttv:espn', url: 'https://tv.youtube.com/watch?v=espn', evidenceClass: 'LIVE', verifiedAt: now } }];
    state.guideSyncStatus = 'ready'; await api.act(async () => listener());
    assert.equal(button('Choose ESPN').disabled, false);
    await api.act(async () => button('Choose ESPN').click()); assert.deepEqual(replacements, [['pane-2', 'yttv:espn']]);
    await api.act(async () => button('Channel').click()); assert.equal(loads, 1, 'opening a fresh list does not force another discovery');
    await api.act(async () => button('Reload channels').click()); assert.equal(loads, 2);
  } finally { await api.act(async () => dispose()); await window.happyDOM.abort(); }
});
