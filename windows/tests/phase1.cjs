'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const zlib = require('node:zlib');
const { EventEmitter } = require('node:events');

const {
  loadCatalog,
  validAddress,
  createConfigStore,
  migrateLegacyChat,
  normalizeConfig,
  standardProviders,
  standardPatch,
  standardProvider,
} = require('../config.cjs');
const { createI18n } = require('../i18n.cjs');
const { createStore } = require('../credentials.cjs');
const { NumberMask } = require('../privacy.cjs');
const { ChatRouter, getSpeechEndpoint, getChatEndpoint, listModels } = require('../providers.cjs');
const {
  transcribeCloud,
  createDialect,
  createLiveRecognizer,
  Upsampler16to24,
  EnergyPauseDetector,
} = require('../speech.cjs');
const {
  Corrections,
  NumberGuard,
  FuzzyGlossary,
  LiveCalibrator,
  parseCalibrationReply,
} = require('../calibrator.cjs');
const { LiveMinutesManager, assistLive, minutesToMarkdown } = require('../live-ai.cjs');
const { renderExport } = require('../exports.cjs');
const engine = require('../engine.cjs');

async function testConfigAndI18n() {
  const catalog = loadCatalog();
  assert.ok(catalog.speech.xai && catalog.speech.openai && catalog.speech.gemini && catalog.speech.deepgram);
  assert.equal(catalog.speech.system, undefined);
  assert.equal(catalog.speech.whisper, undefined);
  assert.ok(catalog.chat.openai && catalog.chat.gemini && catalog.chat.anthropic && catalog.chat.ollama);
  assert.equal(catalog.languages.length, 18);

  assert.equal(validAddress('https://api.openai.com/v1'), true);
  assert.equal(validAddress('http://localhost:11434/v1'), true);
  assert.equal(validAddress('http://example.com/v1'), false);
  assert.equal(validAddress('https://user:pass@example.com/v1'), false);

  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'hl-cfg-'));
  try {
    const store = createConfigStore(path.join(dir, 'config.json'));
    assert.equal(store.save({ chat_base_url: 'http://evil.test/v1' }).error !== undefined, true);
    const saved = store.save({
      ui_language: 'en',
      live_asr: 'openai',
      final_asr: 'gemini',
      chat_provider: 'anthropic',
      fallback_provider: 'openai',
      hide_numbers: true,
      exports: ['docx', 'srt', 'md'],
    });
    assert.equal(saved.ok, true);
    assert.equal(store.read().chat_provider, 'anthropic');
    assert.equal(store.read().hide_numbers, true);

    // 旧版用 DeepSeek 翻译的人，升级后改别的设置不能被换成 xAI
    const oldFile = path.join(dir, 'old.json');
    const oldStore = createConfigStore(oldFile);
    assert.equal(migrateLegacyChat(oldStore, oldFile, { x: 'a', provider: 'xai' }), false);
    assert.equal(migrateLegacyChat(oldStore, oldFile, { x: 'a', d: 'b' }), true);
    assert.equal(oldStore.save({ hide_from_share: true }).config.chat_provider, 'deepseek');
    oldStore.save({ chat_provider: 'xai' });
    assert.equal(migrateLegacyChat(oldStore, oldFile, { x: 'a', d: 'b' }), false);
    assert.equal(oldStore.read().chat_provider, 'xai');
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }

  for (const lang of ['zh-Hans', 'en', 'es', 'pt-BR']) {
    const i18n = createI18n(lang);
    assert.ok(i18n.t('快速连接').length > 0);
    assert.ok(i18n.languageName('pt').length > 0);
  }
  assert.equal(createI18n('en').t('实时纪要'), 'Live minutes');
}

