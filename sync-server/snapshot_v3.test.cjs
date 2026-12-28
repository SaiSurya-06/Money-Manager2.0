const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const crypto = require('node:crypto');

const digest = (input) => crypto.createHash('sha256').update(input, 'utf8').digest('hex');

function backend() {
  const data = new Map();
  const scope = vm.createContext({
    SpreadsheetApp: { flush() {} },
  });
  vm.runInContext(fs.readFileSync(path.join(__dirname, '../assets/gas_sync_template.js'), 'utf8'), scope);
  scope.v3Digest = digest;
  scope.getValueByKey = (_, key) => data.get(key);
  scope.keysWithPrefix = (_, prefix) => [...data.keys()].filter((key) => key.startsWith(prefix));
  scope.rowsWithPrefix = (_, prefix) => [...data].filter(([key]) => key.startsWith(prefix))
    .map(([key, value]) => ({ key, value }));
  scope.setValueByKey = (_, key, value, remove = []) => {
    for (const item of remove) data.delete(item);
    data.set(key, value);
  };
  const sheet = {};
  const token = 'a'.repeat(64);
  const room = 'r'.repeat(24);
  const now = 1000000000;
  const call = (slot, operation, fields = {}, override = {}) =>
    scope.processSnapshotV3(sheet, { protocol: 3, room, slot, token, operation, ...fields, ...override }, now);
  const begin = (slot, id, payload, started = now) =>
    call(slot, 'begin', { id, length: payload.length, count: Math.ceil(payload.length / 32000), checksum: digest(payload), started });
  return { call, begin, now };
}

test('publishes only an ordered complete snapshot and keeps host and guest isolated', () => {
  const { call, begin } = backend();
  const a = 'a'.repeat(32);
  const b = 'b'.repeat(32);
  const payload = 'H'.repeat(32000) + 'ABCD';
  assert.equal(call('A', 'download').status, 'denied');
  assert.equal(begin('A', a, payload).status, 'ok');
  assert.equal(call('B', 'download').status, 'missing');
  assert.equal(begin('B', b, 'AAAA').status, 'ok');
  assert.equal(call('A', 'chunk', { id: a, index: 1, data: 'ABCD' }).status, 'ok');
  assert.equal(call('A', 'complete', { id: a }).status, 'incomplete');
  assert.equal(call('A', 'download').status, 'missing');
  assert.equal(call('B', 'chunk', { id: b, index: 0, data: 'AAAA' }).status, 'ok');
  assert.equal(call('B', 'complete', { id: b }).status, 'ready');
  for (let i = 0; i < 2; i++) {
    assert.equal(call('A', 'chunk', { id: a, index: 0, data: payload.slice(0, 32000) }).index, 0);
  }
  assert.equal(call('A', 'complete', { id: a }).checksum, digest(payload));
  assert.equal(call('A', 'complete', { id: a }).checksum, digest(payload));
  assert.equal(call('A', 'download').payload, payload);
  assert.equal(call('B', 'download').payload, 'AAAA');
});

test('denies another token and preserves the last ready snapshot through corruption', () => {
  const { call, begin, now } = backend();
  const a = 'a'.repeat(32);
  const b = 'b'.repeat(32);
  assert.equal(begin('A', a, 'ABCD', now - 2).status, 'ok');
  assert.equal(call('A', 'chunk', { id: a, index: 0, data: 'ABCD' }).status, 'ok');
  assert.equal(call('A', 'complete', { id: a }).status, 'ready');
  assert.equal(call('A', 'download', {}, { token: 'b'.repeat(64) }).status, 'denied');
  assert.equal(begin('A', b, 'AAAA', now - 1).status, 'ok');
  assert.equal(call('A', 'chunk', { id: b, index: 0, data: 'BBBB' }).status, 'ok');
  assert.equal(call('A', 'chunk', { id: b, index: 0, data: 'CCCC' }).status, 'conflict');
  assert.equal(call('A', 'complete', { id: b }).status, 'corrupt');
  assert.equal(call('A', 'download').payload, 'ABCD');
  assert.equal(begin('A', 'c'.repeat(32), 'CCCC', now - 2).status, 'conflict');
});

