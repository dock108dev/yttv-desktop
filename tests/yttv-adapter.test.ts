import test from 'node:test';
import assert from 'node:assert/strict';
import { Window } from 'happy-dom';
import { activateNativeGuideChannel, createDOMAdapter, navigationUrl, parseGuide, scanLiveGuide, stableChannelId } from '../packages/yttv-adapter/src/index';

test('only normal observed YouTube TV navigation is accepted', () => {
  assert.equal(navigationUrl('/watch?v=abc&vp=guide&vpp=page'), 'https://tv.youtube.com/watch?v=abc&vp=guide&vpp=page');
  for (const url of ['https://googlevideo.com/watch?v=abc', 'https://tv.youtube.com.evil.test/watch',
    'https://user:password@tv.youtube.com/watch', '/watch?token=private', '/watch#secret', '/api/video', 'http://tv.youtube.com/watch']) {
    assert.equal(navigationUrl(url), null, url);
  }
  assert.equal(stableChannelId('ESPN 2'), stableChannelId('  ESPN   2 '));
  assert.notEqual(stableChannelId('ESPN'), stableChannelId('ESPN2'));
});

function fixtureWindow() {
  const window = new Window({ url: 'https://tv.youtube.com/live' });
  Object.assign(globalThis, { MutationObserver: window.MutationObserver, HTMLVideoElement: window.HTMLVideoElement,
    getComputedStyle: window.getComputedStyle.bind(window) });
  window.document.body.innerHTML = `<ytu-epg-row><div class="container"><ytu-endpoint class="network"><a href="/browse/shared">CBS 2</a></ytu-endpoint><ytu-endpoint class="tenx-thumb" aria-label="watch CBS 2"><a href="/watch?v=cbs&vp=observed"></a></ytu-endpoint><div class="airings"><a>Current Show</a><a>Next Show</a></div></div></ytu-epg-row><video></video>`;
  return window;
}
test('guide candidate comes from watch link, not shared browse identity', () => {
  const window = fixtureWindow();
  const guide = parseGuide(window.document as unknown as Document, '2026-10-02T04:00:00Z');
  assert.equal(guide.length, 1); assert.equal(guide[0].channel.id, 'yttv:cbs-2');
  assert.equal(guide[0].programTitle, 'Current Show'); assert.equal(guide[0].nextProgramTitle, 'Next Show');
  assert.equal(guide[0].target?.url, 'https://tv.youtube.com/watch?v=cbs&vp=observed');
  assert.equal(guide[0].evidenceClass, 'LIVE');
  window.happyDOM.abort();
});
test('guide polling and hidden SPA rows do not renew volatile targets; normal audio choices are preserved', async () => {
  const window = fixtureWindow();
  const adapter = createDOMAdapter(window.document as unknown as Document);
  const first = adapter.getObservation();
  await new Promise(resolve => setTimeout(resolve, 10));
  assert.equal(adapter.getObservation().guide[0].target?.verifiedAt, first.guide[0].target?.verifiedAt);
  window.location.href = 'https://tv.youtube.com/watch?v=cbs';
  window.document.querySelector('ytu-endpoint.tenx-thumb a')!.setAttribute('href', '/watch?v=changed');
  assert.equal(adapter.getObservation().guide[0].target?.url, first.guide[0].target?.url);
  const newVideo = window.document.createElement('video'); window.document.body.append(newVideo);
  newVideo.muted = false; newVideo.dispatchEvent(new window.Event('playing', { bubbles: true }));
  assert.equal(newVideo.muted, false); assert.equal(newVideo.defaultMuted, false);
  adapter.dispose(); window.happyDOM.abort();
});