async function testMultiProviderCredentials() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'hl-cred-'));
  let stored = '';
  const storage = {
    isEncryptionAvailable: () => true,
    encryptString: (v) => {
      stored = v;
      return Buffer.from('sealed');
    },
    decryptString: () => stored,
  };
  try {
    const store = createStore(path.join(dir, 'keys.bin'), storage);
    assert.ok(store.save({ x: 'xai-legacy', d: 'ds-legacy' }).ok);
    assert.equal(store.getKey('hearlate-xai'), 'xai-legacy');
    assert.equal(store.getKey('hearlate-chat'), 'ds-legacy');

    assert.ok(store.setKey('hearlate-openai', 'sk-openai-123').ok);
    assert.ok(store.setKey('hearlate-gemini', 'AIza-gemini-456').ok);
    assert.equal(store.getKey('hearlate-xai'), 'xai-legacy');
    assert.equal(store.getKey('hearlate-openai'), 'sk-openai-123');
    assert.equal(store.getKey('hearlate-gemini'), 'AIza-gemini-456');
    assert.ok(store.deleteKey('hearlate-chat').ok);
    assert.equal(store.getKey('hearlate-chat'), '');
    assert.ok(store.listSaved().includes('hearlate-openai'));

    // 重新连接 xAI 只换 xAI 的密钥
    assert.ok(store.setKey('hearlate-push-feishu', 'https://open.feishu.cn/hook').ok);
    assert.ok((await store.connect({ x: 'xai-new', provider: 'xai' }, async () => ({ ok: true }))).ok);
    assert.equal(store.getKey('hearlate-xai'), 'xai-new');
    assert.equal(store.getKey('hearlate-openai'), 'sk-openai-123');
    assert.equal(store.getKey('hearlate-push-feishu'), 'https://open.feishu.cn/hook');
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

// 断线重连、会中换语言之后，字幕时间要接着录音往下走
async function testLiveTimeline() {
  const sockets = [];
  class FakeWS extends EventEmitter {
    constructor() {
      super();
      this.readyState = 1;
      this.bufferedAmount = 0;
      sockets.push(this);
    }
    send() {}
    ping() {}
    close() {}
    terminate() {
      this.readyState = 3;
      this.emit('close');
    }
  }
  const say = (sock, data) => sock.emit('message', JSON.stringify(data));
  const cfg = normalizeConfig({ live_asr: 'openai', final_asr: 'openai' });
  const loud = Buffer.alloc(3200);
  for (let i = 0; i < loud.length; i += 2) loud.writeInt16LE(i % 4 ? 9000 : -9000, i);
  const quiet = Buffer.alloc(3200);
  const heard = [];
  const rec = createLiveRecognizer(
    getSpeechEndpoint(cfg, 'live'),
    'key',
    { lang: 'en', offsetSec: 60 },
    (type, data) => type === 'final' && heard.push(data.sec),
    FakeWS,
  );
  const speak = (sock, id) => {
    say(sock, { type: 'session.updated' });
    for (let i = 0; i < 10; i++) rec.push(loud);
    for (let i = 0; i < 10; i++) rec.push(quiet);
    say(sock, { type: 'input_audio_buffer.committed', item_id: id });
    say(sock, { type: 'conversation.item.input_audio_transcription.completed', item_id: id, transcript: 'hi' });
  };
  speak(sockets[0], 'a');
  sockets[0].terminate();
  await new Promise((r) => setTimeout(r, 1700));
  speak(sockets[1], 'b');
  rec.close();
  assert.deepEqual(heard.map(Math.round), [60, 62]);

  sockets.length = 0;
  const lines = [];
  const session = engine.live(
    { x: 'xai-key', provider: 'xai' },
    { lang: 'es', target_language: 'es', terms: [] },
    (type, data) => type === 'line' && lines.push(data.sec),
    FakeWS,
    async () => 'hola',
  );
  say(sockets[0], { type: 'transcript.created' });
  for (let i = 0; i < 60; i++) session.push(Buffer.alloc(64000));
  session.setLanguage('en');
  say(sockets[1], { type: 'transcript.created' });
  say(sockets[1], { type: 'transcript.partial', is_final: true, speech_final: true, text: 'hello', start: 0.5 });
  await new Promise((r) => setTimeout(r, 20));
  session.close();
  assert.deepEqual(lines, [60.5]);
}

function testPrivacyMatchesSharedCases() {
  const casesPath = path.resolve(__dirname, '../../tests/privacy_cases.json');
  const data = JSON.parse(fs.readFileSync(casesPath, 'utf8'));
  for (const [text, expected] of data.cases) {
    const mask = new NumberMask();
    const hidden = mask.hide(text);
    if (expected === null) {
      assert.equal(hidden, text, `expected "${text}" untouched, got "${hidden}"`);
    } else {
      assert.equal(hidden, expected);
      assert.equal(mask.show(hidden), text);
    }
  }
}

async function testChatProvidersAndFallback() {
  const origFetch = global.fetch;
  const seen = [];
  try {
    // 1. Anthropic + hide_numbers + 400 plain-mode retry
    let attempt = 0;
    global.fetch = async (url, opt) => {
      attempt++;
      seen.push({ url, headers: opt.headers, body: JSON.parse(opt.body) });
      if (attempt === 1) return { ok: false, status: 400 };
      const userMsg = JSON.parse(opt.body).messages[0].content;
      assert.ok(!userMsg.includes('alice@example.com'));
      return {
        ok: true,
        json: async () => ({
          content: [{ type: 'text', text: 'Reply to ' + userMsg }],
          stop_reason: 'end_turn',
        }),
      };
    };
    const cfg = normalizeConfig({
      chat_provider: 'anthropic',
      fallback_provider: 'openai',
      hide_numbers: true,
    });
    const router = new ChatRouter(cfg, {
      v: 2,
      providers: { 'hearlate-anthropic': 'sk-ant', 'hearlate-openai': 'sk-oai' },
    });
    const out = await router.ask('live', [
      { role: 'system', content: 'Translate' },
      { role: 'user', content: 'Email alice@example.com please' },
    ]);
    assert.ok(out.includes('alice@example.com'));
    assert.equal(seen[0].headers['x-api-key'], 'sk-ant');
    assert.equal(seen[0].headers['anthropic-version'], '2023-06-01');
    assert.equal(attempt, 2);

    // 2. Fallback activates when primary fails
    global.fetch = async (url) => {
      if (url.includes('anthropic.com')) return { ok: false, status: 503 };
      return {
        ok: true,
        json: async () => ({ choices: [{ message: { content: 'from-openai' } }] }),
      };
    };
    const fallbackOut = await router.ask('live', [{ role: 'user', content: 'hi' }], { retries: 1 });
    assert.equal(fallbackOut, 'from-openai');

    // 3. Ollama local models without key
    global.fetch = async (url) => {
      if (url.endsWith('/models')) {
        return { ok: true, json: async () => ({ data: [{ id: 'qwen3:8b' }, { id: 'llama3.3' }] }) };
      }
      return { ok: true, json: async () => ({ choices: [{ message: { content: 'local-ok' } }] }) };
    };
    const ollamaCfg = normalizeConfig({ chat_provider: 'ollama', live_model: 'qwen3:8b' });
    const ollamaEp = getChatEndpoint(ollamaCfg, 'live');
    assert.deepEqual(await listModels(ollamaEp, ''), ['llama3.3', 'qwen3:8b']);
    const ollamaRouter = new ChatRouter(ollamaCfg, {});
    assert.equal(await ollamaRouter.ask('live', [{ role: 'user', content: 'hi' }]), 'local-ok');
  } finally {
    global.fetch = origFetch;
  }
}

async function testSpeechProviders() {
  const origFetch = global.fetch;
  const pcm = Buffer.alloc(32000);
  try {
    // OpenAI
    global.fetch = async (url) => {
      assert.ok(url.endsWith('/audio/transcriptions'));
      return { ok: true, json: async () => ({ text: 'Hello world. Next line.' }) };
    };
    const oaiWords = await transcribeCloud(
      getSpeechEndpoint(normalizeConfig({ final_asr: 'openai' }), 'final'),
      'sk-oai',
      pcm,
      { lang: 'en', terms: ['Hearlate'] },
    );
    assert.equal(oaiWords.length, 2);

    // Mistral：默认的 2 代热词写成一个词，自己填了 3 代模型的按原样带空格；都不发语言，只要分段时间
    for (const [stt_model, sentModel, term] of [
      ['', 'voxtral-mini-latest', 'Demo_Co'],
      ['voxtral-mini-transcribe-latest', 'voxtral-mini-transcribe-latest', 'Demo Co'],
      ['voxtral-small-transcribe-3-1', 'voxtral-small-transcribe-3-1', 'Demo Co'],
    ]) {
      global.fetch = async (url, opt) => {
        assert.equal(url, 'https://api.mistral.ai/v1/audio/transcriptions');
        assert.equal(opt.body.get('model'), sentModel);
        assert.deepEqual(opt.body.getAll('context_bias'), [term, 'Hearlate']);
        assert.equal(opt.body.get('timestamp_granularities'), 'segment');
        assert.equal(opt.body.get('language'), null);
        const segments = [{ type: 'transcription_segment', text: ' Oi.', start: 0, end: 1, speaker_id: null }];
        return { ok: true, json: async () => ({ text: 'Oi.', language: null, segments }) };
      };
      const words = await transcribeCloud(
        getSpeechEndpoint(normalizeConfig({ final_asr: 'mistral', live_asr: 'mistral', stt_model }), 'final'),
        'test-key',
        pcm,
        { lang: 'pt', terms: ['Demo Co', 'Hearlate'] },
      );
      assert.deepEqual([words.length, words[0].end], [1, 1]);
    }

    // Gemini with UTF-8 byte offsets and store: false
    global.fetch = async (url, opt) => {
      assert.ok(url.endsWith('/interactions'));
      assert.equal(opt.headers['x-goog-api-key'], 'gem-key');
      const body = JSON.parse(opt.body);
      assert.equal(body.store, false);
      assert.equal(body.generation_config.transcription_config.mode.diarization_mode, 'speaker');
      return {
        ok: true,
        json: async () => ({
          status: 'completed',
          steps: [
            {
              type: 'model_output',
              content: [
                {
                  type: 'text',
                  text: 'Olá, mundo!',
                  annotations: [
                    { type: 'word_info', text: 'Olá', start_index: 0, end_index: 4, start_offset: '0s', end_offset: '0.5s', speaker: '1' },
                    { type: 'word_info', text: 'mundo', start_index: 6, end_index: 11, start_offset: '0.6s', end_offset: '1.0s', speaker: '1' },
                  ],
                },
              ],
            },
          ],
        }),
      };
    };
    const gemWords = await transcribeCloud(
      getSpeechEndpoint(normalizeConfig({ final_asr: 'gemini', diarize: true }), 'final'),
      'gem-key',
      pcm,
      { lang: 'pt', diarize: true },
    );
    assert.deepEqual(
      gemWords.map((w) => w.text),
      ['Olá,', 'mundo!'],
    );
    assert.equal(gemWords[0].who, '1');

    // Deepgram with diarize
    global.fetch = async (url, opt) => {
      assert.ok(url.includes('/listen?') && url.includes('diarize_model=latest'));
      assert.equal(opt.headers.Authorization, 'Token dg-key');
      return {
        ok: true,
        json: async () => ({
          results: {
            channels: [
              {
                alternatives: [
                  {
                    transcript: 'Price is 500.',
                    words: [{ punctuated_word: 'Price', start: 0, end: 0.4, speaker: 0 }],
                  },
                ],
              },
            ],
          },
        }),
      };
    };
    const dgWords = await transcribeCloud(
      getSpeechEndpoint(normalizeConfig({ final_asr: 'deepgram', diarize: true }), 'final'),
      'dg-key',
      pcm,
      { lang: 'en', diarize: true },
    );
    assert.equal(dgWords[0].who, '0');

    // Soniox upload + poll + transcript + DELETE cleanup
    const deleted = [];
    global.fetch = async (url, opt) => {
      if (opt.method === 'DELETE') {
        deleted.push(url);
        return { ok: true, json: async () => ({}) };
      }
      if (url.endsWith('/files')) return { ok: true, json: async () => ({ id: 'f1' }) };
      if (url.endsWith('/transcriptions')) return { ok: true, json: async () => ({ id: 'j1', status: 'completed' }) };
      if (url.endsWith('/transcript')) {
        return {
          ok: true,
          json: async () => ({
            text: 'Hello world',
            tokens: [
              { text: 'Hel', start_ms: 0, end_ms: 100, speaker: '1' },
              { text: 'lo', start_ms: 100, end_ms: 200, speaker: '1' },
              { text: ' world', start_ms: 250, end_ms: 500, speaker: '1' },
            ],
          }),
        };
      }
      throw Error('unexpected ' + url);
    };
    const sxWords = await transcribeCloud(
      getSpeechEndpoint(normalizeConfig({ final_asr: 'soniox', diarize: true }), 'final'),
      'sx-key',
      pcm,
      { lang: 'en', diarize: true },
    );
    assert.deepEqual(
      sxWords.map((w) => w.text),
      ['Hello', 'world'],
    );
    assert.equal(deleted.length, 2);

    // Streaming dialects sanity + 16->24kHz upsampler + VAD
    for (const id of ['xai', 'openai', 'deepgram', 'elevenlabs', 'assemblyai', 'soniox']) {
      const ep = getSpeechEndpoint(normalizeConfig({ live_asr: id }), 'live');
      const d = createDialect(ep, 'k', 'en', ['Hearlate']);
      assert.ok(d && d.url.startsWith('wss://'));
    }
    const up = new Upsampler16to24();
    const out24 = up.convert(Buffer.alloc(320));
    assert.equal(out24.length, 480);

    const vad = new EnergyPauseDetector({ maxSeconds: 2, silenceSeconds: 0.2, minSeconds: 0.1 });
    const loud = Buffer.alloc(3200);
    for (let i = 0; i < loud.length; i += 2) loud.writeInt16LE(10000, i);
    const silent = Buffer.alloc(3200);
    const evs = [...vad.feed(loud), ...vad.feed(loud), ...vad.feed(silent), ...vad.feed(silent), ...vad.feed(silent)];
    assert.ok(evs.some((e) => e.type === 'pause'));
  } finally {
    global.fetch = origFetch;
  }
}

async function testCalibratorAndLiveAi() {
  const corr = new Corrections({ 'hear late': 'Hearlate', 'elena': 'Elena' });
  assert.equal(corr.apply('Welcome to hear late, elena!'), 'Welcome to Hearlate, Elena!');

  // NumberGuard
  assert.equal(NumberGuard.same('Total is 48,500 USD', 'Total is 48500 USD'), true);
  assert.equal(NumberGuard.same('Pay 30% now, 70% later', 'Pay 70% now, 30% later'), false);
  assert.equal(NumberGuard.same('Deliver on March 15', 'Deliver on March 16'), false);
  assert.equal(NumberGuard.same('价格是两万元', '价格是三万元'), false);

  // FuzzyGlossary: fixes proper noun, leaves common words & plurals untouched
  const fuzzy = new FuzzyGlossary(['Hearlate', 'OpenAI', 'Apple', 'Invoice']);
  assert.equal(fuzzy.apply('We use open ai and Hearlote daily.').text, 'We use OpenAI and Hearlate daily.');
  assert.equal(fuzzy.apply('I ate an apple and sent invoices.').text, 'I ate an apple and sent invoices.');
  assert.equal(fuzzy.canSpread({ wrong: 'Hearlote', right: 'Hearlate' }), true);
  assert.equal(fuzzy.canSpread({ wrong: 'apple', right: 'Apple' }), false);

  // LiveCalibrator parsing: handles <think>, rejects changed numbers, keeps valid fixes
  const inputs = [
    { index: 0, source: 'Hearlote costs $500 on March 15.', zh: 'Hearlote 在 3 月 15 日报价 500 美元。' },
    { index: 1, source: 'We ordered 20 tons.', zh: '我们订了 20 吨。' },
  ];
  const raw =
    '<think>checking...</think>```json\n' +
    JSON.stringify({
      items: [
        {
          id: 0,
          source: 'Hearlate costs $500 on March 15.',
          zh: 'Hearlate 在 3 月 15 日报价 500 美元。',
          fixes: [{ wrong: 'Hearlote', right: 'Hearlate' }],
        },
        {
          id: 1,
          source: 'We ordered 30 tons.', // altered number! must be dropped
          zh: '我们订了 30 吨。',
          fixes: [],
        },
      ],
    }) +
    '\n```';
  const parsed = parseCalibrationReply(raw, inputs, true);
  assert.equal(parsed.length, 1);
  assert.equal(parsed[0].index, 0);
  assert.equal(parsed[0].source, 'Hearlate costs $500 on March 15.');
  assert.deepEqual(parsed[0].fixes, [{ wrong: 'Hearlote', right: 'Hearlate' }]);

  const calibrator = new LiveCalibrator(async () => raw, { glossary: 'Hearlate' });
  const calRes = await calibrator.calibrate(inputs, { context: [], translated: true });
  assert.equal(calRes.length, 1);

  // LiveMinutesManager + assistLive
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'hl-min-'));
  try {
    const mgr = new LiveMinutesManager(
      async () =>
        JSON.stringify({
          summary: '双方确认了 48,500 美元报价并约定周五前发合同。',
          topics: [{ title: '报价与交期', time: '00:10', status: 'ongoing', points: ['总价 48,500 美元'] }],
          decisions: [{ text: '按 48,500 美元成交', time: '00:10' }],
          todos: [{ text: '发送正式合同', owner: 'Elena', due: '周五', time: '00:25' }],
        }),
      { folder: tmp, meetingName: '报价沟通' },
    );
    const lines = [
      { i: 0, sec: 10, text: 'The total is $48,500.', zh: '总价是 48,500 美元。' },
      { i: 1, sec: 25, text: 'Elena will send the contract by Friday.', zh: 'Elena 周五前发合同。' },
      { i: 2, sec: 35, text: 'Agreed.', zh: '同意。' },
    ];
    assert.equal(mgr.shouldAutoRefresh(3, 0), true);
    const res = await mgr.refresh(lines, [{ sec: 12, text: '核对运费', mark: true }], { force: true });
    assert.equal(res.changed, true);
    assert.equal(res.topics.length, 1);
    assert.equal(res.todos[0].owner, 'Elena');
    assert.ok(fs.existsSync(path.join(tmp, 'live_minutes.json')));
    const md = minutesToMarkdown(res);
    assert.ok(md.includes('## 实时滚动纪要') && md.includes('发送正式合同'));

    // 等回复时新来的字幕和笔记不能算作已处理
    const growing = lines.map((l) => ({ ...l }));
    const jots = [];
    const sent = [];
    const slow = new LiveMinutesManager(async (messages) => {
      sent.push(messages[1].content);
      if (sent.length === 1) {
        for (let i = 0; i < 10; i++) growing.push({ i: 3 + i, sec: 40 + i, text: `late-${i}.`, zh: '' });
        jots.push({ sec: 41, text: '后加的笔记' });
      }
      return JSON.stringify({ summary: '进行中', topics: [], decisions: [], todos: [] });
    });
    const early = await slow.refresh(growing, jots);
    assert.deepEqual([early.processed_count, early.notes_count], [3, 0]);
    const later = await slow.refresh(growing, jots);
    assert.deepEqual([later.processed_count, later.notes_count], [13, 1]);
    for (let i = 0; i < 10; i++) assert.ok(sent[1].includes(`late-${i}.`));

    // 一次放不下的发言分几次送，不能漏
    const long = Array.from({ length: 6 }, (_, i) => ({ i, sec: i * 60, text: `part-${i} ${'x'.repeat(9000)}`, zh: '' }));
    const parts = [];
    const chunked = new LiveMinutesManager(async (messages) => {
      parts.push(messages[1].content);
      return JSON.stringify({ summary: '进行中', topics: [], decisions: [], todos: [] });
    });
    for (let i = 0; i < 6 && (chunked.state?.processed_count || 0) < long.length; i++) await chunked.refresh(long);
    assert.equal(chunked.state.processed_count, 6);
    for (let i = 0; i < 6; i++) assert.ok(parts.join('').includes(`part-${i} `));

    const recap = await assistLive(async () => '正在确认 48,500 美元报价。', lines, { mode: 'recap' });
    assert.ok(recap.includes('48,500'));
    await assert.rejects(() => assistLive(async () => 'ok', lines, { mode: 'say', text: '' }));
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
}

