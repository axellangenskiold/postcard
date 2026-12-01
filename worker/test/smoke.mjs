// End-to-end against a local `wrangler dev` (local D1 + R2, DEV_AUTH=1). Boots one if none is running.
// Run: npm test
import assert from 'node:assert/strict';
import { execSync, spawn } from 'node:child_process';

const BASE = process.env.BASE ?? 'http://localhost:8787';
let dev;
if (!(await fetch(BASE).catch(() => null))) {
  dev = spawn('sh', ['-c', 'npx wrangler d1 migrations apply postcard --local >/dev/null && npx wrangler dev --port 8787 --test-scheduled'], { stdio: 'ignore', detached: true });
  for (let i = 0; !(await fetch(BASE).catch(() => null)); i++) {
    if (i > 60) throw new Error('wrangler dev did not start');
    await new Promise((r) => setTimeout(r, 1000));
  }
}

try {
  const call = async (path, { method = 'GET', session, body, type } = {}) => {
    const r = await fetch(BASE + path, {
      method,
      headers: { ...(session && { authorization: `Bearer ${session}` }), ...(type ? { 'content-type': type } : body && { 'content-type': 'application/json' }) },
      body: type ? body : body && JSON.stringify(body),
      redirect: 'manual',
    });
    return { status: r.status, json: r.headers.get('content-type')?.includes('json') ? await r.json() : null, text: r.headers.get('content-type')?.includes('json') ? '' : await r.text() };
  };
  const signIn = async (name) => (await call('/v1/auth/dev', { method: 'POST', body: { name } })).json.session;
  const sara = await signIn('sara-' + Date.now());
  const olle = await signIn('olle-' + Date.now());

  // Auth is required, and bad tokens are refused.
  assert.equal((await call('/v1/shoebox')).status, 401);
  assert.equal((await call('/v1/auth/apple', { method: 'POST', body: { identityToken: 'x.y.z' } })).status, 401);

  // Write → upload → publish.
  const created = await call('/v1/postcards', {
    method: 'POST', session: sara,
    body: { from: 'Sara', note: 'Greetings from Lisbon! <script>', address: 'Dear Olle,\n<b>Lund</b>', stamp: 'lighthouse', postmarkCity: 'Lisbon', photoCount: 2, recipients: [{ channel: 'messages' }, { channel: 'link' }] },
  });
  assert.equal(created.status, 200);
  const { id, uploads, deliveries } = created.json;
  assert.equal(uploads.length, 6); // gif + og + 2 photos + 2 thumbs
  assert.equal(deliveries.length, 2);
  const token = deliveries[0].token;

  assert.equal((await call(`/c/${token}.json`)).status, 404, 'drafts are invisible');
  assert.equal((await call(`/v1/postcards/${id}/publish`, { method: 'POST', session: sara })).status, 409, 'cannot publish before uploads');
  assert.equal((await call(new URL(uploads[0].url).pathname, { method: 'PUT', session: olle, body: 'x', type: 'image/gif' })).status, 404, 'only the sender uploads');

  const jpeg = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3, 0xff, 0xd9]);
  const gif = new TextEncoder().encode('GIF89a fake');
  for (const u of uploads) {
    const r = await call(new URL(u.url).pathname, { method: 'PUT', session: sara, body: u.kind === 'gif' ? gif : jpeg, type: u.kind === 'gif' ? 'image/gif' : 'image/jpeg' });
    assert.equal(r.status, 200, `upload ${u.kind}`);
  }
  assert.equal((await call(`/v1/postcards/${id}/publish`, { method: 'POST', session: sara })).status, 200);
  assert.equal((await call(`/v1/postcards/${id}/publish`, { method: 'POST', session: sara })).status, 200, 'publish is retry-safe');

  // Public viewer.
  const card = (await call(`/c/${token}.json`)).json;
  assert.equal(card.from, 'Sara');
  assert.equal(card.photos.length, 2);
  assert.equal(card.city, 'Lisbon');
  const img = await fetch(card.photos[0].url);
  assert.equal(img.status, 200);
  assert.equal(img.headers.get('content-type'), 'image/jpeg');
  assert.deepEqual(new Uint8Array(await img.arrayBuffer()), jpeg);
  const page = await call(`/c/${token}`);
  assert.equal(page.status, 200);
  assert.ok(page.text.includes('og:image') && page.text.includes('noindex'));
  assert.ok(page.text.includes('Greetings from Lisbon! &#60;script&#62;'), 'note is escaped');
  assert.equal(page.text.match(/<img [^>]*data-i=/g).length, 2, 'collage shows every photo');
  assert.ok(page.text.includes('Dear Olle,</i><i class="hand">&#60;b&#62;Lund'), 'address lines, escaped');
  assert.ok(page.text.includes('/stamps/lighthouse.svg'), 'a paid stamp');
  assert.equal((await call(`/v1/postcards/${id}`, { method: 'PATCH', session: olle, body: { note: 'x' } })).status, 404, 'only the sender edits');
  assert.equal((await call(`/v1/postcards/${id}`, { method: 'PATCH', session: sara, body: { address: 'a\nb\nc\nd' } })).status, 400, 'three lines at most');
  assert.equal((await call(`/v1/postcards/${id}`, { method: 'PATCH', session: sara, body: { note: 'Fixed the typo' } })).status, 200);
  const edited = (await call(`/c/${token}.json`)).json;
  assert.equal(edited.note, 'Fixed the typo');
  assert.equal(edited.address, 'Dear Olle,\n<b>Lund</b>', 'untouched fields stay');
  assert.ok(Math.abs(card.expiresAt - card.postedAt - 365 * 86_400_000) < 1000, 'a year by default');

  // Mailbox: Olle claims, sender cannot claim own card.
  assert.deepEqual((await call('/v1/claims', { method: 'POST', session: sara, body: { tokens: [token] } })).json.tokens, []);
  assert.deepEqual((await call('/v1/claims', { method: 'POST', session: olle, body: { tokens: [token] } })).json.tokens, [token]);
  const shoebox = (await call('/v1/shoebox', { session: sara })).json.deliveries;
  assert.equal(shoebox.find((d) => d.token === token).claimed, 1);

  // Block hides the sender's cards from the mailbox.
  await call('/v1/blocks', { method: 'POST', session: olle, body: { token } });
  assert.deepEqual((await call('/v1/mailbox', { session: olle })).json.tokens, []);

  // Report from the web, then moderate.
  const rep = await call(`/c/${token}/report`, { method: 'POST', body: 'reason=spam&details=hello', type: 'application/x-www-form-urlencoded' });
  assert.equal(rep.status, 200);
  assert.equal((await call('/admin')).status, 401);
  const adminAuth = { authorization: 'Basic ' + btoa('admin:dev') };
  const adminPage = await (await fetch(BASE + '/admin', { headers: adminAuth })).text();
  assert.ok(adminPage.includes('spam: hello'));
  const reportId = adminPage.match(/\/admin\/reports\/([0-9A-Za-z]{22})/)[1];
  const csrf = await fetch(`${BASE}/admin/reports/${reportId}`, { method: 'POST', headers: { ...adminAuth, origin: 'https://evil.example' }, body: new URLSearchParams({ action: 'dismiss' }) });
  assert.equal(csrf.status, 403, 'admin refuses cross-site posts');

  // Recall kills the link and the files.
  assert.equal((await call(`/v1/postcards/${id}`, { method: 'DELETE', session: olle })).status, 404, 'only the sender recalls');
  assert.equal((await call(`/v1/postcards/${id}`, { method: 'DELETE', session: sara })).status, 200);
  assert.equal((await call(`/c/${token}.json`)).status, 410);
  assert.ok((await call(`/c/${token}`)).text.includes('recalled'));
  assert.equal((await fetch(card.photos[0].url)).status, 404);

  // Account deletion really deletes.
  assert.equal((await call('/v1/account', { method: 'DELETE', session: sara })).status, 200);
  assert.equal((await call('/v1/shoebox', { session: sara })).status, 401);

  // Universal links file.
  const aasa = (await call('/.well-known/apple-app-site-association')).json;
  assert.deepEqual(aasa.applinks.details[0].components, [{ '/': '/c/*' }]);

  // Validation at the trust boundary.
  assert.equal((await call('/v1/postcards', { method: 'POST', session: olle, body: { from: 'O', note: 'x', photoCount: 11, recipients: [{ channel: 'messages' }] } })).status, 400);
  assert.equal((await call('/v1/postcards', { method: 'POST', session: olle, body: { from: 'O', note: 'x', photoCount: 1, recipients: [{ channel: 'carrier-pigeon' }] } })).status, 400);
  assert.equal((await call('/v1/postcards', { method: 'POST', session: olle, body: { from: 'O', note: 'x', photoCount: 1, days: 3, recipients: [{ channel: 'link' }] } })).status, 400, 'only a day, week, month or year');
  // Daily sweep: deletes expired cards and their files, and leaves live ones alone.
  const post = async () => {
    const c = (await call('/v1/postcards', { method: 'POST', session: olle, body: { from: 'Olle', note: 'hi', photoCount: 1, days: 1, recipients: [{ channel: 'link' }] } })).json;
    for (const u of c.uploads) await call(new URL(u.url).pathname, { method: 'PUT', session: olle, body: u.kind === 'gif' ? gif : jpeg, type: u.kind === 'gif' ? 'image/gif' : 'image/jpeg' });
    await call(`/v1/postcards/${c.id}/publish`, { method: 'POST', session: olle });
    return { id: c.id, token: c.deliveries[0].token, photo: (await call(`/c/${c.deliveries[0].token}.json`)).json.photos[0].url };
  };
  const [old, live] = [await post(), await post()];
  const day = (await call(`/c/${live.token}.json`)).json;
  assert.ok(Math.abs(day.expiresAt - day.postedAt - 86_400_000) < 1000, 'a card can last a day');
  execSync(`npx wrangler d1 execute postcard --local --command "UPDATE postcards SET expires_at = 1 WHERE id = '${old.id}'"`, { stdio: 'ignore' });
  assert.equal((await call(`/c/${old.token}.json`)).status, 404, 'an expired card stops opening right away');
  assert.equal((await fetch(BASE + '/__scheduled?cron=17+*+*+*+*')).status, 200, 'run wrangler dev with --test-scheduled');
  assert.equal((await call(`/c/${old.token}.json`)).status, 404, 'expired card is gone');
  assert.equal((await fetch(old.photo)).status, 404, 'expired files are gone');
  assert.equal((await call(`/c/${live.token}.json`)).status, 200, 'live card survives');
  assert.equal((await fetch(live.photo)).status, 200, 'live files survive');
  console.log('smoke ok');
} finally {
  if (dev) process.kill(-dev.pid);
}