test('fresh guide uses only its first current-program link when thumbnails have no target', () => {
  const window = fixtureWindow();
  try {
    window.document.querySelector('ytu-endpoint.tenx-thumb')!.innerHTML = '<div></div>';
    const airings = window.document.querySelector('.airings')!;
    airings.innerHTML = '<a href="/watch?v=current">Current Show</a><a href="/watch?v=future">Later Show</a>';
    assert.equal(parseGuide(window.document as unknown as Document)[0].target?.url, 'https://tv.youtube.com/watch?v=current');
    airings.querySelector('a')!.setAttribute('href', '/browse/upcoming');
    assert.equal(parseGuide(window.document as unknown as Document)[0].target, null, 'never select a later watch link');
    airings.querySelector('a')!.setAttribute('href', 'https://googlevideo.com/media');
    assert.equal(parseGuide(window.document as unknown as Document)[0].target, null);
  } finally { window.happyDOM.abort(); }
});
test('guide links for the same program accept different navigation context but reject different content', () => {
  const window = fixtureWindow();
  try {
    const thumbnail = window.document.querySelector('ytu-endpoint.tenx-thumb a')!;
    const current = window.document.querySelector('.airings a')!;
    for (const path of ['/watch?v=cbs', '/watch/cbs']) {
      thumbnail.setAttribute('href', `${path}${path.includes('?') ? '&' : '?'}vp=thumbnail&vpp=guide`);
      current.setAttribute('href', `${path}${path.includes('?') ? '&' : '?'}vpp=airing&vp=program`);
      const entry = parseGuide(window.document as unknown as Document)[0];
      assert.equal(entry.available, true);
      assert.equal(entry.target?.url, new URL(thumbnail.getAttribute('href')!, window.location.href).href, 'retain the exact observed navigation link');
      current.setAttribute('href', '/watch?v=different');
      assert.equal(parseGuide(window.document as unknown as Document)[0].target, null);
      current.setAttribute('href', '/browse/upcoming');
      assert.equal(parseGuide(window.document as unknown as Document)[0].target, null);
    }
  } finally { window.happyDOM.abort(); }
});

function virtualGuide(channelNames: string[]) {
  const window = fixtureWindow();
  window.location.href = 'https://tv.youtube.com/live#yttv-guide-sync=synthetic';
  const document = window.document as unknown as Document;
  document.body.innerHTML = '<div id="id-bottom-main-content" style="overflow-y:auto"></div>';
  const viewport = document.querySelector<HTMLElement>('#id-bottom-main-content')!;
  const viewHeight = 494;
  const rowStride = 142;
  const scrollEnd = channelNames.length * rowStride - viewHeight;
  const scrollPositions: number[] = [];
  let scrollTop = 0;
  let clicks = 0;
  viewport.addEventListener('click', event => { clicks++; event.preventDefault(); });
  viewport.getBoundingClientRect = () => new window.DOMRect(0, 0, 780, viewHeight);
  Object.defineProperties(viewport, {
    clientHeight: { value: viewHeight },
    scrollHeight: { value: channelNames.length * rowStride },
    scrollTop: {
      get: () => scrollTop,
      set: (value: number) => {
        scrollTop = Math.min(scrollEnd, Math.max(0, value));
        scrollPositions.push(scrollTop);
      },
    },
  });
  function renderViewport() {
    const first = Math.floor(scrollTop / rowStride);
    const end = Math.ceil((scrollTop + viewHeight) / rowStride);
    viewport.innerHTML = channelNames.slice(first, end).map((name, offset) => {
      // The installed ESPN2 row exposed the native Watch control, but both hrefs were `live`.
      const href = name === 'ESPN2' ? 'live' : `/watch?v=fixture-${first + offset}`;
      return `<div style="height:142px"><ytu-epg-row style="height:132px">
        <ytu-endpoint class="network"><a>${name}</a></ytu-endpoint>
        <ytu-endpoint class="tenx-thumb" aria-label="Watch ${name}"><a href="${href}"></a></ytu-endpoint>
        <div class="airings"><a href="${href}">Current Show</a></div>
      </ytu-epg-row></div>`;
    }).join('');
    for (const [offset, row] of [...viewport.querySelectorAll('ytu-epg-row')].entries()) {
      row.getBoundingClientRect = () => new window.DOMRect(0, (first + offset) * rowStride - scrollTop, 780, 132);
    }
  }
  renderViewport();
  return { window, document, scrollPositions, scrollEnd, clicks: () => clicks, settle: async () => {
    await Promise.resolve();
    renderViewport();
  } };
}

