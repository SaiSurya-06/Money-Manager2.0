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
  scope.setValueByKey = (_, key, value, remove = []) => {
    for (const item of remove) data.delete(item);
    data.set(key, value);
  };
  const sheet = {
    getDataRange: () => ({ getValues: () => [['Key', 'Value'], ...data] }),
  };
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
