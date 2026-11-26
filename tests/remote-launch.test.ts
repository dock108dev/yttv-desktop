import test from 'node:test';
import assert from 'node:assert/strict';
import { webcrypto } from 'node:crypto';
import { runInNewContext } from 'node:vm';
import { build } from 'esbuild';
import { GUIDE_SYNC_KEY } from '../apps/chrome-extension/src/guide-sync';
import { MANAGED_RECOVERY_KEY } from '../apps/chrome-extension/src/recovery';

test('actual toolbar handler isolates remote startup failures and discovers the guide without touching players', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const bundle = await build({ entryPoints: ['apps/chrome-extension/src/background.ts'], bundle: true, write: false, format: 'iife', platform: 'browser' });
  const remoteWindow = { url: 'chrome-extension://test/remote.html', type: 'popup', width: 380, height: 600, focused: true };
  const guideWindow = { url: 'chrome-extension://test/player-start.html', type: 'normal', focused: false };
  for (const boundary of ['startup', 'storage', 'create', 'connection', 'success', 'empty-backup', 'malformed-backup', 'sync-lookup-failure']) {
    let click: (() => void) | undefined;
    const warnings: string[] = [], creates: unknown[] = [];
    const guideActions: unknown[] = [];
    let guide: { id: number; windowId: number; url: string; mutedInfo: { muted: boolean } } | undefined;
    let unrelatedMutations = 0;
    const local: Record<string, unknown> = {}, session: Record<string, unknown> = { [GUIDE_SYNC_KEY]: null };
    if (boundary === 'empty-backup') local[MANAGED_RECOVERY_KEY] = { panes: [], ownedUrls: {} };
    if (boundary === 'malformed-backup') local[MANAGED_RECOVERY_KEY] = { panes: [null, {}, { tabId: '7' }], mainTabId: '7', ownedUrls: {} };
    if (boundary === 'sync-lookup-failure') local[MANAGED_RECOVERY_KEY] = { panes: [], mainTabId: 7, ownedUrls: { 7: 'https://tv.youtube.com/watch?v=fixture' } };
    const priorBackup = structuredClone(local[MANAGED_RECOVERY_KEY]);
    const priorSession = structuredClone(session);
    const event = { addListener() {} };
    const store = (data: Record<string, unknown>, area: string) => ({
      async get(keys: string | string[]) {
        if (boundary === 'startup' && keys === MANAGED_RECOVERY_KEY || boundary === 'storage' && area === 'session' && Array.isArray(keys)) throw Error('private synthetic storage failure');
        return Object.fromEntries((Array.isArray(keys) ? keys : [keys]).map(key => [key, data[key]]));
      },
      async set(values: object) { Object.assign(data, structuredClone(values)); },
    });
    const untouched = () => { unrelatedMutations++; throw Error('Player mutation is outside remote launch'); };
    const chrome = {
      action: { onClicked: { addListener(fn: () => void) { click = fn; } } },
      runtime: { id: 'test', getURL: (path: string) => `chrome-extension://test/${path}`, onMessage: event, async sendMessage() {} },
      storage: { local: store(local, 'local'), session: store(session, 'session') },
      permissions: { onRemoved: event, async contains() { return false; } },
      tabs: { onRemoved: event, onUpdated: event,
        get(id: unknown) {
          // Chrome validates arguments synchronously, before returning a Promise.
          if (!Number.isSafeInteger(id) || Number(id) <= 0) throw TypeError('Invalid tabId argument');
          if (guide && id === guide.id) return Promise.resolve(guide);
          if (boundary === 'sync-lookup-failure') throw Error('Synthetic synchronous lookup failure');
          return Promise.reject(Error('Closed tab'));
        },
        async query(query: { windowId?: number }) {
          if (boundary === 'connection') throw Error('private query failure');
          return guide && query.windowId === guide.windowId ? [guide] : [];
        },
        async update(id: number, update: { muted?: boolean; url?: string }) {
          if (!guide || id !== guide.id) return untouched();
          guideActions.push(structuredClone(update));
          if (update.muted !== undefined) guide.mutedInfo.muted = update.muted;
          if (update.url !== undefined) guide.url = update.url;
          return guide;
        },
        async remove(id: number) {
          if (!guide || id !== guide.id) return untouched();
          guideActions.push('remove guide');
          guide = undefined;
        }, move: untouched, sendMessage: untouched },
      windows: {
        async create(options: { url: string }) {
          if (boundary === 'create') throw Error('private create failure');
          creates.push(structuredClone(options));
          if (options.url !== guideWindow.url) return { id: 42 };
          guide = { id: 11, windowId: 43, url: options.url, mutedInfo: { muted: false } };
          return { id: guide.windowId, tabs: [guide] };
        }, update: untouched, remove: untouched,
      },
    };
    runInNewContext(bundle.outputFiles[0].text, { chrome, crypto: webcrypto, URL, TextEncoder, structuredClone, setTimeout, clearTimeout, setInterval, clearInterval,
      console: { warn: (message: string) => warnings.push(message) } });
    assert(click, 'worker registers the real toolbar listener');
    click();
    await new Promise(resolve => setImmediate(resolve));
    const expected = { startup: 'WORKER_INITIALIZATION_FAILED', storage: 'REMOTE_STORAGE_UNAVAILABLE', create: 'REMOTE_CREATE_FAILED', connection: 'REMOTE_CONNECTION_FAILED' }[boundary];
    assert.deepEqual(warnings, expected ? [`YTTV_FAILURE ${expected}`] : [], boundary);
    assert.deepEqual(creates, !expected ? [remoteWindow, guideWindow] : boundary === 'connection' ? [remoteWindow] : [], boundary);
    if (!expected) {
      assert.match(guide?.url ?? '', /^https:\/\/tv\.youtube\.com\/live#yttv-guide-sync=/);
      assert.deepEqual(guideActions, [{ muted: true }, { url: guide?.url }], 'mute the guide before navigating');
      t.mock.timers.tick(15_000);
      await new Promise(resolve => setImmediate(resolve));
      assert.equal(guideActions.at(-1), 'remove guide');
      assert.equal(session[GUIDE_SYNC_KEY], null);
    } else {
      assert.deepEqual(guideActions, [], boundary);
    }
    assert.equal(unrelatedMutations, 0, boundary);
    assert.deepEqual(local[MANAGED_RECOVERY_KEY], priorBackup, 'startup does not rewrite saved player ownership');
    assert.doesNotMatch(JSON.stringify(warnings), /private/);
    if (boundary === 'startup' || boundary === 'storage') { assert.deepEqual(local, {}); assert.deepEqual(session, priorSession); }
  }
});