test('guide scanning finds the offscreen native ESPN2 control and stops without following a placeholder link', async () => {
  const channelNames = Array.from({ length: 48 }, (_, index) => index === 29 ? 'ESPN2' : `Channel ${index + 1}`);
  const fixture = virtualGuide(channelNames);
  try {
    assert.equal(parseGuide(fixture.document).length, 4);
    assert(!parseGuide(fixture.document).some(entry => entry.channel.name === 'ESPN2'));
    let found: ReturnType<typeof parseGuide>[number] | undefined;
    await scanLiveGuide(fixture.document, () => {
      found = parseGuide(fixture.document).find(entry => entry.channel.id === 'yttv:espn2');
      return Boolean(found);
    }, { settle: fixture.settle });
    assert.equal(found?.channel.name, 'ESPN2');
    assert.equal(found?.target, null, 'a native placeholder provides no ordinary watch URL');
    assert.equal(found?.nativeTune, true, 'both placeholders and the current labeled row offer an exact native action');
    assert(fixture.scrollPositions.some(top => top > 0), 'search left the initial viewport');
    assert(fixture.scrollPositions.every(top => top < fixture.scrollEnd), 'completed as soon as inspect matched');
    assert.equal(fixture.clicks(), 0);
  } finally { await fixture.window.happyDOM.abort(); }
});

test('guide scanning visits every virtualized row through the native end and leaves an aborted guide untouched', async () => {
  const channelNames = Array.from({ length: 13 }, (_, index) => `Channel ${index + 1}`);
  const fixture = virtualGuide(channelNames);
  try {
    const cancelled = new AbortController();
    cancelled.abort();
    await scanLiveGuide(fixture.document, () => assert.fail('Aborted scan inspected a viewport'), { signal: cancelled.signal, settle: fixture.settle });
    assert.equal(fixture.scrollPositions.length, 0);

    const known = new Set<string>();
    await scanLiveGuide(fixture.document, () => {
      for (const entry of parseGuide(fixture.document)) known.add(entry.channel.name);
      return false;
    }, { settle: fixture.settle });
    assert.deepEqual([...known], channelNames);
    assert(fixture.scrollPositions.includes(fixture.scrollEnd), 'reached the native scroll extent');
    assert.equal(fixture.clicks(), 0);
  } finally { await fixture.window.happyDOM.abort(); }
});

test('native guide tuning invokes one unique enabled Watch control with exact placeholder evidence', async () => {
  const fixture = virtualGuide(['ESPN2', 'ESPN', 'Local ABC', 'Local CBS']);
  try {
    const endpoint = fixture.document.querySelector<HTMLElement>('ytu-endpoint[aria-label="Watch ESPN2"]')!;
    const control = endpoint.querySelector('a')!;
    control.getBoundingClientRect = () => new fixture.window.DOMRect(0, 0, 100, 32);
    const current = endpoint.closest('ytu-epg-row')!.querySelector('.airings a')!;

    assert.equal(activateNativeGuideChannel(fixture.document, 'yttv:unlisted'), false);
    const duplicate = endpoint.cloneNode(true);
    endpoint.after(duplicate);
    assert.equal(activateNativeGuideChannel(fixture.document, 'yttv:espn2'), false, 'ambiguous native labels cannot choose between controls');
    duplicate.parentNode?.removeChild(duplicate);

    endpoint.setAttribute('aria-disabled', 'true');
    assert.equal(activateNativeGuideChannel(fixture.document, 'yttv:espn2'), false);
    endpoint.removeAttribute('aria-disabled');
    control.setAttribute('aria-disabled', 'true');
    assert.equal(activateNativeGuideChannel(fixture.document, 'yttv:espn2'), false);
    control.removeAttribute('aria-disabled');

    current.setAttribute('href', '/watch?v=other');
    assert.equal(activateNativeGuideChannel(fixture.document, 'yttv:espn2'), false, 'both branches need the observed literal native marker');
    current.setAttribute('href', 'live');
    fixture.window.location.href = 'https://tv.youtube.com/watch?v=other';
    assert.equal(activateNativeGuideChannel(fixture.document, 'yttv:espn2'), false, 'a watch page cannot reuse hidden guide controls');
    fixture.window.location.href = 'https://tv.youtube.com/live';
    assert.equal(fixture.clicks(), 0);
    assert.equal(activateNativeGuideChannel(fixture.document, 'yttv:espn2'), true);
    assert.equal(fixture.clicks(), 1);
  } finally { await fixture.window.happyDOM.abort(); }
});

