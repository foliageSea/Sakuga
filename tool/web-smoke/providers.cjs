'use strict';

const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');

// Optional integration input: a JSON array of {type, baseUrl, username,
// password, directTitle, hlsTitle, expectSubtitles}; use only a disposable gateway and test
// accounts. Never print the file or session/capability URLs.
async function verifyProviders(context, origin, fixtureFile, enableSemantics) {
  const api = context.request;
  const fixtures = JSON.parse(readFileSync(fixtureFile, 'utf8'));
  const headers = { Origin: origin };
  for (const { type, baseUrl, username, password, directTitle, hlsTitle, expectSubtitles } of fixtures) {
    assert.ok(['jellyfin', 'emby'].includes(type));
    const data = { type, baseUrl, username, password, name: 'Web smoke ' + type };
    const probe = await api.post('/api/v1/servers/test', { data, headers });
    assert.equal(probe.status(), 200, type + ' connection test');
    const created = await api.post('/api/v1/servers', { data, headers });
    assert.equal(created.status(), 201, type + ' create server');
    const profile = await created.json();
    for (const field of ['token', 'accessToken', 'password', 'apiKey']) assert.ok(!(field in profile));
    const path = '/api/v1/servers/' + encodeURIComponent(profile.id);
    try {
      const libraries = await (await api.get(path + '/libraries')).json();
      assert.ok(Array.isArray(libraries) && libraries.length > 0, type + ' libraries');
      const listings = await Promise.all(libraries.map(async library => {
        const response = await api.get(path + '/libraries/' + encodeURIComponent(library.id) + '/items?limit=100');
        assert.equal(response.status(), 200, type + ' library items');
        return (await response.json()).items;
      }));
      const items = listings.flat();
      const direct = items.find(item => item.name === directTitle);
      assert.ok(direct, type + ' has expected MP4 sample');
      for (const image of [direct.poster, direct.backdrop].filter(Boolean)) {
        const imageUrl = new URL(image.url, origin);
        assert.ok(imageUrl.origin === origin && imageUrl.pathname.startsWith('/media/'), 'only same-origin artwork');
        const imageResponse = await api.get(imageUrl.toString());
        assert.equal(imageResponse.status(), 200, type + ' artwork');
      }
      await checkPlayback(api, path, headers, origin, direct, false, type, expectSubtitles);
      if (hlsTitle) {
        const hls = items.find(item => item.name === hlsTitle);
        assert.ok(hls, type + ' has expected HLS sample');
        await checkPlayback(api, path, headers, origin, hls, true, type);
      }
      if (process.env.SAKUGA_SMOKE_BROWSER_PLAY === '1') {
        await checkBrowserVideo(context, direct, type, profile.id, enableSemantics);
        if (hlsTitle) {
          const hls = items.find(item => item.name === hlsTitle);
          await checkBrowserHls(context, hls, type, profile.id, enableSemantics);
        }
      }
      console.log('PASS: ' + type + ' connection, libraries, artwork and ' + (hlsTitle ? 'MP4/HLS' : 'MP4') + ' gateway delivery');
    } finally {
      const removed = await api.delete(path + '?revision=' + profile.revision, { headers });
      assert.equal(removed.status(), 204, type + ' delete temporary profile');
    }
  }
}

