'use strict';

const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { spawnSync } = require('node:child_process');
const { join } = require('node:path');

// Optional integration input: a JSON array of {type, baseUrl, username,
// password, directTitle, hlsTitle, expectSubtitles, tracksTitle}. tracksTitle opts
// into the synthetic dual-tone fixture from track-probe.py, with its Docker
// ffmpeg decoder. Use only a disposable gateway and dedicated test accounts.
async function verifyProviders(context, origin, fixtureFile, enableSemantics) {
  const api = context.request;
  const fixtures = JSON.parse(readFileSync(fixtureFile, 'utf8'));
  const headers = { Origin: origin };
  for (const { type, baseUrl, username, password, directTitle, hlsTitle, expectSubtitles, tracksTitle } of fixtures) {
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
      if (tracksTitle) {
        const tracks = items.find(item => item.name === tracksTitle);
        assert.ok(tracks, type + ' has the synthetic track sample');
        await checkGatewayTracks(api, path, headers, origin, tracks, type);
        if (process.env.SAKUGA_SMOKE_BROWSER_PLAY === '1') {
          await checkBrowserTracks(context, origin, tracks, type, profile.id, enableSemantics);
        }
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


function localMediaUrl(value, origin) {
  const url = new URL(value, origin);
  assert.ok(url.origin === origin && url.pathname.startsWith('/media/'), 'same-origin media capability');
  return url;
}

function fixtureTracks(source, type) {
  assert.ok(typeof source.mediaSourceId === 'string' && source.mediaSourceId.length > 0, type + ' mediaSourceId');
  assert.ok(Array.isArray(source.audioTracks), type + ' audioTracks');
  // Emby omits the MKV title from DisplayTitle even though it reports Title.
  const audio = [[440, 'eng'], [880, 'jpn']].map(([hz, language]) => source.audioTracks.find(track =>
    track.language === language || track.title?.includes('Probe ' + hz + ' Hz')));
  assert.ok(audio.every(track => Number.isInteger(track?.index)) && audio[0].index !== audio[1].index,
    type + ' both distinguishable fixture audio indices');
  const subtitle = source.subtitles.find(track => track.embedded && Number.isInteger(track.index));
  assert.ok(subtitle, type + ' embedded subtitle track and index');
  return { audio, subtitle };
}

function assertTone(ts, expected, type) {
  const decoded = spawnSync('python3', [join(__dirname, 'track-probe.py'), '--decode-segment'], {
    input: ts, encoding: 'utf8', timeout: 15000,
  });
  assert.equal(decoded.status, 0, type + ' ffmpeg segment audio decode (dedicated Jellyfin Docker container required)');
  assert.equal(Number(decoded.stdout.trim()), expected, type + ' decoded HLS tone (Hz)');
}

async function checkGatewayTracks(api, path, headers, origin, item, type) {
  const endpoint = path + '/items/' + encodeURIComponent(item.id) + '/playback';
  async function withSource(selection, check) {
    const response = await api.post(endpoint, { data: { startPositionMs: 0, ...selection }, headers });
    const errorCode = response.ok() ? '' : (await response.json().catch(() => null))?.error;
    const safeCode = typeof errorCode === 'string' && /^[a-z_]{1,60}$/.test(errorCode) ? ' (' + errorCode + ')' : '';
    assert.equal(response.status(), 200, type + ' audio negotiation' + safeCode);
    const source = await response.json();
    try {
      assert.equal(source.format, 'hls', type + ' synthetic MKV and track switches use HLS');
      return await check(source);
    } finally {
      const closed = await api.delete('/api/v1/playback/' + encodeURIComponent(source.sessionId), { headers });
      assert.equal(closed.status(), 204, type + ' close track playback');
    }
  }
  const fixture = await withSource({}, async source => {
    const { audio, subtitle } = fixtureTracks(source, type);
    const response = await api.get(localMediaUrl(subtitle.url, origin).toString());
    assert.equal(response.status(), 200, type + ' embedded subtitle extraction');
    assert.match(response.headers()['content-type'], /text\/vtt/);
    assert.match(response.headers()['cache-control'], /\bno-store\b/);
    const cues = await response.text();
    assert.match(cues, /^WEBVTT/);
    assert.match(cues, /SAKUGA EMBEDDED SUBTITLE PROBE/);
    return { audio, mediaSourceId: source.mediaSourceId, subtitleIndex: subtitle.index };
  });
  for (const [ordinal, track] of fixture.audio.entries()) {
    await withSource({ mediaSourceId: fixture.mediaSourceId, audioStreamIndex: track.index }, async source => {
      assert.ok(source.mediaSourceId === fixture.mediaSourceId, type + ' pinned media source');
      assert.equal(source.activeAudioStreamIndex, track.index, type + ' negotiated audio index');
      assert.equal(fixtureTracks(source, type).subtitle.index, fixture.subtitleIndex, type + ' stable subtitle index');
      assertTone(await fetchPlaylist(api, localMediaUrl(source.url, origin), origin), ordinal === 0 ? 440 : 880, type);
    });
  }
  console.log('PASS: ' + type + ' gateway grants embedded VTT and delivers both selected AAC tones over HLS');
}

async function checkBrowserTracks(context, origin, item, type, profileId, enableSemantics) {
  const page = await context.newPage();
  try {
    await page.addInitScript(id => {
      localStorage.setItem('sakuga.web.activeServer.v1', JSON.stringify(id));
    }, profileId);
    const isNegotiation = response => response.request().method() === 'POST' &&
      new URL(response.url()).pathname.endsWith('/playback');
    const initial = page.waitForResponse(isNegotiation);
    await page.goto('/player?item=' + encodeURIComponent(item.id));
    const negotiated = await initial;
    assert.equal(negotiated.status(), 200, type + ' browser track fixture negotiation');
    const source = await negotiated.json();
    const { audio, subtitle } = fixtureTracks(source, type);
    await page.waitForSelector('flutter-view', { state: 'attached' });
    await enableSemantics(page);
    const video = page.locator('video');
    await startFromToolbar(page, video);
    await page.waitForFunction(() => {
      const video = document.querySelector('video');
      return video && !video.paused && video.currentTime >= 1;
    });
    // A reset must not pass the timeline assertion by playing a few frames.
    await video.evaluate(element => { element.currentTime = 8; });
    await page.waitForFunction(() => {
      const element = document.querySelector('video');
      return element && !element.seeking && element.currentTime >= 7.8;
    });
    const clickControl = async name => {
      // Refresh the header controls if their idle timer hid them during decode.
      await page.mouse.move(200, 20);
      await page.getByRole('button', { name, exact: true }).click({ force: true });
    };
    const choose = name => page.getByRole('button', { name, exact: true })
      .or(page.getByLabel(name, { exact: true })).or(page.getByText(name, { exact: true }))
      .first().click({ force: true });
    const hasCue = () => Array.from(document.querySelector('video')?.textTracks || []).some(track =>
      // Plain tracks are hidden in the DOM while Flutter renders their cues.
      track.mode !== 'disabled' && Array.from(track.activeCues || []).some(cue => cue.text.includes('SAKUGA EMBEDDED SUBTITLE PROBE')));
    assert.equal(await video.locator('track').count(), 0, type + ' embedded subtitle starts off');
    await clickControl('Subtitles');
    await choose(subtitle.title || subtitle.language || 'Subtitle track 1');
    await page.waitForFunction(hasCue, null, { timeout: 20000 });

    // Select a different audio track at a nonzero position and check that the
    // browser sends the media source and index, reopens HLS, and restores cues.
    const selected = audio[1].index === source.activeAudioStreamIndex ? audio[0] : audio[1];
    const before = await video.evaluate(element => element.currentTime) + source.positionOffsetMs / 1000;
    const waitForTimeline = async (playback, target, paused) => {
      await page.waitForFunction(({ from, offset, paused }) => {
        const video = document.querySelector('video');
        if (!video || video.paused !== paused || video.readyState < 2) return false;
        const at = video.currentTime + offset;
        return at >= from - 0.8 && at <= from + 5;
      }, { from: target, offset: playback.positionOffsetMs / 1000, paused }, { timeout: 25000 });
    };
    await clickControl('Audio tracks');
    const change = page.waitForResponse(response => isNegotiation(response) &&
      response.request().postDataJSON()?.audioStreamIndex === selected.index);
    const audioLabel = selected.title || selected.language || 'Audio track ' + (audio.indexOf(selected) + 1);
    await choose(audioLabel);
    const response = await change;
    assert.equal(response.status(), 200, type + ' browser audio switch');
    const request = response.request().postDataJSON();
    assert.ok(request.mediaSourceId === source.mediaSourceId, type + ' browser pins current media source');
    assert.ok(request.startPositionMs >= Math.floor((before - 0.5) * 1000), type + ' browser preserves switch position');
    const switched = await response.json();
    assert.equal(switched.activeAudioStreamIndex, selected.index, type + ' browser received new audio index');
    assert.ok(switched.sessionId !== source.sessionId, type + ' browser opened a new playback session');
    assert.equal(switched.format, 'hls', type + ' switched browser transport');
    const newSubtitle = fixtureTracks(switched, type).subtitle;
    await page.waitForFunction(url => {
      const video = document.querySelector('video');
      return video && !video.paused && video.readyState >= 2 &&
        Array.from(video.querySelectorAll('track')).some(track => track.src === url && track.track.mode !== 'disabled');
    }, localMediaUrl(newSubtitle.url, origin).toString(), { timeout: 25000 });
    await waitForTimeline(switched, before, false);
    await page.waitForFunction(hasCue, null, { timeout: 15000 });

    const beforeQuality = await video.evaluate(element => element.currentTime) + switched.positionOffsetMs / 1000;
    await clickControl('Playback quality');
    const qualityChanged = page.waitForResponse(response => isNegotiation(response) &&
      response.request().postDataJSON()?.maxVideoHeight === 360);
    await choose('360p (1 Mbps)');
    const qualityResponse = await qualityChanged;
    assert.equal(qualityResponse.status(), 200, type + ' browser quality switch');
    const qualityRequest = qualityResponse.request().postDataJSON();
    assert.ok(qualityRequest.mediaSourceId === source.mediaSourceId, type + ' quality change pins source');
    assert.equal(qualityRequest.audioStreamIndex, selected.index, type + ' quality change preserves explicit audio');
    const quality = await qualityResponse.json();
    assert.equal(quality.activeAudioStreamIndex, selected.index, type + ' new quality delivers the selected index');
    await waitForTimeline(quality, beforeQuality, false);
    await page.waitForFunction(hasCue, null, { timeout: 15000 });

    await page.mouse.move(100, page.viewportSize().height - 26);
    await page.getByRole('button', { name: 'Pause', exact: true }).click({ force: true });
    await page.waitForFunction(() => document.querySelector('video')?.paused);
    const beforeAutomatic = await video.evaluate(element => element.currentTime) + quality.positionOffsetMs / 1000;
    await clickControl('Audio tracks');
    const automatic = page.waitForResponse(response => isNegotiation(response) &&
      response.request().postDataJSON()?.audioStreamIndex == null);
    await choose('Automatic');
    const automaticResponse = await automatic;
    assert.equal(automaticResponse.status(), 200, type + ' browser returns to automatic audio');
    const automaticRequest = automaticResponse.request().postDataJSON();
    assert.ok(automaticRequest.mediaSourceId === source.mediaSourceId, type + ' automatic audio retains media source');
    assert.equal(automaticRequest.maxVideoHeight, 360, type + ' automatic audio retains quality cap');
    const autoSource = await automaticResponse.json();
    const autoSubtitle = fixtureTracks(autoSource, type).subtitle;
    await page.waitForFunction(url => !!document.querySelector('video')?.querySelector('track') &&
      document.querySelector('video').querySelector('track').src === url &&
      document.querySelector('video').querySelector('track').track.mode !== 'disabled',
    localMediaUrl(autoSubtitle.url, origin).toString(), { timeout: 20000 });
    await waitForTimeline(autoSource, beforeAutomatic, true);
    await page.mouse.move(100, page.viewportSize().height - 26);
    await page.getByRole('button', { name: 'Play', exact: true }).click({ force: true });
    await waitForTimeline(autoSource, beforeAutomatic, false);
    await page.waitForFunction(hasCue, null, { timeout: 15000 });
    await clickControl('Subtitles');
    await choose('Subtitles off');
    await page.waitForFunction(() => (document.querySelector('video')?.querySelectorAll('track').length === 0));
    await clickControl('Back');
    await page.waitForURL(url => url.pathname !== '/player');
    console.log('PASS: ' + type + ' browser preserves its timeline, pause state, audio and embedded captions across track/quality changes');
  } finally {
    await page.close();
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
    return fetchPlaylist(api, child, origin, depth + 1);
  } else {
    const segment = await api.get(child.toString());
    assert.equal(segment.status(), 200, 'HLS segment');
    assert.match(segment.headers()['cache-control'], /\bno-store\b/);
    const payload = await segment.body();
    assert.ok(payload.length > 0);
    return payload;
  }
}

module.exports = { verifyProviders };