test('unknown channel dispatch fails explicitly without navigation', async () => {
  const window = fixtureWindow(); const adapter = createDOMAdapter(window.document as unknown as Document);
  adapter.getObservation(); const result = await adapter.navigateToChannel('yttv:unknown');
  assert.equal(result.ok, false); if (!result.ok) assert.equal(result.code, 'TARGET_UNAVAILABLE');
  assert.equal(window.location.pathname, '/live'); adapter.dispose(); window.happyDOM.abort();
});

test('now-playing identity ignores unrelated channel buttons and follows the watch target', async () => {
  const window = fixtureWindow();
  const native = parseGuide(window.document as unknown as Document)[0];
  const entries = ['ESPN', 'NBC 4'].map((name, i) => ({ ...native, channel: { id: stableChannelId(name), name },
    target: { ...native.target!, channelId: stableChannelId(name), url: `https://tv.youtube.com/watch?v=${i ? 'nbc' : 'espn'}&vp=guide` } }));
  window.location.href = 'https://tv.youtube.com/watch?v=espn&vp=player';
  window.document.body.innerHTML = '<video></video><button>NBC 4</button><ytu-player-controls></ytu-player-controls>';
  const controls = window.document.querySelector('ytu-player-controls')!;
  const showButtons = () => { for (const button of window.document.querySelectorAll('button')) button.getBoundingClientRect = () => new window.DOMRect(0, 0, 100, 30); };
  showButtons();
  const adapter = createDOMAdapter(window.document as unknown as Document);
  try {
    adapter.seedGuide(entries);
    assert.equal(adapter.getObservation().currentChannelId, 'yttv:espn', 'unrelated NBC button cannot override the watched ESPN target');
    window.location.href = 'https://tv.youtube.com/watch?v=unknown';
    assert.equal(adapter.getObservation().currentChannelId, undefined, 'a lone unrelated channel button cannot identify the player');
    window.location.href = 'https://tv.youtube.com/watch?v=espn';
    controls.innerHTML = '<button>NBC 4</button>'; showButtons();
    assert.equal(adapter.getObservation().currentChannelId, undefined, 'conflicting player label and URL stay unconfirmed');
    controls.innerHTML = '<button>ESPN</button>'; showButtons();
    assert.equal(adapter.getObservation().currentChannelId, 'yttv:espn');
    window.location.href = 'https://tv.youtube.com/watch?v=nbc';
    controls.innerHTML = '<button>NBC 4</button>'; showButtons();
    assert.equal(adapter.getObservation().currentChannelId, 'yttv:nbc-4', 'native channel changes replace the label');
    adapter.seedGuide([{ ...entries[0], channel: { id: 'yttv:espn:alternate', name: 'ESPN' }, target: { ...entries[0].target, channelId: 'yttv:espn:alternate' } }]);
    window.location.href = 'https://tv.youtube.com/watch?v=espn'; controls.innerHTML = '';
    assert.equal(adapter.getObservation().currentChannelId, undefined, 'a shared watch target cannot choose a channel');
  } finally { adapter.dispose(); await window.happyDOM.abort(); }
});