function testExportsAndDocx() {
  const meeting = {
    name: '报价会议',
    date: '2026-12-29',
    duration: 30,
    summary: '## 结论\n- 确认 48,500 美元报价 [00:00:05]',
    notes: [{ sec: 5, text: '注意运费', mark: true }],
    gaps: [{ track: '麦克风', start: 12, end: 18 }],
    rows: [
      { s: 5, end: 10, who: '对方', text: '=SUM(A1) Total $48,500', zh: '总价 48,500 美元' },
      { s: 5, end: 8, who: '我', text: 'Got it.', zh: '明白。' },
    ],
  };

  // SRT merges same-start overlapping speakers cleanly
  const srt = renderExport(meeting, 'srt', 'both');
  assert.ok(srt.includes('00:00:05,000 --> 00:00:10,000') && srt.includes('我：Got it.'));

  // VTT
  const vtt = renderExport(meeting, 'vtt', 'target');
  assert.ok(vtt.startsWith('WEBVTT') && vtt.includes('总价 48,500 美元') && !vtt.includes('=SUM(A1)'));

  // CSV formula protection + BOM
  const csv = renderExport(meeting, 'csv', 'both');
  assert.ok(csv.startsWith('\ufeff') && csv.includes("'=SUM(A1)"));

  // JSON target-only strips source text, summary, and notes
  const jsonTarget = JSON.parse(renderExport(meeting, 'json', 'target'));
  assert.equal(jsonTarget.summary, undefined);
  assert.equal(jsonTarget.paragraphs[0].text, undefined);
  assert.equal(jsonTarget.paragraphs[0].zh, '总价 48,500 美元');

  // Markdown includes gaps and notes
  const md = renderExport(meeting, 'md', 'both');
  assert.ok(md.includes('录音缺失') && md.includes('注意运费'));

  // Pure-Node DOCX is a valid ZIP containing word/document.xml
  const docx = renderExport(meeting, 'docx', 'both');
  assert.ok(Buffer.isBuffer(docx) && docx.readUInt32LE(0) === 0x04034b50);
  assert.ok(docx.includes(Buffer.from('word/document.xml')));
  // Verify deflate decompression of word/document.xml entry
  const nameLen = docx.readUInt16LE(26);
  assert.equal(docx.subarray(30, 30 + nameLen).toString('utf8'), '[Content_Types].xml');
  const compSize = docx.readUInt32LE(18);
  const inflated = zlib.inflateRawSync(docx.subarray(30 + nameLen, 30 + nameLen + compSize)).toString('utf8');
  assert.ok(inflated.includes('wordprocessingml.document.main+xml'));
}

