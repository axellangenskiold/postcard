// Pure WebCrypto helpers: no Worker bindings, so test/auth.test.ts can run them in plain Node.

const B62 = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';

/** 128 random bits as 22 base62 chars. Base62, not base64url: `_` turns into italics in WhatsApp. */
export function rid(): string {
  let n = 0n;
  for (const b of crypto.getRandomValues(new Uint8Array(16))) n = (n << 8n) | BigInt(b);
  let s = '';
  for (let i = 0; i < 22; i++) { s = B62[Number(n % 62n)] + s; n /= 62n; }
  return s;
}

export async function sha256(s: string): Promise<string> {
  const h = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s));
  return [...new Uint8Array(h)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

const b64url = (s: string) => Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0));

export type Jwks = { keys: (JsonWebKey & { kid: string })[] };

/** Verifies a Sign in with Apple identity token. Returns the Apple user id (`sub`) or throws. */
export async function verifyAppleToken(token: string, audience: string, jwks: Jwks, now = Date.now() / 1000): Promise<string> {
  const parts = String(token).split('.');
  if (parts.length !== 3) throw new Error('malformed token');
  const [h, p, sig] = parts;
  const header = JSON.parse(new TextDecoder().decode(b64url(h)));
  const claims = JSON.parse(new TextDecoder().decode(b64url(p)));
  if (header.alg !== 'RS256') throw new Error('bad alg');
  const jwk = jwks.keys.find((k) => k.kid === header.kid);
  if (!jwk) throw new Error('unknown key');
  const key = await crypto.subtle.importKey('jwk', jwk, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['verify']);
  const ok = await crypto.subtle.verify('RSASSA-PKCS1-v1_5', key, b64url(sig), new TextEncoder().encode(`${h}.${p}`));
  if (!ok) throw new Error('bad signature');
  if (claims.iss !== 'https://appleid.apple.com') throw new Error('bad issuer');
  if (claims.aud !== audience) throw new Error('bad audience');
  if (!(claims.exp > now)) throw new Error('expired');
  if (!claims.sub) throw new Error('no subject');
  // ponytail: no nonce check; add a server-issued nonce if token replay within its 10 min lifetime becomes a concern.
  return claims.sub;
}
