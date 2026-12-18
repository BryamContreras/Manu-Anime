import assert from 'node:assert/strict';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { convertV4MiniflareOptions, Miniflare } from 'miniflare';
import { applyAccountMigration } from './account-migrations.js';
import { bundleWorker } from './workerd-bundle.js';

const origin = 'https://manu-anime.example';
const tokenHash = (token) => createHash('sha256').update(token).digest('base64url');
const requestPath = '/v1/social/requests';
const friendPath = '/v1/social/friends';
const presencePath = '/v1/social/presence';

async function socialService(t) {
  const runtime = new Miniflare(convertV4MiniflareOptions({
    script: await bundleWorker(fileURLToPath(new URL('../src/worker.js', import.meta.url))),
    modules: true,
    compatibilityDate: '2026-12-01',
    bindings: {
      AUTH_ORIGIN: origin,
      GOOGLE_CLIENT_ID: 'local-test-client',
      GOOGLE_CLIENT_SECRET: 'local-test-secret',
    },
    d1Databases: ['ACCOUNT_DB'],
  }));
  t.after(() => runtime.dispose());
  const db = await runtime.getD1Database('ACCOUNT_DB');
  await applyAccountMigration(db, '0001_accounts.sql');
  await applyAccountMigration(db, '0002_account_tier.sql');

  async function session(accountId) {
    const token = randomBytes(32).toString('base64url');
    await db.prepare('INSERT INTO account_sessions (token_hash, account_id, expires_at) VALUES (?, ?, ?)')
      .bind(tokenHash(token), accountId, Date.now() + 600_000).run();
    return token;
  }

  async function account(name, tier = 'standard') {
    const id = randomUUID();
    await db.prepare('INSERT INTO accounts (id, google_subject, display_name, tier) VALUES (?, ?, ?, ?)')
      .bind(id, `private-google-${id}`, name, tier).run();
    return { id, name, avatarUrl: null, tier, token: await session(id) };
  }

  const ana = await account('Ana Gómez');
  const mateo = await account('Máteo Peña', 'premium');
  const stranger = await account('Lara');
  await applyAccountMigration(db, '0003_social.sql');
  await applyAccountMigration(db, '0005_room_presence.sql');

  const fetch = (path, account, method = 'GET', value) => {
    const headers = {};
    if (account) headers.Authorization = `Bearer ${account.token}`;
    if (value !== undefined) headers['Content-Type'] = 'application/json';
    return runtime.dispatchFetch(new URL(path, origin), {
      method, headers, body: value === undefined ? undefined : JSON.stringify(value),
    });
  };
  return { fetch, session, ana, mateo, stranger, db };
}

function publicProfile({ id, name, tier, avatarUrl }) {
  return { id, name, tier, avatarUrl };
}

async function jsonOk(response) {
  const body = await response.json();
  assert.equal(response.status, 200, JSON.stringify(body));
  assert.equal(response.headers.get('Cache-Control'), 'no-store');
  return body;
}

test('search requires an official authenticated account and exposes only public fields', async (t) => {
  const { fetch, ana, mateo } = await socialService(t);
  assert.equal((await fetch(friendPath)).status, 401);
  assert.equal((await fetch('https://different.example/v1/social/search?q=mateo', ana)).status, 401);
  assert.equal((await fetch(presencePath, { token: 'invalid' }, 'POST', { status: 'online' })).status, 401);
  assert.deepEqual(await jsonOk(await fetch('/v1/social/search?q=MATEO', ana)), {
    results: [{ ...publicProfile(mateo), relation: 'none' }],
  });
  assert.deepEqual(await jsonOk(await fetch('/v1/social/search?q=ana', ana)), { results: [] });
  assert.deepEqual(await jsonOk(await fetch('/v1/social/search?q=%25_', ana)), { results: [] });
  assert.deepEqual(await jsonOk(await fetch('/v1/social/search?q=m', ana)), { results: [] });
  assert.equal((await fetch(requestPath, ana, 'POST', { accountId: ana.id })).status, 400);
  assert.equal((await fetch(requestPath, ana, 'POST', { accountId: randomUUID() })).status, 404);
});

