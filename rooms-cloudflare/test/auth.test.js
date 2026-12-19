import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { deflateSync } from 'node:zlib';
import { exportJWK, generateKeyPair, SignJWT } from 'jose';
import { convertV4MiniflareOptions, Miniflare } from 'miniflare';
import { applyAccountMigration } from './account-migrations.js';
import { bundleWorker } from './workerd-bundle.js';

const origin = 'https://manu-anime.example';
const clientId = 'test.apps.googleusercontent.com';
const clientSecret = 'test-only-secret';
const callback = '/v1/auth/google/callback';
const issuer = 'https://accounts.google.com';
const verifiedEmail = 'ana@example.com';
const { privateKey, publicKey } = await generateKeyPair('RS256', { extractable: true });
const jwk = { ...await exportJWK(publicKey), kid: 'rooms-test-key', use: 'sig', alg: 'RS256' };

async function service(t, { beforeTierMigration } = {}) {
  const pendingCodes = new Map();
  const runtime = new Miniflare(convertV4MiniflareOptions({
    script: await bundleWorker(fileURLToPath(new URL('./auth-fixture.js', import.meta.url))),
    modules: true,
    compatibilityDate: '2026-12-01',
    bindings: { AUTH_ORIGIN: origin, GOOGLE_CLIENT_ID: clientId, GOOGLE_CLIENT_SECRET: clientSecret },
    d1Databases: ['ACCOUNT_DB'],
    outboundService: async (request) => {
      if (request.url === 'https://www.googleapis.com/oauth2/v3/certs') {
        return Response.json({ keys: [jwk] });
      }
      if (request.url !== 'https://oauth2.googleapis.com/token' || request.method !== 'POST') {
        return new Response(null, { status: 404 });
      }
      const params = new URLSearchParams(await request.text());
      const code = params.get('code');
      const pending = pendingCodes.get(code);
      if (!pending) return new Response(null, { status: 400 });
      pendingCodes.delete(code);
      assert.equal(params.get('client_id'), clientId);
      assert.equal(params.get('client_secret'), clientSecret);
      assert.equal(params.get('redirect_uri'), origin + callback);
      assert.equal(createHash('sha256').update(params.get('code_verifier')).digest('base64url'), pending.challenge);
      const idToken = await new SignJWT({
        nonce: pending.nonce, name: 'Ana Gómez', picture: 'https://lh3.googleusercontent.com/profile123',
        email: verifiedEmail, email_verified: true, ...pending.claims,
      }).setProtectedHeader({ alg: 'RS256', kid: jwk.kid }).setIssuer(issuer)
        .setAudience(clientId).setIssuedAt().setExpirationTime('5m').setSubject(pending.subject)
        .sign(privateKey);
      return Response.json({ id_token: idToken });
    },
  }));
  t.after(() => runtime.dispose());
  const db = await runtime.getD1Database('ACCOUNT_DB');
  await applyAccountMigration(db, '0001_accounts.sql');
  if (beforeTierMigration) await beforeTierMigration(db);
  await applyAccountMigration(db, '0002_account_tier.sql');
  await applyAccountMigration(db, '0006_account_google_email.sql');
  const fetch = (path, options) => runtime.dispatchFetch(new URL(path, origin), options);
  let codeIndex = 0;

  async function start() {
    const result = await fetch('/v1/auth/start', { method: 'POST' });
    assert.equal(result.status, 200);
    const attempt = await result.json();
    const url = new URL(attempt.authorizationUrl);
    assert.equal(url.origin, issuer);
    assert.equal(url.searchParams.get('scope'), 'openid profile email');
    assert.equal(url.searchParams.get('code_challenge_method'), 'S256');
    assert.equal(url.searchParams.get('redirect_uri'), origin + callback);
    assert.ok(!attempt.authorizationUrl.includes(attempt.pollToken));
    return { ...attempt, url };
  }

  async function finish(attempt, { wrongNonce = false, subject = 'google-only-identity', claims } = {}) {
    const code = `fake-google-authorization-${++codeIndex}`;
    pendingCodes.set(code, {
      nonce: wrongNonce ? 'wrong-nonce' : attempt.url.searchParams.get('nonce'),
      challenge: attempt.url.searchParams.get('code_challenge'),
      subject, claims,
    });
    return fetch(`${callback}?state=${attempt.url.searchParams.get('state')}&code=${code}`);
  }

  const poll = (attempt, token = attempt.pollToken) => fetch('/v1/auth/poll', {
    method: 'POST', headers: authHeader(token), body: JSON.stringify({ attemptId: attempt.attemptId }),
  });
  async function signIn(options) {
    const attempt = await start();
    assert.equal((await finish(attempt, options)).status, 200);
    const session = await poll(attempt);
    assert.equal(session.status, 200);
    return session.json();
  }
  return { fetch, start, finish, poll, signIn, db };
}