test('v3 capability can pass while the configured spreadsheet is inaccessible', () => {
  let released = false;
  let locked = true;
  let openAttempts = 0;
  const scope = vm.createContext({
    ContentService: {
      MimeType: { JSON: 'application/json', TEXT: 'text/plain' },
      createTextOutput: (text) => ({ setMimeType: (mime) => ({ text, mime }) }),
    },
    PropertiesService: {
      getScriptProperties: () => ({ getProperty: () => 'pinned-test-id' }),
    },
    SpreadsheetApp: {
      openById: () => {
        openAttempts++;
        throw new Error('private spreadsheet id');
      },
    },
    LockService: {
      getScriptLock: () => ({
        tryLock: () => locked,
        releaseLock: () => { released = true; },
      }),
    },
  });
  vm.runInContext(fs.readFileSync(path.join(__dirname, '../assets/gas_sync_template.js'), 'utf8'), scope);
  assert.equal(scope.doGet({ parameter: { action: 'test', client: '3' } }).text, 'ok:snapshot-v3');
  assert.equal(openAttempts, 0);
  const event = {
    parameter: { action: 'snapshot_v3' },
    postData: {
      contents: JSON.stringify({
        protocol: 3, operation: 'download', room: 'r'.repeat(24),
        slot: 'A', token: 'a'.repeat(64),
      }),
    },
  };
  assert.deepEqual(JSON.parse(scope.doPost(event).text), { status: 'spreadsheet-unavailable' });
  assert.equal(openAttempts, 1);
  assert.equal(released, true);
  locked = false;
  assert.deepEqual(JSON.parse(scope.doPost(event).text), { status: 'busy' });
  assert.equal(openAttempts, 1);
});

function legacyScript(properties) {
  const writes = [];
  const scope = vm.createContext({
    ContentService: {
      MimeType: { JSON: 'application/json', TEXT: 'text/plain' },
      createTextOutput: (text) => ({ setMimeType: () => ({ text }) }),
    },
    PropertiesService: {
      getScriptProperties: () => ({ getProperty: (name) => properties[name] ?? null }),
    },
    LockService: {
      getScriptLock: () => ({ tryLock: () => true, releaseLock() {} }),
    },
    SpreadsheetApp: { flush() {} },
  });
  vm.runInContext(fs.readFileSync(path.join(__dirname, '../assets/gas_sync_template.js'), 'utf8'), scope);
  scope.getOrCreateSheet = () => ({});
  scope.getValueByKey = () => 'stored';
  scope.setValueByKey = (_, key, value) => writes.push([key, value]);
  return {
    writes,
    chunk: () => scope.doGet({ parameter: { action: 'set_chunk', key: 'ABC123__A_data', index: '0', total: '1', val: 'AAAA' } }).text,
    snapshot: () => scope.doPost({ parameter: { action: 'set_snapshot', key: 'ABC123__A_data' }, postData: { contents: 'AAAA' } }).text,
    read: () => scope.doGet({ parameter: { action: 'get', key: 'ABC123__A_data' } }).text,
  };
}

test('Apps Script refuses writes on the routes without authorisation by default', () => {
  const script = legacyScript({});
  assert.match(script.chunk(), /old sync protocol/);
  assert.match(script.snapshot(), /old sync protocol/);
  assert.deepEqual(script.writes, []);
  // Reading is behind the same opt-in, so old-format data is not served to anyone.
  assert.match(script.read(), /old sync protocol/);
  assert.doesNotMatch(script.read(), /stored/);
});

test('Apps Script accepts those writes only after the owner opts in', () => {
  const script = legacyScript({ ALLOW_LEGACY_WRITES: 'true' });
  assert.equal(script.chunk(), 'assembled');
  assert.equal(script.snapshot(), 'assembled');
  assert.equal(script.writes.length, 2);
  assert.equal(script.read(), 'stored');
  const other = legacyScript({ ALLOW_LEGACY_WRITES: 'yes please' });
  assert.match(other.snapshot(), /old sync protocol/);
  assert.match(other.read(), /old sync protocol/);
});

// The server joins its own directory with path, so the tests do the same.
const stored = (name) => path.join('/server', name);

