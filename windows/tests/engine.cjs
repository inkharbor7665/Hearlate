const engine = require('../engine.cjs');
const { EventEmitter } = require('node:events'),
  assert = require('node:assert/strict');
const fs = require('node:fs'),
  path = require('node:path'),
  vm = require('node:vm'),
  os = require('node:os');
let Audio;
class Processor {
  constructor() {
    this.port = { postMessage: (v) => frames.push(v) };
  }
}
const frames = [];
vm.runInNewContext(fs.readFileSync(path.join(__dirname, '../audio.js'), 'utf8'), {
  AudioWorkletProcessor: Processor,
  registerProcessor: (_, ctor) => (Audio = ctor),
});
const worklet = new Audio();
for (let j = 0; j < 25; j++)
  worklet.process(
    [[new Float32Array(128).fill(0.5)], [new Float32Array(128).fill(-0.75)]],
    [[new Float32Array(128)]],
  );
assert.equal(frames.length, 2);
const raw = Buffer.from(frames[0]);
assert.equal(raw.length, 6400);
assert.equal(engine.mono(raw, 0).readInt16LE(), 16384);
assert.equal(engine.mono(raw, 1).readInt16LE(), -24575);
let socket;
class FakeWS extends EventEmitter {
  constructor() {
    super();
    socket = this;
    this.readyState = 1;
    this.bufferedAmount = 0;
    this.sent = [];
  }
  send(p) {
    this.sent.push(p);
  }
  close() {
    this.emit('close');
  }
  event(obj) {
    this.emit('message', JSON.stringify(obj));
  }
}
async function run() {
  const originalFetch = global.fetch;
  const calls = [];
  class Ready extends FakeWS {
    constructor(url, options) {
      super();
      calls.push([url, options.headers.Authorization]);
      queueMicrotask(() => this.event({ type: 'transcript.created' }));
    }
  }
  const standard = { x: 'candidate', provider: 'xai' };
  try {
    global.fetch = async (url, opt) => {
      calls.push([url, opt.headers.Authorization, opt.body]);
      return { ok: true, json: () => url.endsWith('/stt')
        ? { text: '', words: [] } : { choices: [{ message: { content: 'ok' } }] } };
    };
    const verified = await engine.checkKeys(standard, Ready);
    assert.ok(verified.ok && verified.sample.endsWith('→ ok'));
    assert.equal(calls.length, 4);
    assert.ok(calls.every(([url, auth]) => new URL(url).host === 'api.x.ai' && auth === 'Bearer candidate'));
    assert.equal(JSON.parse(calls[1][2]).model, 'grok-4.7');
    assert.equal(JSON.parse(calls[1][2]).thinking, undefined);
    calls.length = 0;
    assert.ok((await engine.checkKeys({ x: 'first', d: 'second' }, Ready)).ok);
    assert.equal(new URL(calls[1][0]).host, 'api.deepseek.com');
    assert.equal(calls[1][1], 'Bearer second');
    global.fetch = async () => ({ ok: false, status: 402 });
    assert.match((await engine.checkKeys(standard, Ready)).error, /余额不足/);
  } finally {
    global.fetch = originalFetch;
  }
  const meta = { name: 'sample <b>', lang: 'pt', terms: ['demo'] },
    log = [];
  const live = engine.live(
    { x: 'test' },
    meta,
    (type, x) => log.push([type, x]),
    FakeWS,
    async (k, p, s) => {
      if (s.includes('"current":"first"')) await new Promise((r) => setTimeout(r, 25));
      return JSON.parse(s).current + '-zh';
    },
  );
  live.push(raw);
  socket.event({ type: 'transcript.created' });
  assert.equal(socket.sent[0].length, 3200);
  for (const text of ['first', 'second'])
    socket.event({ type: 'transcript.partial', text, is_final: true });
  socket.event({ type: 'transcript.partial', text: 'first second', is_final: true, speech_final: true });
  await new Promise((r) => setTimeout(r, 75));
  assert.deepEqual(
    log.filter((x) => x[0] === 'line').map((x) => x[1].zh),
    ['first-zh', 'second-zh'],
  );
  live.close();
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'mt-test-'));
  try {
    const recorder = engine.recorder(dir, meta);
    for (let i = 0; i < 50; i++) recorder.push(raw);
    recorder.close();
    assert.equal(fs.statSync(path.join(dir, '录音.wav')).size, 320044);
    let calls = 0;
    const asr = async (k, m, b, o, who) => {
      calls++;
      return engine.splitWords([{ start: who === '我' ? 1 : 2, end: 3, text: who + ' 10 kg' }], o, who);
    };
    await assert.rejects(
      engine.organize(
        dir,
        {},
        () => {},
        asr,
        async () => '{"t":[]}',
      ),
    );
    assert(!fs.existsSync(path.join(dir, '已完成.json')));
    const count = await engine.organize(
      dir,
      {},
      () => {},
      asr,
      async (k, p, s, j) => (j ? '{"t":["甲","乙"]}' : '[00:00:01] 纪要'),
    );
    assert.equal(count, 2);
    assert.equal(calls, 2);
    const out = fs.readFileSync(path.join(dir, '会议回听.html'), 'utf8');
    assert(out.includes('data-s="1"') && out.includes('&lt;b&gt;'));
    console.log(
      'PASS dual-channel PCM, replay, order, dedup, incomplete translations, recovery, summary, playback',
    );
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}
run().catch((e) => {
  console.error(e);
  process.exit(1);
});