const authHeader = (token) => ({ Authorization: `Bearer ${token}` });

test('Google authorization validates its signed response and issues one app session', async (t) => {
  const { fetch, start, finish, poll, db } = await service(t);
  assert.deepEqual(await (await fetch('/v1/auth/status')).json(), { available: true });
  assert.deepEqual(await (await fetch('https://unofficial.example/v1/auth/status')).json(), { available: false });
  const attempt = await start();
  assert.equal((await poll(attempt)).status, 202);
  assert.equal((await poll(attempt, 'A'.repeat(43))).status, 410);
  assert.equal((await finish(attempt)).status, 200);
  assert.equal((await finish(attempt)).status, 400);

  const claims = await Promise.all([poll(attempt), poll(attempt)]);
  assert.deepEqual(claims.map((claim) => claim.status).sort(), [200, 410]);
  const signedIn = await claims.find((claim) => claim.ok).json();
  const { profile, sessionToken } = signedIn;
  assert.ok(!JSON.stringify(signedIn).includes(verifiedEmail));
  assert.deepEqual(profile, {
    id: profile.id,
    name: 'Ana Gómez',
    tier: 'standard',
    avatarUrl: 'https://lh3.googleusercontent.com/profile123',
  });
  assert.notEqual(profile.id, 'google-only-identity');
  assert.equal((await db.prepare('SELECT google_email FROM accounts WHERE id = ?').bind(profile.id).first()).google_email,
    verifiedEmail);
  assert.notEqual((await db.prepare('SELECT token_hash FROM account_sessions').first()).token_hash, sessionToken);
  assert.equal((await db.prepare('SELECT COUNT(*) AS count FROM account_sessions').first()).count, 1);

  const headers = authHeader(sessionToken);
  assert.deepEqual(await (await fetch('/v1/account', { headers })).json(), { profile });
  const updated = await fetch('/v1/account', { method: 'PATCH', headers, body: JSON.stringify({ name: 'Ana 🌙' }) });
  assert.equal((await updated.json()).profile.name, 'Ana 🌙');

  const forgedTier = await fetch('/v1/account', {
    method: 'PATCH', headers, body: JSON.stringify({ name: 'Nombre alterno', tier: 'premium' }),
  });
  assert.equal(forgedTier.status, 400);
  assert.deepEqual((await (await fetch('/v1/account', { headers })).json()).profile, {
    ...profile, name: 'Ana 🌙',
  });

  await db.prepare("UPDATE accounts SET tier = 'premium' WHERE id = ?").bind(profile.id).run();

  const second = await start();
  const newEmail = 'ana.nueva@example.com';
  assert.equal((await finish(second, { claims: { email: newEmail } })).status, 200);
  const same = (await (await poll(second)).json()).profile;
  assert.equal(same.id, profile.id);
  assert.equal(same.name, 'Ana 🌙');
  assert.equal(same.tier, 'premium');
  assert.equal((await db.prepare('SELECT google_email FROM accounts WHERE id = ?').bind(profile.id).first()).google_email,
    newEmail);

  assert.equal((await fetch('/v1/auth/session', { method: 'DELETE', headers })).status, 204);
  assert.equal((await fetch('/v1/account', { headers })).status, 401);
});

test('upgrading the account schema defaults existing profiles and preserves sessions', async (t) => {
  const token = 'B'.repeat(43);
  const id = 'existing-account';
  const { fetch, db, signIn } = await service(t, {
    beforeTierMigration: async (oldDb) => {
      await oldDb.batch([
        oldDb.prepare('INSERT INTO accounts (id, google_subject, display_name) VALUES (?, ?, ?)')
          .bind(id, 'existing-google-subject', 'Rosa'),
        oldDb.prepare('INSERT INTO account_sessions (token_hash, account_id, expires_at) VALUES (?, ?, ?)')
          .bind(createHash('sha256').update(token).digest('base64url'), id, Date.now() + 60000),
      ]);
    },
  });
  const account = await fetch('/v1/account', { headers: authHeader(token) });
  assert.equal(account.status, 200);
  assert.deepEqual((await account.json()).profile, { id, name: 'Rosa', avatarUrl: null, tier: 'standard' });
  await assert.rejects(db.prepare("UPDATE accounts SET tier = 'administrator' WHERE id = ?").bind(id).run(), /CHECK constraint/);
  const storedEmail = async () => (await db.prepare('SELECT google_email FROM accounts WHERE id = ?').bind(id).first()).google_email;
  assert.equal(await storedEmail(), null);

  const { profile } = await signIn({ subject: 'existing-google-subject' });
  assert.deepEqual(profile, { id, name: 'Rosa', avatarUrl: null, tier: 'standard' });
  assert.equal(await storedEmail(), verifiedEmail);
  assert.deepEqual(await (await fetch('/v1/account', { headers: authHeader(token) })).json(), { profile });
});