function nodeServer(env = {}) {
  const files = new Map();
  const routes = {};
  const middleware = [];
  // As in Express, a route only sees the middleware registered before it.
  const register = (method) => (paths, handler) => {
    const chain = [...middleware, handler];
    for (const route of [].concat(paths)) routes[`${method} ${route}`] = chain;
  };
  const app = { use(fn) { middleware.push(fn); }, get: register('GET'), post: register('POST'), listen() {} };
  const express = () => app;
  express.text = () => (req, res, next) => next();
  const fault = { write: false, rename: false };
  const fakeFs = {
    existsSync: (file) => files.has(file),
    readFileSync: (file) => files.get(file),
    writeFileSync: (file, data) => {
      if (fault.write) throw Object.assign(new Error('disk full'), { code: 'ENOSPC' });
      files.set(file, data);
    },
    renameSync: (from, to) => {
      if (fault.rename) throw Object.assign(new Error('denied'), { code: 'EPERM' });
      files.set(to, files.get(from));
      files.delete(from);
    },
  };
  const scope = vm.createContext({
    require: (name) => ({ express, fs: fakeFs, path, crypto })[name],
    __dirname: '/server',
    process: { env },
    Buffer,
    console,
  });
  vm.runInContext(fs.readFileSync(path.join(__dirname, 'server.js'), 'utf8'), scope);
  const call = (method, route, rawQuery, body, viaQuery = false) => {
    // The app sends its token in a header; viaQuery keeps the old query form.
    const { auth_token: token, ...query } = rawQuery;
    const headers = token && !viaQuery ? { 'x-auth-token': token } : {};
    if (token && viaQuery) query.auth_token = token;
    const out = { status: 200, type: 'text/html', body: undefined };
    const res = {
      type(value) { out.type = value; return this; },
      status(code) { out.status = code; return this; },
      send(value) { out.body = value; return this; },
    };
    const chain = routes[`${method} ${route}`];
    const run = (i) => chain[i]({ query, body, headers, ip: 'test', socket: {} }, res, () => run(i + 1));
    run(0);
    return out;
  };
  return {
    files,
    fault,
    scope,
    post: (query, body = 'AAAA') => call('POST', '/sync', query, body),
    get: (query) => call('GET', '/sync', query),
    root: (query) => call('GET', '/', query),
    postViaQuery: (query, body = 'AAAA') => call('POST', '/sync', query, body, true),
    getViaQuery: (query) => call('GET', '/sync', query, undefined, true),
    // Same route, different client address (for the rate limiter).
    from: (ip, query) => {
      const out = { status: 200 };
      const res = { type() { return this; }, status(code) { out.status = code; return this; }, send() { return this; } };
      const chain = routes['GET /sync'];
      const run = (i) => chain[i]({ query, headers: {}, ip, socket: {} }, res, () => run(i + 1));
      run(0);
      return out;
    },
  };
}

test('Node server refuses a write without a token, on every write action', () => {
  const server = nodeServer();
  for (const query of [
    { key: 'room' },
    { key: 'room', action: 'set_snapshot' },
    { key: 'room', action: 'set_chunk', index: '0', total: '1', val: 'AAAA' },
  ]) {
    assert.equal(server.post(query).status, 401);
  }
  assert.equal(server.get({ key: 'room' }).body, '404');
});

test('Node server lets only the registering token change or read a key', () => {
  const server = nodeServer();
  assert.equal(server.post({ key: 'room', action: 'set_snapshot', auth_token: 'one' }).body, 'assembled');
  assert.equal(server.post({ key: 'room', action: 'set_snapshot', auth_token: 'two' }, 'BBBB').status, 401);
  assert.equal(server.post({ key: 'room', action: 'set_snapshot' }, 'BBBB').status, 401);
  assert.equal(server.get({ key: 'room', auth_token: 'two' }).status, 401);
  assert.equal(server.get({ key: 'room', auth_token: 'one' }).body, 'AAAA');
  assert.equal(server.root({ action: 'get', key: 'room', auth_token: 'one' }).body, 'AAAA');
  assert.equal(server.root({ action: 'test' }).body, 'ok');
});

test('Node server takes the token from a header and ignores the query form unless the owner allows it', () => {
  const server = nodeServer();
  assert.equal(server.postViaQuery({ key: 'room', action: 'set_snapshot', auth_token: 'one' }).status, 401);
  assert.equal(server.files.has(stored('auth.json')), false);
  assert.equal(server.post({ key: 'room', action: 'set_snapshot', auth_token: 'one' }).body, 'assembled');
  assert.equal(server.getViaQuery({ key: 'room', auth_token: 'one' }).status, 401);
  assert.equal(server.get({ key: 'room', auth_token: 'one' }).body, 'AAAA');
  const transition = nodeServer({ ALLOW_QUERY_TOKEN: 'true' });
  assert.equal(transition.postViaQuery({ key: 'room', action: 'set_snapshot', auth_token: 'one' }).body, 'assembled');
  assert.equal(transition.getViaQuery({ key: 'room', auth_token: 'one' }).body, 'AAAA');
  assert.equal(transition.getViaQuery({ key: 'room', auth_token: 'two' }).status, 401);
});

