// Postcard Worker: JSON API for the app, web viewer, media, AASA, admin. One file on purpose.
import { rid, sha256, verifyAppleToken, type Jwks } from './auth';
import { adminPage, messagePage, viewerPage, type Card } from './html';

const DAY = 86_400_000;
const CHANNELS = ['messages', 'whatsapp', 'link'];
const LIFETIMES = [1, 7, 30, 365]; // days: a day, a week, a month, a year
// The last six are sold in the app (StoreKit).
// ponytail: the phone decides whether you own a paid stamp; check with the App Store Server API if cheating on a 3 kr stamp ever matters.
export const STAMPS = ['airmail', 'sun', 'mountain', 'city', 'flower', 'snow', 'leaf', 'heart', 'lighthouse', 'balloon', 'sailboat', 'moon', 'cactus', 'palm'];
const ID = '([0-9A-Za-z]{22})';
const now = () => Date.now();

const json = (data: unknown, status = 200) => Response.json(data, { status, headers: { 'cache-control': 'no-store' } });
const fail = (status: number, error: string) => json({ error }, status);
const html = (body: string, status = 200) =>
  new Response(body, { status, headers: { 'content-type': 'text/html; charset=utf-8', 'x-robots-tag': 'noindex, nofollow', 'cache-control': 'no-store' } });

export default {
  async fetch(req, env) {
    try {
      return await route(req, env);
    } catch (e) {
      if (e instanceof Response) return e; // validation helpers throw ready-made responses
      console.error(e);
      return fail(500, 'server');
    }
  },
  async scheduled(_event, env) {
    await sweep(env);
  },
} satisfies ExportedHandler<Env>;

async function route(req: Request, env: Env): Promise<Response> {
  const url = new URL(req.url);
  const { pathname: path } = url;
  const method = req.method;
  let m: RegExpMatchArray | null;

  if (path === '/.well-known/apple-app-site-association') {
    return Response.json({
      applinks: { details: [{ appIDs: [`${env.TEAM_ID}.${env.BUNDLE_ID}`], components: [{ '/': '/c/*' }] }] },
      appclips: { apps: [`${env.TEAM_ID}.${env.BUNDLE_ID}.Clip`] },
    });
  }

  if ((m = path.match(new RegExp(`^/c/${ID}(\\.json|/report)?$`)))) {
    await limit(req, env);
    const [, token, suffix] = m;
    if (suffix === '/report' && method === 'POST') return report(req, env, token);
    if (method !== 'GET') return fail(405, 'method');
    const card = await loadCard(env, token, url.origin);
    if (suffix === '.json') return card ? ('recalled' in card ? fail(410, 'recalled') : json(card)) : fail(404, 'not found');
    if (!card) return html(messagePage('This postcard couldn’t be found', 'It may have expired, or the link got cut short.'), 404);
    if ('recalled' in card) return html(messagePage('This postcard has been recalled', 'The sender has taken it back from the post.'), 410);
    return html(viewerPage(card, token, env));
  }

  if ((m = path.match(new RegExp(`^/m/(${ID.slice(1, -1)}\\.(?:jpg|gif))$`))) && method === 'GET') {
    const obj = await env.BUCKET.get(m[1]);
    if (!obj) return new Response('Not found', { status: 404 });
    return new Response(obj.body, {
      headers: {
        'content-type': obj.httpMetadata?.contentType ?? 'application/octet-stream',
        'cache-control': 'public, max-age=31536000, immutable', // keys are random and never reused
        'x-content-type-options': 'nosniff',
        etag: obj.httpEtag,
      },
    });
    // ponytail: media streams through the Worker; point images at an R2 custom domain if Worker request volume ever costs money.
  }

  if (path.startsWith('/v1/')) return api(req, env, url);
  if (path === '/admin' || path.startsWith('/admin/')) return admin(req, env, url);
  return new Response('Not found', { status: 404 }); // static files in public/ are served before the Worker runs
}

