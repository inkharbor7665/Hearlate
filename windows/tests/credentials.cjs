const fs = require('node:fs'),
  path = require('node:path'),
  os = require('node:os'),
  assert = require('node:assert/strict');
const { createStore } = require('../credentials.cjs');
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'mt-settings-'));
const file = path.join(root, 'keys.bin');
let encrypted = false,
  supplied;
const storage = {
  isEncryptionAvailable: () => encrypted,
  encryptString(value) {
    supplied = value;
    return Buffer.from('opaque');
  },
  decryptString(bytes) {
    assert.equal(bytes.toString(), 'opaque');
    return supplied;
  },
};
async function run() {
  const store = createStore(file, storage);
  const values = { x: 'sample', d: 'demo' };
  assert.throws(() => store.read());
  assert.ok(store.save(values).error);
  assert.ok(!fs.existsSync(file));
  encrypted = true;
  assert.ok(store.save({ ...values, extra: 'unused' }).ok);
  assert.equal(fs.readFileSync(file, 'utf8'), 'opaque');
  assert.deepEqual(JSON.parse(supplied), values);
  assert.ok(store.save({ x: '', d: 'invalid' }).error);
  assert.deepEqual(store.read(), values);
  const standard = { x: 'sample', provider: 'xai' };
  assert.ok((await store.connect(standard, async () => ({ error: 'failed' }))).error);
  assert.deepEqual(store.read(), values);
  assert.ok((await store.connect(standard, async () => ({ ok: true }))).ok);
  assert.deepEqual(store.read(), standard);
  assert.ok(store.save({ x: 'broken' }).error);
  assert.ok(store.save({ ...standard, d: 'ambiguous' }).error);
  assert.deepEqual(store.read(), standard);
  assert.ok(store.forget().ok);
  assert.throws(() => store.read());
  assert.deepEqual(fs.readdirSync(root), []);
  console.log('PASS credential storage, unavailable encryption, invalid replacement, removal');
}
run().finally(() => fs.rmSync(root, { recursive: true, force: true }));