test('Node server does not let a read claim a key, so the first writer after a read still registers it', () => {
  const server = nodeServer();
  assert.equal(server.get({ key: 'room', auth_token: 'thief' }).body, '404');
  assert.equal(server.files.has(stored('auth.json')), false);
  assert.equal(server.post({ key: 'room', action: 'set_snapshot', auth_token: 'owner' }).body, 'assembled');
  assert.equal(server.get({ key: 'room', auth_token: 'thief' }).status, 401);
  assert.equal(server.get({ key: 'room', auth_token: 'owner' }).body, 'AAAA');
});

test('Node server fails closed when a stored file cannot be parsed', () => {
  const server = nodeServer();
  const token = { auth_token: 'one' };
  assert.equal(server.post({ key: 'room', action: 'set_snapshot', ...token }).body, 'assembled');
  for (const file of [stored('db.json'), stored('versions.json'), stored('auth.json')]) {
    const good = server.files.get(file);
    server.files.set(file, '{not json');
    const read = server.get({ key: 'room', since_version: '1', ...token });
    const write = server.post({ key: 'room', action: 'set_snapshot', ...token }, 'BBBB');
    assert.equal(read.status, 500, file);
    assert.equal(write.status, 500, file);
    assert.equal(server.files.get(file), '{not json', file);
    assert.doesNotMatch(String(write.body), /assembled/);
    server.files.set(file, good);
  }
  assert.equal(server.get({ key: 'room', ...token }).body, 'AAAA');
});

test('Node server answers an error, never an acknowledgement, when a write fails, and keeps earlier data', () => {
  const server = nodeServer();
  const token = { auth_token: 'one' };
  assert.equal(server.post({ key: 'room', action: 'set_snapshot', ...token }).body, 'assembled');
  for (const kind of ['write', 'rename']) {
    server.fault[kind] = true;
    for (const query of [
      { key: 'room', action: 'set_snapshot' },
      { key: 'room' },
      { key: 'parts', action: 'set_chunk', index: '0', total: '1', val: 'ZZ' },
    ]) {
      const out = server.post({ ...query, ...token }, 'BBBB');
      assert.equal(out.status, 500);
      assert.doesNotMatch(String(out.body), /assembled|ok|chunk_received/);
    }
    server.fault[kind] = false;
  }
  assert.equal(server.get({ key: 'room', ...token }).body, 'AAAA');
  assert.equal(server.files.has(stored('db.json.tmp')), true);
  assert.equal(server.post({ key: 'room', action: 'set_snapshot', ...token }, 'CCCC').body, 'assembled');
  assert.equal(server.get({ key: 'room', ...token }).body, 'CCCC');
});

test('Node server rejects unsafe keys and keeps in-progress chunks unreadable', () => {
  const server = nodeServer();
  const token = { auth_token: 'one' };
  assert.match(server.post({ key: 'parts', action: 'set_chunk', index: '0', total: '2', val: 'AB', ...token }).body, /partial:1\/2/);
  assert.equal(server.get({ key: 'parts_chunks', ...token }).status, 400);
  assert.equal(server.get({ key: 'parts_chunks' }).status, 400);
  assert.equal(server.post({ key: 'parts_chunks', action: 'set_snapshot', ...token }).status, 400);
  assert.equal(server.get({ key: '../etc', ...token }).status, 400);
  assert.equal(server.get({ key: 'a'.repeat(129), ...token }).status, 400);
  assert.equal(server.get({ key: 'parts', ...token }).body, '404');
});