async function limit(req: Request, env: Env) {
  const { success } = await env.LIMITER.limit({ key: req.headers.get('cf-connecting-ip') ?? 'local' });
  if (!success) throw new Response('Too many requests', { status: 429 });
}

async function body(req: Request): Promise<any> {
  try {
    return await req.json();
  } catch {
    throw fail(400, 'bad json');
  }
}

function str(v: unknown, min: number, max: number): string {
  if (typeof v !== 'string' || v.trim().length < min || v.trim().length > max) throw fail(400, 'bad input');
  return v.trim();
}

/** The three address lines on the back of the card. */
function address(v: unknown): string {
  const s = str(v ?? '', 0, 120);
  if (s.split('\n').length > 3) throw fail(400, 'address');
  return s;
}

// ---------- API ----------

async function api(req: Request, env: Env, url: URL): Promise<Response> {
  const path = url.pathname, method = req.method;
  let m: RegExpMatchArray | null;

  if (path === '/v1/auth/apple' && method === 'POST') {
    const { identityToken } = await body(req);
    let sub: string;
    try {
      const keys = await (await fetch('https://appleid.apple.com/auth/keys', { cf: { cacheTtl: 3600 } })).json<Jwks>();
      sub = await verifyAppleToken(identityToken, env.BUNDLE_ID, keys);
    } catch {
      return fail(401, 'invalid token');
    }
    return json({ session: await signIn(env, sub) });
  }
  if (path === '/v1/auth/dev' && method === 'POST' && env.DEV_AUTH === '1') {
    return json({ session: await signIn(env, 'dev:' + str((await body(req)).name, 1, 40)) });
  }

  const me = await auth(req, env);

  if (path === '/v1/postcards' && method === 'POST') return create(req, env, me, url.origin);
  if ((m = path.match(new RegExp(`^/v1/postcards/${ID}/media/${ID}$`))) && method === 'PUT') return upload(req, env, me, m[1], m[2]);
  if ((m = path.match(new RegExp(`^/v1/postcards/${ID}/publish$`))) && method === 'POST') return publish(env, me, m[1]);
  if ((m = path.match(new RegExp(`^/v1/postcards/${ID}$`))) && method === 'PATCH') {
    // Fix the writing after it's posted (a typo, a forgotten line). Photos stay as they are.
    const b = await body(req);
    const note = b.note === undefined ? null : str(b.note, 0, 1000);
    const addr = b.address === undefined ? null : address(b.address);
    const r = await env.DB.prepare(
      `UPDATE postcards SET note = COALESCE(?1, note), address = COALESCE(?2, address) WHERE id = ?3 AND sender_id = ?4 AND status != 'recalled'`,
    ).bind(note, addr, m[1], me).run();
    return r.meta.changes ? json({ ok: true }) : fail(404, 'not found');
  }
  if ((m = path.match(new RegExp(`^/v1/postcards/${ID}$`))) && method === 'DELETE') {
    if (!(await env.DB.prepare('SELECT 1 FROM postcards WHERE id = ? AND sender_id = ?').bind(m[1], me).first())) return fail(404, 'not found');
    await recall(env, m[1]);
    return json({ ok: true });
  }
  if (path === '/v1/shoebox' && method === 'GET') {
    // The shoebox itself lives on the phone; this only tells the app which recipients saved their card (§18).
    const { results } = await env.DB.prepare(
      `SELECT p.id, p.status, d.token, d.claimed_by IS NOT NULL AS claimed
       FROM postcards p JOIN deliveries d ON d.postcard_id = p.id WHERE p.sender_id = ? AND p.status != 'draft'`,
    ).bind(me).all();
    return json({ deliveries: results });
  }
  if (path === '/v1/mailbox' && method === 'GET') return mailbox(env, me);
  if (path === '/v1/claims' && method === 'POST') {
    const { tokens } = await body(req);
    if (!Array.isArray(tokens) || tokens.length > 100 || !tokens.every((t) => /^[0-9A-Za-z]{22}$/.test(t))) return fail(400, 'tokens');
    await env.DB.prepare(
      `UPDATE deliveries SET claimed_by = ?1
       WHERE token IN (SELECT value FROM json_each(?2)) AND claimed_by IS NULL AND recalled_at IS NULL
         AND postcard_id IN (SELECT id FROM postcards WHERE status = 'published' AND sender_id != ?1
           AND sender_id NOT IN (SELECT blocked_user_id FROM blocks WHERE user_id = ?1))`,
    ).bind(me, JSON.stringify(tokens)).run();
    return mailbox(env, me);
  }
  if (path === '/v1/blocks' && method === 'POST') {
    const { token } = await body(req);
    await env.DB.prepare(
      `INSERT OR IGNORE INTO blocks SELECT ?1, p.sender_id FROM deliveries d JOIN postcards p ON p.id = d.postcard_id
       WHERE d.token = ?2 AND p.sender_id != ?1`,
    ).bind(me, String(token)).run();
    return json({ ok: true });
  }
  if (path === '/v1/account' && method === 'DELETE') {
    const { results } = await env.DB.prepare('SELECT m.r2_key FROM media m JOIN postcards p ON p.id = m.postcard_id WHERE p.sender_id = ?')
      .bind(me).all<{ r2_key: string }>();
    await deleteObjects(env, results.map((r) => r.r2_key));
    await env.DB.prepare('DELETE FROM users WHERE id = ?').bind(me).run(); // cascades to sessions, postcards, media, deliveries, blocks
    return json({ ok: true });
  }
  return fail(404, 'not found');
}