async function checkPlayback(api, path, headers, origin, item, hls, type, expectSubtitles = false) {
  const response = await api.post(path + '/items/' + encodeURIComponent(item.id) + '/playback', {
    data: { forceTranscode: hls, startPositionMs: 0 }, headers,
  });
  assert.equal(response.status(), 200, type + ' playback negotiation');
  const source = await response.json();
  const mediaUrl = new URL(source.url, origin);
  assert.ok(mediaUrl.origin === origin && mediaUrl.pathname.startsWith('/media/'), 'only same-origin playback URL');
  try {
    if (!hls) {
      const range = await api.get(mediaUrl.toString(), { headers: { Range: 'bytes=0-1023' } });
      assert.equal(range.status(), 206, type + ' MP4 byte range');
      assert.equal((await range.body()).length, 1024);
      assert.match(range.headers()['content-range'], /^bytes 0-1023\//);
      assert.match(range.headers()['cache-control'], /\bno-store\b/);
    } else {
      await fetchPlaylist(api, mediaUrl, origin);
    }
    if (expectSubtitles) assert.ok(source.subtitles.length > 0, type + ' subtitle tracks');
    for (const subtitle of source.subtitles) {
      const url = new URL(subtitle.url, origin);
      assert.ok(url.origin === origin && url.pathname.startsWith('/media/'), 'only same-origin subtitle URL');
      const sub = await api.get(url.toString());
      assert.equal(sub.status(), 200, type + ' subtitle');
      assert.match(sub.headers()['content-type'], /text\/vtt/);
      assert.match(await sub.text(), /^WEBVTT/);
      assert.match(sub.headers()['cache-control'], /\bno-store\b/);
    }
  } finally {
    const closed = await api.delete('/api/v1/playback/' + encodeURIComponent(source.sessionId), { headers });
    assert.equal(closed.status(), 204, type + ' close playback');
  }
}

async function startFromToolbar(page, video) {
  // The video element is still paused after negotiation; only the bottom
  // toolbar exposes a Play button, not the old center overlay.
  await video.waitFor({ state: 'attached' });
  const play = page.getByRole('button', { name: 'Play', exact: true })
    .and(page.locator(':not([aria-disabled="true"])'));
  await play.waitFor({ state: 'attached', timeout: 30000 });
  assert.equal(await page.getByRole('button', { name: 'Click to play', exact: true }).count(), 0);
  assert.equal(await video.evaluate(element => element.paused), true);
  const bounds = await play.boundingBox();
  const { width, height } = page.viewportSize();
  assert.ok(bounds && bounds.x < width / 4 && bounds.y > height * 0.75, 'Play must be at the bottom left');
  await play.click({ force: true, timeout: 30000 });
}

async function checkBrowserVideo(context, item, type, profileId, enableSemantics) {
  const page = await context.newPage();
  try {
    await page.addInitScript(id => {
      localStorage.setItem('sakuga.web.activeServer.v1', JSON.stringify(id));
    }, profileId);
    await page.goto('/player?item=' + encodeURIComponent(item.id));
    await page.waitForSelector('flutter-view', { state: 'attached' });
    await enableSemantics(page);
    const video = page.locator('video');
    await startFromToolbar(page, video);
    const handle = await video.elementHandle();
    await page.waitForFunction(video => !video.paused && video.currentTime > 0.15, handle);
    const seek = await video.evaluate(element => {
      const target = Math.min(20, element.duration / 2);
      element.currentTime = target;
      return target;
    });
    await page.waitForFunction(({video, seek}) => !video.seeking && video.currentTime >= seek, { video: handle, seek });
    const url = await video.evaluate(element => element.currentSrc);
    assert.ok(new URL(url).pathname.startsWith('/media/'), type + ' browser direct play uses the proxy');
    await page.mouse.move(200, 20);
    const stopped = page.waitForResponse(response => {
      if (response.request().method() !== 'POST' ||
          !new URL(response.url()).pathname.endsWith('/events')) return false;
      return response.request().postDataJSON()?.event === 'stopped';
    });
    await page.getByRole('button', { name: 'Back', exact: true }).click({ force: true });
    assert.equal((await stopped).status(), 204, type + ' report playback stop');

    await page.goto('/player?item=' + encodeURIComponent(item.id));
    await page.waitForSelector('flutter-view', { state: 'attached' });
    await enableSemantics(page);
    await startFromToolbar(page, video);
    const resumed = await video.elementHandle();
    await page.waitForFunction(({video, seek}) => !video.paused && video.currentTime >= seek - 2,
      { video: resumed, seek }, { timeout: 12000 });
    console.log('PASS: ' + type + ' HTML video user gesture, decoding, seeking and resume');
  } finally {
    await page.close();
  }
}

async function checkBrowserHls(context, item, type, profileId, enableSemantics) {
  const page = await context.newPage();
  try {
    await page.addInitScript(id => {
      localStorage.setItem('sakuga.web.activeServer.v1', JSON.stringify(id));
    }, profileId);
    // New Chromium may advertise native HLS. Disable just that capability
    // in this page to exercise the real same-origin hls.js/MSE path.
    await page.addInitScript(() => {
      const check = HTMLMediaElement.prototype.canPlayType;
      HTMLMediaElement.prototype.canPlayType = function (mime) {
        return /mpegurl/i.test(mime) ? '' : check.call(this, mime);
      };
    });
    // An HLS-capable fixture need not be high bitrate. Force the transport in
    // this test request without changing or replacing any production code.
    await page.route('**/items/*/playback', async route => {
      const body = route.request().postDataJSON();
      await route.continue({ postData: JSON.stringify({ ...body, forceTranscode: true }) });
    });
    const [negotiation] = await Promise.all([
      page.waitForResponse(response => new URL(response.url()).pathname.endsWith('/playback') &&
        response.request().method() === 'POST'),
      page.goto('/player?item=' + encodeURIComponent(item.id)),
    ]);
    assert.equal(negotiation.status(), 200, type + ' HLS negotiation');
    assert.equal((await negotiation.json()).format, 'hls', type + ' HLS format');
    await page.waitForSelector('flutter-view', { state: 'attached' });
    await enableSemantics(page);
    const element = page.locator('video');
    await startFromToolbar(page, element);
    const video = await element.elementHandle();
    await page.waitForFunction(video => !video.paused && video.currentTime > 0.15 &&
      video.currentSrc.startsWith('blob:'), video);
    console.log('PASS: ' + type + ' live HLS in Chromium via local hls.js/MSE');
  } finally {
    await page.close();
  }
}

async function fetchPlaylist(api, url, origin, depth = 0) {
  assert.ok(depth < 5, 'HLS playlist chain exceeded expected depth');
  const playlist = await api.get(url.toString());
  assert.equal(playlist.status(), 200, 'HLS playlist');
  assert.match(playlist.headers()['cache-control'], /\bno-store\b/);
  const text = await playlist.text();
  assert.match(text, /^#EXTM3U/);
  const urls = text.split(/\r?\n/).filter(line => line && !line.startsWith('#'));
  assert.ok(urls.length > 0, 'playlist must contain a stream or a segment');
  for (const part of urls) {
    const child = new URL(part, url);
    assert.ok(child.origin === origin && child.pathname.startsWith('/media/'), 'HLS URLs must stay same-origin');
  }
  const child = new URL(urls[0], url);
  if (text.includes('#EXT-X-STREAM-INF')) {
    await fetchPlaylist(api, child, origin, depth + 1);
  } else {
    const segment = await api.get(child.toString());
    assert.equal(segment.status(), 200, 'HLS segment');
    assert.match(segment.headers()['cache-control'], /\bno-store\b/);
    assert.ok((await segment.body()).length > 0);
  }
}

module.exports = { verifyProviders };