test('adapter rejects disposed, fixture, malformed and stale targets; no-player mute is unavailable', async () => {
  const window = fixtureWindow(); const adapter = createDOMAdapter(window.document as unknown as Document);
  const entry = parseGuide(window.document as unknown as Document)[0];
  window.document.body.innerHTML = '';
  const mute = await adapter.mute(); assert.equal(mute.ok, false);
  adapter.seedGuide([{ ...entry, evidenceClass: 'FIXTURE' }]); assert.equal(adapter.getObservation().guide.length, 0);
  adapter.seedGuide([entry]); assert.equal(adapter.getObservation().guide.length, 1);
  adapter.dispose(); assert.equal((await adapter.navigateToChannel(entry.channel.id)).ok, false);
  await window.happyDOM.abort();
});

test('document replacement retains unavailable guide rows and order without enabling invalid navigation', async () => {
  const window = fixtureWindow();
  const entry = parseGuide(window.document as unknown as Document)[0];
  window.location.href = 'https://tv.youtube.com/watch?v=cbs';
  window.document.body.innerHTML = '';
  const adapter = createDOMAdapter(window.document as unknown as Document);
  const unavailable = { ...entry, channel: { id: 'yttv:upcoming', name: 'Upcoming' }, available: false, target: null };
  const malformed = { ...entry, channel: { id: 'yttv:malformed', name: 'Malformed' }, target: { ...entry.target!, channelId: 'yttv:malformed', verifiedAt: 'invalid' } };
  const stale = { ...entry, channel: { id: 'yttv:stale', name: 'Stale' }, target: { ...entry.target!, channelId: 'yttv:stale', verifiedAt: new Date(Date.now() - 31 * 60_000).toISOString() } };
  try {
    adapter.seedGuide([entry, unavailable, malformed, stale, { ...entry, evidenceClass: 'FIXTURE' }]);
    const guide = adapter.getObservation().guide;
    assert.deepEqual(guide.map(item => item.channel.id), [entry.channel.id, 'yttv:upcoming', 'yttv:malformed', 'yttv:stale']);
    assert.equal(guide[0].target?.url, entry.target?.url);
    for (const item of guide.slice(1)) {
      assert.equal(item.available, false); assert.equal(item.target, null);
      const result = await adapter.navigateToChannel(item.channel.id);
      assert.equal(result.ok, false); if (!result.ok) assert.equal(result.code, 'TARGET_UNAVAILABLE');
    }
    assert.equal(window.location.search, '?v=cbs');
  } finally { adapter.dispose(); await window.happyDOM.abort(); }
});

test('restart metadata seed keeps observation age and cannot navigate; native Live alone reacquires targets', async () => {
  const window = fixtureWindow();
  const native = parseGuide(window.document as unknown as Document, new Date(Date.now() - 1000).toISOString())[0];
  window.location.href = 'https://tv.youtube.com/watch?v=synthetic-test-only';
  const adapter = createDOMAdapter(window.document as unknown as Document);
  try {
    // Deliberately inject an apparently fresh target beside the cached marker: still disabled.
    adapter.seedGuide([{ ...native, metadataSource: 'CACHED' }]);
    const cached = adapter.getObservation();
    assert.equal(cached.guide[0].target, null); assert.equal(cached.guide[0].available, false);
    assert.equal(cached.guide[0].observedAt, native.observedAt);
    assert.equal((await adapter.navigateToChannel(native.channel.id)).ok, false);
    assert.equal(window.location.search, '?v=synthetic-test-only');
    window.location.href = 'https://tv.youtube.com/live';
    const reacquired = adapter.getObservation();
    assert(reacquired.guide[0].target); assert.equal(reacquired.guide[0].metadataSource, undefined);
    assert.notEqual(reacquired.guide[0].observedAt, native.observedAt);
  } finally { adapter.dispose(); await window.happyDOM.abort(); }
});