async function signIn(env: Env, sub: string): Promise<string> {
  await env.DB.prepare('INSERT INTO users (id, apple_sub, created_at) VALUES (?, ?, ?) ON CONFLICT(apple_sub) DO NOTHING').bind(rid(), sub, now()).run();
  const user = await env.DB.prepare('SELECT id, suspended_at FROM users WHERE apple_sub = ?').bind(sub).first<{ id: string; suspended_at: number | null }>();
  if (!user || user.suspended_at) throw fail(403, 'suspended');
  const token = rid() + rid();
  // ponytail: one long-lived, revocable session (stored hashed); add refresh tokens if the threat model ever needs them.
  await env.DB.prepare('INSERT INTO sessions VALUES (?, ?, ?)').bind(await sha256(token), user.id, now() + 180 * DAY).run();
  return token;
}

async function auth(req: Request, env: Env): Promise<string> {
  const token = req.headers.get('authorization')?.match(/^Bearer ([0-9A-Za-z]{44})$/)?.[1];
  if (!token) throw fail(401, 'auth');
  const row = await env.DB.prepare(
    'SELECT u.id, u.suspended_at FROM sessions s JOIN users u ON u.id = s.user_id WHERE s.token_hash = ? AND s.expires_at > ?',
  ).bind(await sha256(token), now()).first<{ id: string; suspended_at: number | null }>();
  if (!row) throw fail(401, 'auth');
  if (row.suspended_at) throw fail(403, 'suspended');
  return row.id;
}