test('Node server forgets idle addresses so the rate limiter cannot grow without bound', () => {
  const server = nodeServer();
  const counts = () => vm.runInContext('requestCounts.size', server.scope);
  let clock = 1000000;
  vm.runInContext('Date.now = () => globalThis.__clock', server.scope);
  server.scope.__clock = clock;
  const tick = (ms) => { clock += ms; server.scope.__clock = clock; };
  {
    for (let i = 0; i < 5000; i++) server.from(`10.0.${Math.floor(i / 250)}.${i % 250}`, { action: 'test' });
    assert.equal(counts(), 5000);
    tick(61000);
    server.from('192.0.2.1', { action: 'test' });
    assert.equal(counts(), 1);
    // A flood inside one window is capped, not unbounded.
    for (let i = 0; i < 6000; i++) server.from(`172.16.${Math.floor(i / 250)}.${i % 250}`, { action: 'test' });
    assert.ok(counts() <= 5000);
  }
});

test('Node server verifies checksums and assembles chunks for an authorised writer', () => {
  const server = nodeServer();
  const token = { auth_token: 'one' };
  assert.equal(server.post({ key: 'full', checksum: 'wrong', ...token }).status, 400);
  assert.equal(server.post({ key: 'full', checksum: digest('AAAA'), ...token }).status, 200);
  assert.match(server.post({ key: 'parts', action: 'set_chunk', index: '0', total: '2', val: 'AB', ...token }).body, /partial:1\/2/);
  assert.match(server.post({ key: 'parts', action: 'set_chunk', index: '1', total: '2', val: 'CD', ...token }).body, /assembled/);
  assert.equal(server.get({ key: 'parts', ...token }).body, 'ABCD');
  assert.equal(server.post({ key: 'parts', action: 'set_chunk', index: '5', total: '2', val: 'x', ...token }).status, 400);
});

test('Node server accepts writes without a token only when the owner opts in', () => {
  const server = nodeServer({ ALLOW_LEGACY_WRITES: 'true' });
  assert.equal(server.post({ key: 'room', action: 'set_snapshot' }).body, 'assembled');
});

test('Node server carries two partners in both directions on one room token', () => {
  const server = nodeServer();
  const t = { auth_token: 'room-token' };
  const A = { key: 'Ab12Cd__A_data' }, B = { key: 'Ab12Cd__B_data' };
  const put = (slot, body) => server.post({ ...slot, action: 'set_snapshot', ...t }, body).body;
  assert.equal(put(A, 'HOST1'), 'assembled');
  // The host polls for the guest first. That read must not claim the guest's key.
  assert.equal(server.get({ ...B, ...t }).body, '404');
  assert.equal(put(B, 'GUEST1'), 'assembled');
  assert.equal(server.get({ ...A, ...t }).body, 'HOST1');
  assert.equal(server.get({ ...B, ...t }).body, 'GUEST1');
  assert.equal(put(A, 'HOST2'), 'assembled');
  assert.equal(put(B, 'GUEST2'), 'assembled');
  assert.equal(server.get({ ...A, ...t }).body, 'HOST2');
  assert.equal(server.get({ ...B, ...t }).body, 'GUEST2');
  for (const slot of [A, B]) {
    assert.equal(server.get({ ...slot, auth_token: 'other' }).status, 401);
    assert.equal(server.get(slot).status, 401);
    assert.equal(server.post({ ...slot, action: 'set_snapshot' }, 'X').status, 401);
  }
});

test('Node server labels its replies text/plain, which the app requires', () => {
  const server = nodeServer();
  assert.equal(server.root({ action: 'test', client: '2' }).type, 'text/plain');
  assert.equal(server.get({ key: 'room' }).type, 'text/plain');
  const refused = server.post({ key: 'room', action: 'set_snapshot' });
  assert.equal(refused.status, 401);
  assert.equal(refused.type, 'text/plain');
});