test('audio controls read back mute and volume, polling preserves choices and disposal blocks changes', async () => {
  const window = fixtureWindow(); const video = window.document.querySelector('video')!;
  video.volume = .37; video.muted = false;
  const adapter = createDOMAdapter(window.document as unknown as Document);
  try {
    assert.equal(adapter.getObservation().playback.muted, false);
    assert.equal(adapter.getObservation().playback.volume, .37);
    assert.equal((await adapter.setAudio({ muted: true })).ok, true);
    assert.equal(video.volume, .37);
    const enabled = await adapter.setAudio({ muted: false });
    assert.equal(enabled.ok, true); if (enabled.ok) assert.equal(enabled.value.muted, false);
    assert.equal(adapter.getObservation().playback.muted, false);
    assert.equal((await adapter.setAudio({ volume: .2 })).ok, true);
    assert.equal(video.volume, .2); assert.equal(video.muted, false);
    assert.equal((await adapter.setAudio({ volume: 2 })).ok, false);
    assert.equal(video.volume, .2);
    adapter.dispose(); assert.equal((await adapter.setAudio({ muted: true })).ok, false);
    assert.equal(video.muted, false);
  } finally { adapter.dispose(); await window.happyDOM.abort(); }
});

test('explicit program metadata preserves duplicate event feeds and upcoming cannot borrow thumbnail navigation', async () => {
  const window = fixtureWindow();
  try {
    window.document.body.innerHTML = ['Boston vs. Winnipeg · NHL', '#18 BYU vs. Kansas · NCAAW Volleyball', 'Upcoming: MLB Pregame'].map(title => `<ytu-epg-row><ytu-endpoint class="network">ESPN</ytu-endpoint><ytu-endpoint class="tenx-thumb" aria-label="watch ESPN"><a href="/watch?v=synthetic-${title.length}"></a></ytu-endpoint><div class="airings"><a href="/watch?v=synthetic-${title.length}"><span class="time-text">9:00 PM</span><span class="tertiary-container">Replay</span><span class="primary-text">${title}</span></a></div></ytu-epg-row>`).join('');
    const rows=parseGuide(window.document as unknown as Document);
    assert.equal(rows.length,3); assert.equal(new Set(rows.map(r=>r.channel.id)).size,3);
    assert.equal(rows[0].programTitle,'Boston vs. Winnipeg · NHL'); assert.equal(rows[0].programs?.[0].detail,'Replay');
    assert.equal(rows[2].programs?.[0].context,'UPCOMING'); assert.equal(rows[2].target,null);
    assert.equal(navigationUrl('/watch'),null,'generic watch landing page supplies no channel authority');
  } finally { await window.happyDOM.abort(); }
});

test('volume updates the native control choice before a later site sync, without enabling mute', async () => {
  const window = fixtureWindow(); const video = window.document.querySelector('video')!;
  window.document.body.insertAdjacentHTML('beforeend', '<ytu-player-controls><ytu-volume-slider><tp-yt-paper-slider role="slider" min="0" max="100"></tp-yt-paper-slider></ytu-volume-slider></ytu-player-controls>');
  const slider = window.document.querySelector('tp-yt-paper-slider')!;
  Object.defineProperty(video, 'readyState', { value: 4, configurable: true });
  slider.setAttribute('value', '100'); slider.setAttribute('aria-valuenow', '100'); video.volume = 1; video.muted = true;
  slider.addEventListener('change', () => { video.volume = Number(slider.getAttribute('value')) / 100; slider.setAttribute('aria-valuenow', slider.getAttribute('value')!); video.muted = false; });
  const adapter = createDOMAdapter(window.document as unknown as Document);
  try {
    const reply = await adapter.setAudio({ volume: .37 });
    assert.equal(reply.ok, true); assert.equal(slider.getAttribute('value'), '37', 'custom properties are not shared across isolated worlds');
    video.volume = Number(slider.getAttribute('value')) / 100; // Later site synchronization must keep the selected value.
    assert.equal(video.volume, .37); assert.equal(video.muted, true);
  } finally { adapter.dispose(); await window.happyDOM.abort(); }
});