async function create(req: Request, env: Env, me: string, origin: string): Promise<Response> {
  const b = await body(req);
  const from = str(b.from, 1, 40);
  const note = str(b.note ?? '', 0, 1000);
  const addr = address(b.address);
  const stamp = STAMPS.includes(b.stamp) ? b.stamp : 'airmail';
  const city = b.postmarkCity ? str(b.postmarkCity, 1, 60) : null;
  const days = b.days ?? 365;
  if (!LIFETIMES.includes(days)) return fail(400, 'days');
  const photos = b.photoCount;
  if (!Number.isInteger(photos) || photos < 1 || photos > 10) return fail(400, 'photoCount');
  const recipients = b.recipients;
  if (!Array.isArray(recipients) || recipients.length < 1 || recipients.length > 100 || !recipients.every((r) => CHANNELS.includes(r?.channel)))
    return fail(400, 'recipients');
  const today = await env.DB.prepare('SELECT count(*) AS n FROM postcards WHERE sender_id = ? AND created_at > ?').bind(me, now() - DAY).first<number>('n');
  if ((today ?? 0) >= 50) return fail(429, 'daily limit'); // nobody posts 50 real postcards a day

  const id = rid(), t = now();
  const media = [{ kind: 'gif', position: 0 }, { kind: 'og', position: 0 }];
  for (let i = 0; i < photos; i++) media.push({ kind: 'photo', position: i }, { kind: 'thumb', position: i });
  const rows = media.map((x) => ({ ...x, id: rid(), key: rid() + (x.kind === 'gif' ? '.gif' : '.jpg') }));
  const tokens = recipients.map(() => rid());
  await env.DB.batch([
    env.DB.prepare('INSERT INTO postcards (id, sender_id, sender_name, note, stamp_id, postmark_city, status, created_at, lifetime_days, address) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)')
      .bind(id, me, from, note, stamp, city, 'draft', t, days, addr),
    ...rows.map((r) => env.DB.prepare('INSERT INTO media (id, postcard_id, kind, position, r2_key) VALUES (?, ?, ?, ?, ?)').bind(r.id, id, r.kind, r.position, r.key)),
    ...tokens.map((tok, i) => env.DB.prepare('INSERT INTO deliveries (token, postcard_id, channel, created_at) VALUES (?, ?, ?, ?)').bind(tok, id, recipients[i].channel, t)),
  ]);
  return json({
    id,
    uploads: rows.map((r) => ({ kind: r.kind, position: r.position, url: `${origin}/v1/postcards/${id}/media/${r.id}` })),
    deliveries: tokens.map((token) => ({ token, url: `${origin}/c/${token}` })),
  });
}

async function upload(req: Request, env: Env, me: string, id: string, mediaId: string): Promise<Response> {
  const row = await env.DB.prepare(
    `SELECT m.kind, m.r2_key FROM media m JOIN postcards p ON p.id = m.postcard_id
     WHERE m.id = ? AND p.id = ? AND p.sender_id = ? AND p.status = 'draft'`,
  ).bind(mediaId, id, me).first<{ kind: string; r2_key: string }>();
  if (!row) return fail(404, 'not found');
  const type = row.kind === 'gif' ? 'image/gif' : 'image/jpeg';
  if (req.headers.get('content-type') !== type) return fail(415, 'expected ' + type);
  const bytes = Number(req.headers.get('content-length'));
  if (!(bytes > 0 && bytes <= 5_000_000)) return fail(413, 'too large');
  // ponytail: uploads stream through the Worker (streaming costs no CPU); switch to presigned R2 URLs if request volume matters.
  await env.BUCKET.put(row.r2_key, req.body, { httpMetadata: { contentType: type } });
  await env.DB.prepare('UPDATE media SET bytes = ? WHERE id = ?').bind(bytes, mediaId).run();
  return json({ ok: true });
}

async function publish(env: Env, me: string, id: string): Promise<Response> {
  const t = now();
  const r = await env.DB.prepare(
    `UPDATE postcards SET status = 'published', published_at = ?1, expires_at = ?1 + lifetime_days * ?2
     WHERE id = ?3 AND sender_id = ?4 AND status = 'draft' AND NOT EXISTS (SELECT 1 FROM media WHERE postcard_id = ?3 AND bytes IS NULL)`,
  ).bind(t, DAY, id, me).run();
  if (r.meta.changes) return json({ ok: true });
  const status = await env.DB.prepare('SELECT status FROM postcards WHERE id = ? AND sender_id = ?').bind(id, me).first<string>('status');
  if (status === 'published') return json({ ok: true }); // a retried publish
  return status ? fail(409, 'missing uploads') : fail(404, 'not found');
}

