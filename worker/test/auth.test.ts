// Run: node --experimental-strip-types test/auth.test.ts
import assert from 'node:assert/strict';
import { rid, verifyAppleToken } from '../src/auth.ts';

const { publicKey, privateKey } = await crypto.subtle.generateKey(
  { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' }, true, ['sign', 'verify']);
const jwks = { keys: [{ ...(await crypto.subtle.exportKey('jwk', publicKey)), kid: 'k1' }] };
const b64 = (x: object | Uint8Array) => Buffer.from(x instanceof Uint8Array ? x : JSON.stringify(x)).toString('base64url');
async function token(claims: object, kid = 'k1') {
  const unsigned = `${b64({ alg: 'RS256', kid })}.${b64(claims)}`;
  const sig = new Uint8Array(await crypto.subtle.sign('RSASSA-PKCS1-v1_5', privateKey, new TextEncoder().encode(unsigned)));
  return `${unsigned}.${b64(sig)}`;
}
const good = { iss: 'https://appleid.apple.com', aud: 'com.example.postcard', sub: 'apple-123', exp: Date.now() / 1000 + 600 };

assert.equal(await verifyAppleToken(await token(good), 'com.example.postcard', jwks), 'apple-123');
for (const [why, t] of [
  ['wrong audience', await token({ ...good, aud: 'com.evil.app' })],
  ['wrong issuer', await token({ ...good, iss: 'https://evil.example' })],
  ['expired', await token({ ...good, exp: Date.now() / 1000 - 1 })],
  ['unknown key', await token(good, 'k2')],
  ['tampered payload', (await token(good)).replace(/\.[^.]+\./, `.${b64({ ...good, sub: 'someone-else' })}.`)],
  ['garbage', 'not.a.jwt'],
] as const) {
  await assert.rejects(verifyAppleToken(t, 'com.example.postcard', jwks), Error, why);
}

const ids = new Set(Array.from({ length: 1000 }, rid));
assert.equal(ids.size, 1000);
assert.ok([...ids].every((id) => /^[0-9A-Za-z]{22}$/.test(id)));
console.log('auth ok');