test('a native control that refuses volume cannot produce a successful direct-video-only reply', async () => {
  const window = fixtureWindow(); const video = window.document.querySelector('video')!;
  window.document.body.insertAdjacentHTML('beforeend', '<ytu-player-controls><ytu-volume-slider><tp-yt-paper-slider role="slider" min="0" max="100"></tp-yt-paper-slider></ytu-volume-slider></ytu-player-controls>');
  const slider = window.document.querySelector('tp-yt-paper-slider')! as any; slider.value = 100; slider.setAttribute('aria-valuenow', '100'); Object.defineProperty(video, 'readyState', { value: 4, configurable: true }); video.volume = 1; video.muted = true;
  slider.addEventListener('change', () => { video.muted = false; });
  const adapter = createDOMAdapter(window.document as unknown as Document);
  try {
    const refusal = await adapter.setAudio({ volume: .37 }); assert.equal(refusal.ok, false); assert.equal(refusal.audioFailure, 'NATIVE_REFUSED');
    assert.equal(video.volume, 1);
    assert.equal(video.muted, true, 'refused volume cannot grant player audio');
  } finally { adapter.dispose(); await window.happyDOM.abort(); }
});

test('future or ambiguous first airing never borrows a valid current thumbnail target', async () => {
  const window=fixtureWindow();
  try {
    const link=window.document.querySelector('.airings a')!;
    link.setAttribute('href','/browse/future');
    assert.equal(parseGuide(window.document as unknown as Document)[0].target,null);
    assert.equal(parseGuide(window.document as unknown as Document)[0].programs?.[0].context,'UPCOMING');
    link.setAttribute('href','/watch?v=different-airing');
    assert.equal(parseGuide(window.document as unknown as Document)[0].target,null);
  } finally {await window.happyDOM.abort();}
});


test('replacement during native volume settlement reports player change without confirming the old request', async () => {
  const window = fixtureWindow(); const video = window.document.querySelector('video')!;
  video.muted = true;
  window.document.body.insertAdjacentHTML('beforeend', '<ytu-player-controls><ytu-volume-slider><tp-yt-paper-slider role="slider" min="0" max="100" aria-valuenow="100"></tp-yt-paper-slider></ytu-volume-slider></ytu-player-controls>');
  const slider = window.document.querySelector('tp-yt-paper-slider')!;
  slider.addEventListener('change', () => video.remove());
  const adapter = createDOMAdapter(window.document as unknown as Document);
  try {
    const reply = await adapter.setAudio({ volume: .37 }); assert.equal(reply.ok, false); assert.equal(reply.audioFailure, 'PLAYER_CHANGED'); assert.equal(video.muted, true);
  } finally { adapter.dispose(); await window.happyDOM.abort(); }
});