// Runs the unmodified template through doPost. Only Google's own services are
// faked (spreadsheet, hashing, lock, output); the validation, sheet helpers,
// digest and token check are the real code.
// The fake sheet is a grid that counts the cells each call reads and writes, so
// a test can show how much of the spreadsheet one request touches.
function realAppsScript(properties = {}) {
  const rows = [['Key', 'Value', 'UpdatedAt']];
  const touched = { read: [], written: [] };
  let maxRows = 1000;
  const sheet = {
    getMaxRows: () => maxRows,
    insertRowsAfter: (_, count) => { maxRows += count; },
    getLastRow: () => {
      let last = rows.length;
      while (last > 0 && rows[last - 1].every((cell) => cell === '')) last--;
      return last;
    },
    getRange: (row, column, count = 1, width = 1) => {
      const cells = (fn) => {
        for (let r = 0; r < count; r++) for (let c = 0; c < width; c++) fn(row - 1 + r, column - 1 + c, r, c);
      };
      assert.ok(row + count - 1 <= maxRows, 'range inside the sheet');
      const range = {
        setNumberFormat: () => range,
        getValues: () => {
          const out = [];
          cells((r, c, i, j) => {
            (out[i] ||= [])[j] = rows[r] ? (rows[r][c] ?? '') : '';
            touched.read.push([r + 1, c + 1]);
          });
          return out;
        },
        setValues: (values) => {
          assert.equal(values.length, count);
          cells((r, c, i, j) => {
            while (rows.length <= r) rows.push(['', '', '']);
            rows[r][c] = values[i][j];
            touched.written.push([r + 1, c + 1]);
          });
        },
        clearContent: () => cells((r, c) => {
          if (rows[r]) rows[r][c] = '';
          touched.written.push([r + 1, c + 1]);
        }),
      };
      return range;
    },
  };
  const spreadsheet = { getSheetByName: () => sheet, insertSheet: () => sheet };
  const scope = vm.createContext({
    ContentService: {
      MimeType: { JSON: 'application/json', TEXT: 'text/plain' },
      createTextOutput: (text) => ({ setMimeType: () => ({ text }) }),
    },
    PropertiesService: { getScriptProperties: () => ({ getProperty: (name) => properties[name] ?? null }) },
    LockService: { getScriptLock: () => ({ tryLock: () => true, releaseLock() {} }) },
    SpreadsheetApp: { getActiveSpreadsheet: () => spreadsheet, flush() {} },
    Utilities: {
      DigestAlgorithm: { SHA_256: 'sha256' },
      Charset: { UTF_8: 'utf8' },
      computeDigest: (_, value) => [...crypto.createHash('sha256').update(value, 'utf8').digest()].map((b) => (b > 127 ? b - 256 : b)),
    },
  });
  vm.runInContext(fs.readFileSync(path.join(__dirname, '../assets/gas_sync_template.js'), 'utf8'), scope);
  const room = 'q'.repeat(24);
  const post = (body) => JSON.parse(scope.doPost({
    parameter: { action: 'snapshot_v3' },
    postData: { contents: JSON.stringify({ protocol: 3, room, ...body }) },
  }).text);
  const keys = () => rows.slice(1).map((row) => String(row[0])).filter((key) => key !== '');
  const get = (parameter) => scope.doGet({ parameter }).text;
  return { post, get, rows: keys, grid: rows, touched, room };
}

test('Apps Script, through its real doPost, refuses writes and reads from anyone without the room token', () => {
  const { post, rows } = realAppsScript();
  const host = 'a'.repeat(64);
  const stranger = 'b'.repeat(64);
  const id = 'c'.repeat(32);
  const begin = (slot, token, checksum = digest('SNAP')) =>
    post({ slot, token, operation: 'begin', id, length: 4, count: 1, checksum, started: Date.now() });

  // A guest slot cannot create a room, so a stranger cannot claim an unused one.
  assert.equal(begin('B', stranger).status, 'denied');
  assert.deepEqual(rows(), []);
  // The host's first upload sets the room token.
  assert.equal(begin('A', host).status, 'ok');
  assert.equal(post({ slot: 'A', token: host, operation: 'chunk', id, index: 0, data: 'SNAP' }).status, 'ok');
  assert.equal(post({ slot: 'A', token: host, operation: 'complete', id }).status, 'ready');
  const before = rows().join('|');
  // A stranger with the right room code and a wrong token cannot write or read.
  const other = 'd'.repeat(32);
  assert.equal(begin('A', stranger).status, 'denied');
  assert.equal(post({ slot: 'A', token: stranger, operation: 'chunk', id, index: 0, data: 'EVIL' }).status, 'denied');
  assert.equal(post({ slot: 'A', token: stranger, operation: 'complete', id }).status, 'denied');
  assert.equal(post({ slot: 'B', token: stranger, operation: 'begin', id: other, length: 4, count: 1, checksum: digest('EVIL'), started: Date.now() + 1 }).status, 'denied');
  assert.equal(post({ slot: 'A', token: stranger, operation: 'download' }).status, 'denied');
  assert.equal(rows().join('|'), before);
  // The host still gets its own snapshot back, and a malformed token is invalid.
  assert.equal(post({ slot: 'A', token: host, operation: 'download' }).payload, 'SNAP');
  assert.equal(post({ slot: 'A', token: 'short', operation: 'download' }).status, 'invalid');
});