async function mailbox(env: Env, me: string): Promise<Response> {
  const { results } = await env.DB.prepare(
    `SELECT d.token FROM deliveries d JOIN postcards p ON p.id = d.postcard_id
     WHERE d.claimed_by = ?1 AND p.status = 'published' AND d.recalled_at IS NULL
       AND p.sender_id NOT IN (SELECT blocked_user_id FROM blocks WHERE user_id = ?1)`,
  ).bind(me).all<{ token: string }>();
  return json({ tokens: results.map((r) => r.token) });
}

async function deleteObjects(env: Env, keys: string[]) {
  for (let i = 0; i < keys.length; i += 1000) await env.BUCKET.delete(keys.slice(i, i + 1000));
}

/** Kill every link, delete the files, forget the note. */
async function recall(env: Env, id: string) {
  const { results } = await env.DB.prepare('SELECT r2_key FROM media WHERE postcard_id = ?').bind(id).all<{ r2_key: string }>();
  await deleteObjects(env, results.map((r) => r.r2_key));
  await env.DB.batch([
    env.DB.prepare(`UPDATE postcards SET status = 'recalled', note = '', address = '', expires_at = COALESCE(expires_at, ?2) WHERE id = ?1`).bind(id, now() + 30 * DAY),
    env.DB.prepare('UPDATE deliveries SET recalled_at = ? WHERE postcard_id = ? AND recalled_at IS NULL').bind(now(), id),
    env.DB.prepare('DELETE FROM media WHERE postcard_id = ?').bind(id),
  ]);
}

// ---------- Public card ----------

export async function loadCard(env: Env, token: string, origin: string): Promise<Card | { recalled: true } | null> {
  const c = await env.DB.prepare(
    `SELECT p.id, p.sender_name, p.note, p.address, p.stamp_id, p.postmark_city, p.status, p.published_at, p.expires_at, d.recalled_at
     FROM deliveries d JOIN postcards p ON p.id = d.postcard_id WHERE d.token = ?`,
  ).bind(token).first<{ id: string; sender_name: string; note: string; address: string; stamp_id: string; postmark_city: string | null; status: string; published_at: number; expires_at: number; recalled_at: number | null }>();
  if (!c || c.status === 'draft') return null;
  if (c.expires_at < now()) return null; // past its time; the hourly sweep deletes the files
  if (c.status === 'recalled' || c.recalled_at) return { recalled: true };
  const { results } = await env.DB.prepare('SELECT kind, position, r2_key FROM media WHERE postcard_id = ? ORDER BY position')
    .bind(c.id).all<{ kind: string; position: number; r2_key: string }>();
  const url = (kind: string, i = 0) => `${origin}/m/${results.find((x) => x.kind === kind && x.position === i)?.r2_key}`;
  return {
    from: c.sender_name,
    note: c.note,
    address: c.address,
    stamp: c.stamp_id,
    city: c.postmark_city,
    postedAt: c.published_at,
    expiresAt: c.expires_at,
    photos: results.filter((x) => x.kind === 'photo').map((x) => ({ url: url('photo', x.position), thumb: url('thumb', x.position) })),
    gif: url('gif'),
    og: url('og'),
  };
}

async function report(req: Request, env: Env, token: string): Promise<Response> {
  const isJson = req.headers.get('content-type')?.includes('json');
  const f = isJson ? await body(req) : Object.fromEntries(await req.formData());
  const reason = [f.reason, f.details].filter((x) => typeof x === 'string' && x.trim()).join(': ').slice(0, 1000) || 'unspecified';
  const postcard = await env.DB.prepare('SELECT postcard_id FROM deliveries WHERE token = ?').bind(token).first<string>('postcard_id');
  if (!postcard) return isJson ? fail(404, 'not found') : html(messagePage('This postcard couldn’t be found', ''), 404);
  await env.DB.prepare('INSERT INTO reports VALUES (?, ?, ?, ?, ?, ?)').bind(rid(), token, postcard, reason, now(), 'open').run();
  return isJson ? json({ ok: true }) : html(messagePage('Thank you', 'We’ll take a look at this postcard soon.'));
}

