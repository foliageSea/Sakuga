'use strict';

const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { resolve } = require('node:path');
const { chromium } = require('playwright');
const { verifyProviders } = require('./providers.cjs');

const origin = new URL(process.env.SAKUGA_PUBLIC_ORIGIN ||
  'http://127.0.0.1:' + (process.env.SAKUGA_WEB_PORT || 8080)).origin;
const secretDir = process.env.SAKUGA_SECRET_DIR || resolve(__dirname, '../../deploy/secrets');
const password = readFileSync(resolve(secretDir, 'site.password'), 'utf8').replace(/\r?\n$/, '');
const hls = '/vendor/hls.js/1.7.4/hls.min.js';

function privateResponse(response) {
  assert.match(response.headers()['cache-control'] || '', /\bno-store\b/);
  assert.doesNotMatch(response.headers()['cache-control'], /\bpublic\b/);
}

async function enableSemantics(page) {
  const placeholder = page.locator('flt-semantics-placeholder');
  if (await placeholder.count()) await placeholder.evaluate(node => node.click());
}

async function check(context) {
  const api = context.request;
  const health = await api.get('/api/v1/health');
  assert.equal(health.status(), 200);
  assert.equal((await health.json()).ok, true);
  privateResponse(health);

  const session = await api.get('/api/v1/auth/session');
  assert.equal(session.status(), 200);
  assert.equal((await session.json()).authenticated, false);
  privateResponse(session);
  const servers = await api.get('/api/v1/servers');
  assert.equal(servers.status(), 401);
  assert.match(servers.headers()['content-type'] || '', /application\/json/);
  privateResponse(servers);
  const denied = await api.get('/media/does-not-exist');
  assert.ok([401, 403, 404].includes(denied.status()), 'invalid media capability must be rejected');
  privateResponse(denied);
  for (const path of [
    '/api/other', '/assets/missing.js', '/canvaskit/missing.wasm',
    '/vendor/hls.js/1.7.4/missing.js', '/flutter_service_worker.js',
    '/api', '/api/v1', '/media', '/.env', '/assets/a%2Fb.js', '/not-a-sakuga-route',
  ]) {
    assert.equal((await api.get(path)).status(), 404, path);
  }
  assert.equal((await api.get('/library/some.item')).status(), 200, 'dotted media IDs must reach the SPA');
  const index = await api.get('/player?item=nonexistent');
  assert.equal(index.status(), 200, 'client route should return the SPA');
  assert.match(index.headers()['content-type'] || '', /text\/html/);
  assert.match(index.headers()['cache-control'] || '', /\bno-cache\b/);
  assert.match(index.headers()['content-security-policy'] || '', /frame-ancestors 'none'/);
  assert.equal(index.headers()['x-content-type-options'], 'nosniff');
  assert.equal(index.headers()['referrer-policy'], 'no-referrer');
  assert.match(await index.text(), /flutter_bootstrap\.js/);
  for (const path of ['/flutter_bootstrap.js', '/main.dart.js', '/canvaskit/canvaskit.wasm']) {
    const asset = await api.head(path);
    assert.equal(asset.status(), 200, path);
    assert.match(asset.headers()['cache-control'] || '', /\bno-cache\b/);
    if (path.endsWith('.wasm')) assert.match(asset.headers()['content-type'], /application\/wasm/);
    if (path.endsWith('.js')) assert.match(asset.headers()['content-type'], /(?:text|application)\/javascript/);
    const etag = asset.headers()['etag'];
    assert.ok(etag, path + ' has a revalidation tag');
    const cached = await api.get(path, { headers: { 'If-None-Match': etag } });
    assert.equal(cached.status(), 304, path + ' revalidates without another body');
    assert.match(cached.headers()['cache-control'] || '', /\bno-cache\b/);
  }
  const vendor = await api.head(hls);
  assert.equal(vendor.status(), 200);
  assert.match(vendor.headers()['cache-control'], /\bimmutable\b/);

  const page = await context.newPage();
  const remoteRequests = new Set();
  const pageErrors = [];
  const localPaths = new Set();
  page.on('pageerror', error => pageErrors.push(error.message));
  context.on('request', request => {
    const url = new URL(request.url());
    if (/^https?:$/.test(url.protocol) && url.origin !== origin) remoteRequests.add(url.origin);
    if (url.origin === origin) localPaths.add(url.pathname);
  });
  await page.goto('/');
  await page.waitForSelector('flutter-view', { state: 'attached' });
  assert.equal(await page.evaluate(() => window.Hls?.version), '1.7.4');
  assert.ok(localPaths.has(hls));
  assert.ok([...localPaths].some(path => /^\/canvaskit\/.*canvaskit\.js$/.test(path)), 'Flutter must load local CanvasKit');
  assert.deepEqual(await page.evaluate(async () => {
    if (!navigator.serviceWorker) return [];
    return (await navigator.serviceWorker.getRegistrations()).map(reg => reg.scope);
  }), []);

  // Flutter renders to a canvas. Turn on its accessibility tree so this
  // drives the real controls without relying on pixel coordinates.
  await page.waitForURL(url => url.pathname === '/login');
  await enableSemantics(page);
  const signIn = page.getByRole('button', { name: 'Sign in', exact: true });
  await signIn.waitFor({ state: 'attached' });
  const field = page.getByLabel('Site password', { exact: true });
  await field.click({ force: true });
  await page.keyboard.type(password);
  const signedIn = page.waitForResponse(response =>
    new URL(response.url()).pathname === '/api/v1/auth/login' && response.request().method() === 'POST');
  await page.keyboard.press('Enter');
  const login = await signedIn;
  assert.equal(login.status(), 200, 'site login via the Flutter UI');
  assert.equal((await login.json()).authenticated, true);
  await page.waitForURL(url => url.pathname === '/home');
  const cookies = await context.cookies(origin);
  assert.ok(cookies.some(cookie => cookie.httpOnly && cookie.path === '/' &&
    cookie.secure === origin.startsWith('https:') && /^(Lax|Strict)$/.test(cookie.sameSite)),
  'session cookie must have HttpOnly, SameSite and the appropriate Secure flag');
  await page.reload();
  await page.waitForSelector('flutter-view', { state: 'attached' });
  assert.equal((await (await api.get('/api/v1/auth/session')).json()).authenticated, true);
  const authenticatedServers = await api.get('/api/v1/servers');
  assert.equal(authenticatedServers.status(), 200);
  privateResponse(authenticatedServers);
  if (process.env.SAKUGA_SMOKE_FIXTURES) {
    await verifyProviders(context, origin, process.env.SAKUGA_SMOKE_FIXTURES, enableSemantics);
  }
  const foreignOrigin = await api.post('/api/v1/auth/logout', {
    headers: { Origin: 'https://example.invalid' },
  });
  assert.equal(foreignOrigin.status(), 403, 'cross-origin mutation must be rejected');
  const logout = await api.post('/api/v1/auth/logout', { headers: { Origin: origin } });
  assert.equal(logout.status(), 204);
  assert.equal((await (await api.get('/api/v1/auth/session')).json()).authenticated, false);
  assert.equal((await api.get('/api/v1/servers')).status(), 401);
  assert.deepEqual([...remoteRequests], [], 'local app startup should not contact CDNs');
  assert.deepEqual(pageErrors, []);
  console.log('PASS: routing, cache policy, local Flutter/CanvasKit/HLS, cookie auth and origin checks');
}

(async () => {
  const browser = await chromium.launch({ executablePath: process.env.SAKUGA_CHROMIUM || undefined });
  try {
    await check(await browser.newContext({ baseURL: origin, locale: 'en-US' }));
  } finally {
    await browser.close();
  }
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