test('only a valid address verified by Google can be saved to the account', async (t) => {
  const { db, signIn } = await service(t);
  const { profile } = await signIn();
  const storedEmail = async () => (await db.prepare('SELECT google_email FROM accounts WHERE id = ?')
    .bind(profile.id).first()).google_email;
  assert.equal(await storedEmail(), verifiedEmail);

  for (const claims of [
    { email: 'pending@example.com', email_verified: false },
    { email: 'not-an-address', email_verified: true },
    { email: undefined },
    { email_verified: undefined },
    { email_verified: 'true' },
  ]) {
    assert.deepEqual((await signIn({ claims })).profile, profile);
    assert.equal(await storedEmail(), null);
    await signIn();
    assert.equal(await storedEmail(), verifiedEmail);
  }
});

test('email lookup ignores case and cannot merge two Google identities', async (t) => {
  const { db, signIn } = await service(t);
  const first = (await signIn()).profile;
  const second = (await signIn({ subject: 'other-google-identity' })).profile;
  assert.notEqual(first.id, second.id);

  const { results } = await db.prepare('SELECT id FROM accounts WHERE google_email = ? ORDER BY id')
    .bind(verifiedEmail.toUpperCase()).all();
  assert.deepEqual(results.map((row) => row.id), [first.id, second.id].sort());
});

test('account upload validates an actual PNG and serves only its pixel data', async (t) => {
  const { fetch, start, finish, poll } = await service(t);
  const attempt = await start();
  assert.equal((await finish(attempt)).status, 200);
  const { profile, sessionToken } = await (await poll(attempt)).json();
  const headers = { ...authHeader(sessionToken), 'Content-Type': 'image/png' };
  const upload = (body) => fetch('/v1/account/avatar', { method: 'PUT', headers, body });
  assert.equal((await upload(Buffer.from('<script>'))).status, 400);
  assert.equal((await upload(image(257))).status, 400);
  const body = image(1);
  const custom = await upload(body);
  assert.equal(custom.status, 200);
  const customProfile = (await custom.json()).profile;
  assert.equal(customProfile.id, profile.id);
  assert.equal(customProfile.tier, profile.tier);
  assert.match(customProfile.avatarUrl, /^https:\/\/manu-anime\.example\/v1\/avatars\//);
  const photo = await fetch(customProfile.avatarUrl);
  assert.equal(photo.status, 200);
  assert.equal(photo.headers.get('Content-Type'), 'image/png');
  const cleaned = Buffer.from(await photo.arrayBuffer());
  assert.ok(cleaned.byteLength < body.byteLength);
  assert.ok(!cleaned.includes('remove-me'));
  assert.equal((await upload(cleaned)).status, 200);
});

test('invalid OAuth nonces never authenticate a poll and login requests are bounded', async (t) => {
  const { fetch, start, finish, poll } = await service(t);
  const attempt = await start();
  assert.equal((await finish(attempt, { wrongNonce: true })).status, 400);
  assert.equal((await poll(attempt)).status, 400);
  assert.equal((await fetch('/v1/auth/start', { method: 'POST', body: 'x'.repeat(4097) })).status, 413);
  for (let index = 0; index < 13; index++) {
    const result = await fetch('/v1/auth/start', {
      method: 'POST', headers: { 'CF-Connecting-IP': '192.0.2.178' },
    });
    assert.equal(result.status, index < 12 ? 200 : 429);
  }
});

function image(width) {
  const header = Buffer.alloc(13);
  header.writeUInt32BE(width, 0);
  header.writeUInt32BE(1, 4);
  header[8] = 8;
  header[9] = 6;
  return Buffer.concat([
    Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]),
    chunk('IHDR', header), chunk('tEXt', Buffer.from('metadata\0remove-me')),
    chunk('IDAT', deflateSync(Buffer.alloc(width * 4 + 1))), chunk('IEND', Buffer.alloc(0)),
  ]);
}

function chunk(type, data) {
  const payload = Buffer.concat([Buffer.from(type), data]);
  let crc = 0xffffffff;
  for (const byte of payload) {
    crc ^= byte;
    for (let bit = 0; bit < 8; bit++) crc = (crc >>> 1) ^ ((crc & 1) ? 0xedb88320 : 0);
  }
  const size = Buffer.alloc(4);
  size.writeUInt32BE(data.byteLength);
  const checksum = Buffer.alloc(4);
  checksum.writeUInt32BE((crc ^ 0xffffffff) >>> 0);
  return Buffer.concat([size, payload, checksum]);
}