async function testEndToEndLiveAndOrganizeWithMultiProvider() {
  let socket;
  class FakeWS extends EventEmitter {
    constructor() {
      super();
      socket = this;
      this.readyState = 1;
      this.bufferedAmount = 0;
      this.sent = [];
      queueMicrotask(() => {
        this.emit('open');
        this.emit('message', JSON.stringify({ type: 'transcript.created' }));
      });
    }
    send(p) {
      this.sent.push(p);
    }
    close() {
      this.emit('close');
    }
    terminate() {
      this.emit('close');
    }
  }
  const origFetch = global.fetch;
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'hl-e2e-'));
  try {
    global.fetch = async (url, opt) => {
      const body = JSON.parse(opt.body);
      const sys = body.messages?.[0]?.content || '';
      if (sys.includes('refine recently finalized')) {
        return {
          ok: true,
          json: async () => ({
            choices: [
              {
                message: {
                  content: JSON.stringify({
                    items: [
                      {
                        id: 0,
                        source: 'Hearlate costs $500.',
                        zh: 'Hearlate 报价 500 美元。',
                        fixes: [{ wrong: 'Hearlote', right: 'Hearlate' }],
                      },
                    ],
                  }),
                },
              },
            ],
          }),
        };
      }
      if (sys.includes('实时滚动会议纪要')) {
        return {
          ok: true,
          json: async () => ({
            choices: [
              {
                message: {
                  content: JSON.stringify({
                    summary: '确认 Hearlate 报价 500 美元。',
                    topics: [{ title: '报价', time: '00:01', status: 'ongoing', points: ['500 美元'] }],
                    decisions: [{ text: '确认报价 500 美元', time: '00:01' }],
                    todos: [],
                  }),
                },
              },
            ],
          }),
        };
      }
      return {
        ok: true,
        json: async () => ({
          choices: [{ message: { content: 'Hearlote 报价 500 美元。' } }],
        }),
      };
    };

    const cfg = normalizeConfig({
      live_asr: 'xai',
      final_asr: 'xai',
      chat_provider: 'openai',
      exports: ['docx', 'srt', 'md'],
      live_minutes: true,
      caption_calibration: true,
      ai_term_correction: true,
    });
    const keys = { v: 2, providers: { 'hearlate-xai': 'xai-k', 'hearlate-openai': 'sk-oai' } };
    const meta = { name: 'E2E 会议', lang: 'en', target_language: 'zh-Hans', terms: ['Hearlate'] };
    const rec = engine.recorder(dir, meta);
    rec.push(Buffer.alloc(6400));

    const events = [];
    const session = engine.live(keys, meta, (t, d) => events.push([t, d]), FakeWS, null, {
      config: cfg,
      folder: dir,
    });
    await new Promise((r) => setTimeout(r, 20));
    socket.emit(
      'message',
      JSON.stringify({ type: 'transcript.partial', text: 'Hearlote costs $500.', is_final: true, start: 1 }),
    );
    await new Promise((r) => setTimeout(r, 50));
    session.addNote({ text: '重点报价', mark: true, sec: 1 });
    const minRes = await session.refreshLiveMinutes(true);
    assert.ok(minRes.summary.includes('500'));
    session.close();
    rec.close();

    // Organize with automatic DOCX / SRT / MD export
    const count = await engine.organize(
      dir,
      keys,
      () => {},
      async (k, m, b, o, who) =>
        who === '对方' ? [{ s: 1, end: 3, who: '对方', text: 'Hearlote costs $500.' }] : [],
      async (k, p, s, fmt) => (fmt ? '{"t":["Hearlate 报价 500 美元。"]}' : '## 结论\n- 确认 500 美元 [00:00:01]'),
      { config: cfg },
    );
    assert.equal(count, 1);
    assert.ok(fs.existsSync(path.join(dir, '会议纪要.docx')));
    assert.ok(fs.existsSync(path.join(dir, '字幕.srt')));
    assert.ok(fs.existsSync(path.join(dir, '会议记录.md')));
    const exported = engine.exportMeeting(dir, 'csv', 'target', cfg);
    assert.ok(fs.existsSync(exported.file));
  } finally {
    global.fetch = origFetch;
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

// 快速连接的六家：名单和顺序跟 Mac 一致，切换时清掉自定义项，测试只连这一家
async function testQuickConnect() {
  const ids = ['xai', 'openai', 'gemini', 'qwen', 'groq', 'mistral'];
  assert.deepEqual(standardProviders(), ids);
  const { speech, chat } = loadCatalog();
  const custom = normalizeConfig({
    chat_base_url: 'https://old.example.com/v1',
    stt_model: 'old',
    live_model: 'old',
    fallback_provider: 'deepseek',
    target_language: 'en',
  });
  assert.equal(standardProvider(custom), null);

  const origFetch = global.fetch;
  const hosts = [];
  const prompts = [];
  class Ready extends EventEmitter {
    constructor(url) {
      super();
      hosts.push(new URL(url).host);
      queueMicrotask(() => {
        this.emit('open');
        for (const type of ['transcript.created', 'session.updated']) this.emit('message', JSON.stringify({ type }));
      });
    }
    send() {}
    close() {}
  }
  try {
    global.fetch = async (url, opt) => {
      hosts.push(new URL(url).host);
      if (typeof opt?.body === 'string') prompts.push(opt.body);
      const body = {
        text: '',
        words: [],
        segments: [],
        choices: [{ message: { content: 'ok' } }],
        status: 'completed',
      };
      return { ok: true, status: 200, json: async () => body, text: async () => JSON.stringify(body) };
    };
    for (const id of ids) {
      const cfg = normalizeConfig({ ...custom, ...standardPatch(id) });
      assert.equal(standardProvider(cfg), id);
      hosts.length = prompts.length = 0;
      const keys = { v: 2, providers: { [chat[id].key_service]: 'candidate' } };
      const res = await engine.checkKeys(keys, Ready, cfg);
      assert.ok(res.ok, `${id}: ${res.error}`);
      const allowed = [chat[id].base_url, speech[id].base_url, speech[id].live_url].filter(Boolean).map((u) => new URL(u).host);
      assert.ok(hosts.length >= 3, id);
      for (const host of hosts) assert.ok(allowed.includes(host), `${id} 连了 ${host}`);
      // 译文语言是英语时，不能拿英语句子去测
      assert.ok(prompts.some((x) => x.includes('Nos vemos el viernes.')), id);
    }
  } finally {
    global.fetch = origFetch;
  }
}

(async () => {
  await testConfigAndI18n();
  await testQuickConnect();
  await testMultiProviderCredentials();
  testPrivacyMatchesSharedCases();
  await testChatProvidersAndFallback();
  await testSpeechProviders();
  await testLiveTimeline();
  await testCalibratorAndLiveAi();
  testExportsAndDocx();
  await testEndToEndLiveAndOrganizeWithMultiProvider();
  console.log('PASS Phase 1: config, i18n, multi-provider ASR/LLM, privacy, calibrator, live minutes, assist, exports & DOCX');
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