test('Apps Script touches only the rows of the room being synced, and reuses rows it frees', () => {
  const { post, rows, grid, touched } = realAppsScript();
  const token = 'a'.repeat(64);
  const upload = (room, id, payload) => {
    const slices = payload.match(/.{1,32000}/g);
    const common = { slot: 'A', token, room };
    assert.equal(post({ ...common, operation: 'begin', id, length: payload.length, count: slices.length, checksum: digest(payload), started: Date.now() }).status, 'ok');
    slices.forEach((data, index) => assert.equal(post({ ...common, operation: 'chunk', id, index, data }).status, 'ok'));
    assert.equal(post({ ...common, operation: 'complete', id }).status, 'ready');
  };
  // Over the single-cell limit, so the published snapshot spans several cells.
  const big = 'B'.repeat(100000);
  const otherRoom = 'z'.repeat(24);
  upload(otherRoom, '1'.repeat(32), big);
  const otherRows = new Set();
  grid.forEach((row, index) => { if (String(row[0]).startsWith(otherRoom)) otherRows.add(index + 1); });
  assert.ok(otherRows.size >= 3);
  assert.equal(post({ slot: 'A', token, room: otherRoom, operation: 'download' }).payload, big);

  // One chunk upload for another room reads no value, and writes no cell, of the first room.
  const room = 'q'.repeat(24);
  const payload = 'C'.repeat(64000);
  const id = '2'.repeat(32);
  const common = { slot: 'A', token, room };
  assert.equal(post({ ...common, operation: 'begin', id, length: payload.length, count: 2, checksum: digest(payload), started: Date.now() }).status, 'ok');
  touched.read.length = 0;
  touched.written.length = 0;
  assert.equal(post({ ...common, operation: 'chunk', id, index: 0, data: payload.slice(0, 32000) }).status, 'ok');
  assert.deepEqual(touched.read.filter(([row, column]) => column !== 1 && otherRows.has(row)), []);
  assert.deepEqual(touched.written.filter(([row]) => otherRows.has(row)), []);
  assert.equal(touched.written.length, 3);
  // The key column is read once for the whole request, not once per helper.
  assert.ok(touched.read.filter(([, column]) => column === 1).length <= grid.length, 'one read of the key column');

  assert.equal(post({ ...common, operation: 'chunk', id, index: 1, data: payload.slice(32000) }).status, 'ok');
  assert.equal(post({ ...common, operation: 'complete', id }).status, 'ready');
  assert.equal(post({ ...common, operation: 'download' }).payload, payload);
  assert.equal(post({ slot: 'A', token, room: otherRoom, operation: 'download' }).payload, big);
  assert.ok(rows().every((key) => !/:[a-f0-9]{32}:\d+$/.test(key)), 'staging rows are gone once published');

  // Later uploads for the same room reuse the freed rows instead of growing the sheet.
  upload(room, '3'.repeat(32), 'D'.repeat(64000));
  const settled = grid.length;
  const next = 'E'.repeat(64000);
  upload(room, '4'.repeat(32), next);
  assert.equal(post({ ...common, operation: 'download' }).payload, next);
  assert.equal(grid.length, settled);
  assert.equal(post({ slot: 'A', token, room: otherRoom, operation: 'download' }).payload, big);
});

test('Apps Script old-format chunks still assemble and read back, only once the owner opts in', () => {
  const key = 'ABC123__A_data';
  const closed = realAppsScript();
  assert.match(closed.get({ action: 'get', key }), /old sync protocol/);
  const open = realAppsScript({ ALLOW_LEGACY_WRITES: 'true' });
  const chunk = (index, val) => open.get({ action: 'set_chunk', key, index: String(index), total: '3', val });
  assert.equal(chunk(2, 'EF'), 'chunk_received');
  assert.equal(chunk(0, 'AB'), 'chunk_received');
  assert.equal(chunk(1, 'CD'), 'assembled');
  assert.equal(open.get({ action: 'get', key }), 'ABCDEF');
  assert.deepEqual(open.rows(), [key]);
  assert.equal(open.get({ action: 'get', key: 'ABC123__B_data' }), '404');
});
