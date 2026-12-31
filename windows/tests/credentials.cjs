const fs = require('node:fs'),
  path = require('node:path'),
  os = require('node:os'),
  assert = require('node:assert/strict');
const { createStore, looksLikeKey } = require('../credentials.cjs');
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
  // 快速连接：测试通过才存，别家的密钥不动；只测现有密钥时不重存
  assert.ok(store.setKey('hearlate-groq', 'other-key').ok);
  const service = 'hearlate-openai';
  assert.equal((await store.connectProvider(service, 'candidate', async () => ({ error: '不行' }))).error, '不行');
  assert.equal(store.getKey(service), '');
  let tested;
  const good = async (key) => ((tested = key), { ok: true, sample: 'ok' });
  assert.deepEqual(await store.connectProvider(service, 'candidate', good), { ok: true, sample: 'ok' });
  assert.equal(tested, 'candidate');
  assert.equal(store.getKey(service), 'candidate');
  assert.equal(store.getKey('hearlate-groq'), 'other-key');
  assert.ok((await store.connectProvider(service, 'from-env', good, { save: false })).ok);
  assert.equal(store.getKey(service), 'candidate');
  assert.ok((await store.connectProvider(service, '', good)).error);
  encrypted = false;
  tested = null;
  assert.ok((await store.connectProvider(service, 'candidate', good)).error);
  assert.equal(tested, null, '存不了就不该先花钱测');
  assert.ok((await store.connectProvider(service, 'from-env', good, { save: false })).ok);
  assert.equal(tested, 'from-env', '只使用环境变量时不依赖本地加密');
  encrypted = true;
  assert.ok(store.forget().ok);

  const tail = 'x'.repeat(24);
  for (const [id, ok, bad] of [
    ['xai', 'xai-', 'sk-'],
    ['openai', 'sk-', 'xai-'],
    ['qwen', 'sk-', 'gsk_'],
    ['gemini', 'AQ.', 'sk-'],
    ['groq', 'gsk_', 'sk-'],
  ]) {
    assert.equal(looksLikeKey(` ${ok}${tail}\n`, id), ok + tail);
    assert.equal(looksLikeKey(bad + tail, id), '');
  }
  assert.equal(looksLikeKey(tail, 'mistral'), tail);
  for (const text of ['', 'short', `https://example.com/${tail}`, `两个 ${tail}`]) assert.equal(looksLikeKey(text, 'mistral'), '');
  console.log('PASS credential storage, unavailable encryption, invalid replacement, removal');
}
run().finally(() => fs.rmSync(root, { recursive: true, force: true }));