// ---------- Admin (moderation, §19) ----------

async function admin(req: Request, env: Env, url: URL): Promise<Response> {
  const given = req.headers.get('authorization')?.match(/^Basic (.+)$/)?.[1];
  const enc = async (s: string) => new TextEncoder().encode(await sha256(s));
  const ok = env.ADMIN_PASSWORD && given &&
    crypto.subtle.timingSafeEqual(await enc(atob(given).split(':').slice(1).join(':')), await enc(env.ADMIN_PASSWORD));
  if (!ok) return new Response('Admin only', { status: 401, headers: { 'www-authenticate': 'Basic realm="Postcard admin"' } });

  if (req.method === 'POST') {
    if (req.headers.get('origin') !== url.origin) return fail(403, 'origin'); // basic auth rides along cross-site; refuse CSRF
    const id = url.pathname.match(/^\/admin\/reports\/([0-9A-Za-z]{22})$/)?.[1];
    const rep = id && (await env.DB.prepare('SELECT postcard_id FROM reports WHERE id = ?').bind(id).first<string>('postcard_id'));
    if (!rep) return fail(404, 'not found');
    const action = (await req.formData()).get('action');
    if (action === 'recall' || action === 'suspend') await recall(env, rep);
    if (action === 'suspend') {
      await env.DB.batch([
        env.DB.prepare('UPDATE users SET suspended_at = ? WHERE id = (SELECT sender_id FROM postcards WHERE id = ?)').bind(now(), rep),
        env.DB.prepare('DELETE FROM sessions WHERE user_id = (SELECT sender_id FROM postcards WHERE id = ?)').bind(rep),
      ]);
    }
    await env.DB.prepare('UPDATE reports SET status = ? WHERE postcard_id = ? AND status = ?')
      .bind(action === 'dismiss' ? 'dismissed' : 'actioned', rep, 'open').run();
    return Response.redirect(url.origin + '/admin', 303);
  }

  const { results } = await env.DB.prepare(
    `SELECT r.id, r.reason, r.created_at, r.token, p.sender_name, p.note, p.status
     FROM reports r LEFT JOIN postcards p ON p.id = r.postcard_id WHERE r.status = 'open' ORDER BY r.created_at LIMIT 200`,
  ).all<{ id: string; reason: string; created_at: number; token: string; sender_name: string | null; note: string | null; status: string | null }>();
  return html(adminPage(results));
}

// ---------- Hourly cleanup (expiry §16, stale drafts, old sessions) ----------

export async function sweep(env: Env) {
  const t = now();
  // ponytail: 5 batches of 200 per day; raise (or loop until empty on the paid plan) once volume passes ~1000 cards/day.
  for (let i = 0; i < 5; i++) {
    const { results } = await env.DB.prepare(
      `SELECT id FROM postcards WHERE (status != 'draft' AND expires_at < ?1) OR (status = 'draft' AND created_at < ?2) LIMIT 200`,
    ).bind(t, t - 2 * DAY).all<{ id: string }>();
    if (!results.length) break;
    const ids = JSON.stringify(results.map((r) => r.id));
    const keys = await env.DB.prepare('SELECT r2_key FROM media WHERE postcard_id IN (SELECT value FROM json_each(?))').bind(ids).all<{ r2_key: string }>();
    await deleteObjects(env, keys.results.map((r) => r.r2_key));
    await env.DB.prepare('DELETE FROM postcards WHERE id IN (SELECT value FROM json_each(?))').bind(ids).run();
  }
  await env.DB.prepare('DELETE FROM sessions WHERE expires_at < ?').bind(t).run();
}