test('two accounts can send, reject, cancel and accept without duplicate relationships', async (t) => {
  const { fetch, ana, mateo, stranger, db } = await socialService(t);
  const add = () => fetch(requestPath, ana, 'POST', { accountId: mateo.id });
  const receivedBy = (user, other, action) => fetch(`${requestPath}/${other.id}`, user, 'PATCH', { action });
  assert.deepEqual(await jsonOk(await add()), { ok: true });
  assert.deepEqual(await jsonOk(await add()), { ok: true });
  assert.equal((await fetch(requestPath, mateo, 'POST', { accountId: ana.id })).status, 409);
  assert.deepEqual(await jsonOk(await fetch(requestPath, ana)), {
    incoming: [], outgoing: [publicProfile(mateo)],
  });
  assert.deepEqual(await jsonOk(await fetch(requestPath, mateo)), {
    incoming: [publicProfile(ana)], outgoing: [],
  });
  assert.equal((await receivedBy(ana, mateo, 'accept')).status, 404);
  assert.equal((await receivedBy(mateo, ana, 'cancel')).status, 404);
  assert.equal((await receivedBy(stranger, ana, 'accept')).status, 404);
  assert.deepEqual(await jsonOk(await receivedBy(mateo, ana, 'decline')), { ok: true });
  assert.deepEqual(await jsonOk(await fetch(requestPath, ana)), { incoming: [], outgoing: [] });

  await jsonOk(await add());
  assert.deepEqual(await jsonOk(await receivedBy(ana, mateo, 'cancel')), { ok: true });
  assert.deepEqual(await jsonOk(await fetch(requestPath, mateo)), { incoming: [], outgoing: [] });

  const crossed = await Promise.all([
    add(),
    fetch(requestPath, mateo, 'POST', { accountId: ana.id }),
  ]);
  assert.deepEqual(crossed.map((row) => row.status).sort(), [200, 409]);
  const [sender, recipient] = crossed[0].ok ? [ana, mateo] : [mateo, ana];
  assert.deepEqual(await jsonOk(await receivedBy(recipient, sender, 'accept')), { ok: true });
  assert.equal((await receivedBy(sender, recipient, 'cancel')).status, 404);
  const saved = await db.prepare('SELECT COUNT(*) AS quantity FROM account_friendships').first();
  assert.equal(saved.quantity, 1);
  assert.deepEqual(await jsonOk(await fetch(friendPath, ana)), {
    friends: [{ ...publicProfile(mateo), presence: 'offline' }],
  });
  assert.deepEqual(await jsonOk(await fetch(friendPath, mateo)), {
    friends: [{ ...publicProfile(ana), presence: 'offline' }],
  });
  assert.deepEqual(await jsonOk(await fetch('/v1/social/search?q=mateo', ana)), {
    results: [{ ...publicProfile(mateo), relation: 'friend' }],
  });
});

test('room and online status are private, expire, and are independent across sessions', async (t) => {
  const { fetch, session, ana, mateo, stranger, db } = await socialService(t);
  const secondDevice = { ...mateo, token: await session(mateo.id) };
  await jsonOk(await fetch(requestPath, ana, 'POST', { accountId: mateo.id }));
  await jsonOk(await fetch(`${requestPath}/${ana.id}`, mateo, 'PATCH', { action: 'accept' }));
  await jsonOk(await fetch(presencePath, mateo, 'POST', { status: 'in_room', roomCode: 'M2P4GK9R' }));
  await jsonOk(await fetch(presencePath, mateo, 'POST', { status: 'in_room', roomCode: 'P2M4GK9R' }));
  const reported = await db.prepare('SELECT room_code FROM account_presence WHERE token_hash = ?')
    .bind(tokenHash(mateo.token)).first();
  assert.equal(reported.room_code, 'P2M4GK9R');
  await jsonOk(await fetch(presencePath, secondDevice, 'POST', { status: 'online' }));
  assert.deepEqual(await jsonOk(await fetch(friendPath, stranger)), { friends: [] });
  const search = await jsonOk(await fetch('/v1/social/search?q=mateo', stranger));
  assert.deepEqual(search, { results: [{ ...publicProfile(mateo), relation: 'none' }] });

  const status = async () => (await jsonOk(await fetch(friendPath, ana))).friends[0].presence;
  assert.equal(await status(), 'in_room');
  assert.deepEqual(await jsonOk(await fetch(friendPath, ana)), {
    friends: [{ ...publicProfile(mateo), presence: 'in_room' }],
  });
  await jsonOk(await fetch(presencePath, mateo, 'POST', { status: 'offline' }));
  assert.equal(await status(), 'online');
  await jsonOk(await fetch(presencePath, mateo, 'POST', { status: 'in_room' }));
  assert.equal(await status(), 'in_room');
  assert.equal((await fetch('/v1/auth/session', mateo, 'DELETE')).status, 204);
  assert.equal(await db.prepare('SELECT token_hash FROM account_presence WHERE token_hash = ?')
    .bind(tokenHash(mateo.token)).first(), null);
  assert.equal(await status(), 'online');

  await db.prepare('UPDATE account_presence SET expires_at = 1 WHERE token_hash = ?')
    .bind(tokenHash(secondDevice.token)).run();
  assert.equal(await status(), 'offline');
  assert.equal((await fetch(presencePath, secondDevice, 'POST', { status: 'playing' })).status, 400);
  assert.equal((await fetch(presencePath, mateo, 'POST', { status: 'in_room' })).status, 401);
});