test('native playback button drives service state even when direct media Play is refused; audio and replacement guards remain', async () => {
  const window = fixtureWindow(); window.location.href = 'https://tv.youtube.com/watch?v=cbs';
  const player = window.document.querySelector('video')!;
  let paused = true, clicks = 0, refuse = false, replace = false;
  Object.defineProperties(player, { readyState: { get: () => 4 }, paused: { get: () => paused } });
  player.muted = true; player.volume = .37;
  player.play = async () => { throw new Error('Direct media API must not be called'); };
  player.pause = () => { throw new Error('Direct media API must not be called'); };
  window.document.body.insertAdjacentHTML('beforeend', '<ytu-player-controls><button aria-label="Play (k)"></button></ytu-player-controls>');
  const button = window.document.querySelector('ytu-player-controls button')!;
  button.getBoundingClientRect = () => ({ width: 40, height: 40 } as any);
  button.addEventListener('click', () => { clicks++; if (replace) { player.remove(); return; } if (!refuse) { paused = !paused; player.muted = false; player.volume = 1; button.setAttribute('aria-label', paused ? 'Play (k)' : 'Pause (k)'); } });
  const adapter = createDOMAdapter(window.document as unknown as Document);
  try {
    assert.equal((await adapter.setPlayback(true)).ok, true); assert.equal(player.muted, true); assert.equal(player.volume, .37);
    assert.equal((await adapter.setPlayback(true)).ok, true); assert.equal(clicks, 1, 'idempotent Play cannot toggle Pause');
    assert.equal((await adapter.setPlayback(false)).ok, true); assert.equal(player.muted, true);
    player.muted = false;
    assert.equal((await adapter.setPlayback(true)).ok, true); assert.equal(player.muted, false);
    assert.equal((await adapter.setPlayback(false)).ok, true);
    assert.equal((await adapter.setPlayback(true, true)).ok, true); assert.equal(player.muted, true);
    assert.equal((await adapter.setPlayback(false)).ok, true);
    refuse = true; const before = clicks; const refusal = await adapter.setPlayback(true);
    assert.equal(refusal.ok, false); if (!refusal.ok) assert.match(refusal.reason, /CONTROL_UNCONFIRMED.*native Play/i);
    assert.equal(clicks, before + 1, 'one native click, no retry and no media API bypass');
    refuse = false; replace = true;
    const changed = await adapter.setPlayback(true); assert.equal(changed.ok, false); if (!changed.ok) assert.match(changed.reason, /PLAYER_CHANGED/);
    assert.equal(player.volume, .37);
  } finally { adapter.dispose(); await window.happyDOM.abort(); }
});

test('missing or ambiguous native playback buttons return a specific fallback without a media API request', async () => {
  const window = fixtureWindow(); window.location.href = 'https://tv.youtube.com/watch?v=cbs';
  const player = window.document.querySelector('video')!;
  Object.defineProperties(player, { readyState: { get: () => 4 }, paused: { get: () => true } });
  player.play = async () => { assert.fail('No direct media request'); };
  const adapter = createDOMAdapter(window.document as unknown as Document);
  try {
    const missing = await adapter.setPlayback(true); assert.equal(missing.ok, false); if (!missing.ok) assert.match(missing.reason, /CONTROL_UNAVAILABLE/);
    window.document.body.insertAdjacentHTML('beforeend', '<ytu-player-controls><button aria-label="Play"></button><button aria-label="Play"></button></ytu-player-controls>');
    for (const button of window.document.querySelectorAll('button')) button.getBoundingClientRect = () => ({ width: 40, height: 40 } as any);
    const ambiguous = await adapter.setPlayback(true); assert.equal(ambiguous.ok, false); if (!ambiguous.ok) assert.match(ambiguous.reason, /CONTROL_UNAVAILABLE/);
  } finally { adapter.dispose(); await window.happyDOM.abort(); }
});


test('newer automatic guide data reaches an existing watch adapter without renewing old timestamps or looping on equal data', async () => {
  const window = fixtureWindow(); const initial = parseGuide(window.document as unknown as Document)[0];
  window.location.href = 'https://tv.youtube.com/watch?v=cbs'; window.document.body.innerHTML = '';
  const adapter = createDOMAdapter(window.document as unknown as Document);
  adapter.seedGuide([initial]);
  let updates = 0; adapter.subscribe(() => { updates++; });
  adapter.seedGuide([initial]); assert.equal(updates, 1, 'identical sync does not notify again');
  const at = new Date(Date.now() + 1).toISOString();
  const newer = { ...initial, programTitle: 'Updated program', observedAt: at, target: { ...initial.target!, verifiedAt: at } };
  adapter.seedGuide([newer]);
  assert.equal(adapter.getObservation().guide[0].programTitle, 'Updated program');
  assert.equal(adapter.getObservation().guide[0].observedAt, at);
  adapter.seedGuide([initial]); assert.equal(adapter.getObservation().guide[0].observedAt, at, 'late stale sync cannot overwrite newer native data');
  assert.equal(updates, 2); adapter.dispose(); await window.happyDOM.abort();
});
