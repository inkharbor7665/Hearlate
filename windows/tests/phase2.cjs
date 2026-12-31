'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const { createConfigStore, normalizeConfig } = require('../config.cjs');
const engine = require('../engine.cjs');
const library = require('../library.cjs');
const todos = require('../todos.cjs');
const push = require('../push.cjs');
const updates = require('../updates.cjs');

function seedMeeting(root, id, { name, start, rows, summary, notes = [], gaps = [], audioSeconds = 2 } = {}) {
  const dir = path.join(root, id);
  fs.mkdirSync(dir, { recursive: true });
  const meta = {
    name,
    lang: 'en',
    target_language: 'zh-Hans',
    start,
    terms: ['Hearlate'],
    notes,
    gaps,
  };
  fs.writeFileSync(path.join(dir, 'meeting.json'), JSON.stringify(meta));
  fs.writeFileSync(path.join(dir, '翻译进度.json'), JSON.stringify(rows));
  fs.writeFileSync(path.join(dir, '会议纪要.txt'), '\ufeff' + summary);
  fs.writeFileSync(path.join(dir, '已完成.json'), JSON.stringify({ count: rows.length }));
  const pcm = Buffer.alloc(16000 * 4 * audioSeconds);
  for (let i = 0; i < pcm.length; i += 4) pcm.writeInt16LE(1200, i);
  fs.writeFileSync(path.join(dir, '录音.wav'), Buffer.concat([engine.header(pcm.length, 2), pcm]));
  return dir;
}

async function testLibrarySearchQAAndEditing() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'hl-p2-'));
  const notesDir = path.join(root, 'obsidian');
  fs.mkdirSync(notesDir);
  const cfgStore = createConfigStore(path.join(root, 'config.json'));
  const cfg = normalizeConfig({ notes_dir: notesDir, exports: ['md', 'srt'], hide_numbers: true });
  const listFn = () =>
    fs
      .readdirSync(root, { withFileTypes: true })
      .filter((x) => x.isDirectory() && /^\d{8}-\d{6}-[a-f0-9]{8}$/.test(x.name))
      .map((x) => {
        const m = JSON.parse(fs.readFileSync(path.join(root, x.name, 'meeting.json'), 'utf8'));
        return { id: x.name, name: m.name, started: m.start, done: fs.existsSync(path.join(root, x.name, '已完成.json')) };
      })
      .reverse();

  try {
    // 9 templates loaded
    const templates = library.listTemplates();
    assert.equal(templates.length, 9);
    assert.equal(library.pickTemplate('sales').name, '客户沟通');

    const d1 = seedMeeting(root, '20261101-100000-aaaaaaaa', {
      name: '青湾报价一轮',
      start: '2026-11-01T10:00:00.000Z',
      rows: [
        { s: 5, end: 12, who: '对方 1', text: 'Hi, my name is Elena from Hearlote. Price is $48,500.', zh: '你好，我是 Hearlote 的 Elena，报价 48,500 美元。' },
        { s: 15, end: 20, who: '我', text: 'Email me at buyer@example.com.', zh: '请发邮箱 buyer@example.com。' },
      ],
      summary: '## 结论\n- 确认 48,500 美元报价 [00:00:05]\n## 待办\n- [ ] Elena 周五前发合同 [00:00:05]\n- [x] 我方确认样品 [00:00:15]',
      notes: [{ sec: 5, text: '核对运费', mark: true }],
    });
    const d2 = seedMeeting(root, '20261228-100000-bbbbbbbb', {
      name: '青湾报价二轮',
      gaps: [{ track: '麦克风', start: 1, end: 3 }, { track: '麦克风', start: 6, end: 7 }],
      // 下面按「30 天前」清理录音，写死日期过一个月就会失败
      start: new Date(Date.now() - 86400 * 1000).toISOString(),
      rows: [
        { s: 3, end: 9, who: '对方', text: 'Final delivery is March 15 for 20 tons.', zh: '最终交期 3 月 15 日，20 吨。' },
      ],
      summary: '## 结论\n- 交期改为 3 月 15 日 [00:00:03]\n## 待办\n- [ ] 安排 20 吨船期 [00:00:03]',
    });

    // Show & talk stats
    const detail = library.showMeeting(d1);
    assert.equal(detail.talk.length, 2);
    assert.equal(detail.todos.length, 2);

    // Search
    const found = library.searchMeetings(root, listFn, '48,500');
    assert.equal(found.length, 1);
    assert.equal(found[0].id, '20261101-100000-aaaaaaaa');

    // Rename + speaker rename + Obsidian notes_dir sync (with user-edit protection!)
    const renamed = library.renameMeeting(d1, { name: '青湾正式报价', speakers: { '对方 1': 'Elena' } }, cfg);
    assert.equal(renamed.name, '青湾正式报价');
    assert.equal(renamed.rows[0].who, 'Elena');
    const syncedFiles = fs.readdirSync(notesDir);
    assert.equal(syncedFiles.length, 1);
    const notePath = path.join(notesDir, syncedFiles[0]);
    assert.ok(fs.readFileSync(notePath, 'utf8').includes('青湾正式报价'));
    // User edits the synced note -> subsequent sync must NOT overwrite it
    fs.writeFileSync(notePath, '# My custom Obsidian edit\n');
    library.syncToNotesDir(d1, cfg);
    assert.equal(fs.readFileSync(notePath, 'utf8'), '# My custom Obsidian edit\n');
    // 换了笔记文件夹：新文件夹里要有一份；在新文件夹里删掉后不再放回去
    const otherDir = path.join(root, 'obsidian-2');
    fs.mkdirSync(otherDir);
    const moved = { ...cfg, notes_dir: otherDir };
    const copied = library.syncToNotesDir(d1, moved);
    assert.equal(path.dirname(copied), otherDir);
    assert.equal(library.syncToNotesDir(d1, moved), copied);
    fs.unlinkSync(copied);
    assert.equal(library.syncToNotesDir(d1, moved), null);
    assert.ok(!fs.existsSync(copied));
    library.syncToNotesDir(d1, cfg);
    assert.equal(fs.readFileSync(notePath, 'utf8'), '# My custom Obsidian edit\n');

    // Word correction + remember in config
    const fixed = library.correctWords(d1, { wrong: 'Hearlote', right: 'Hearlate', remember: true }, cfg, cfgStore);
    assert.equal(fixed.count, 1);
    assert.ok(fixed.meeting.rows[0].text.includes('Hearlate'));
    assert.equal(cfgStore.read().replacements.Hearlote, 'Hearlate');

    // Clipboard prompt honors hide_numbers
    const clip = library.clipboardPrompt(d1, cfg, 'sales');
    assert.ok(!clip.includes('buyer@example.com') && clip.includes('EMAIL_1'));

    // Single meeting Q&A with verified + unverified timestamps
    const ans = await library.askMeeting(
      d1,
      '报价多少？',
      {},
      cfg,
      async () => '报价是 48,500 美元 [00:00:05]，另有 [00:99:99]。',
    );
    assert.ok(ans.includes('[00:00:05]') && ans.includes('〔时间待核实〕'));

    // Cross-meeting Q&A, digest, prepare brief
    const allAns = await library.askAllMeetings(
      root,
      listFn,
      '交期和报价？',
      {},
      cfg,
      {},
      async () => '最新交期 3 月 15 日 [1|00:00:03]，报价 48,500 美元 [2|00:00:05]，假出处 [9|00:00:01]。',
    );
    assert.equal(allAns.sources.length, 2);
    assert.ok(allAns.answer.includes('[1]') && allAns.answer.includes('[2]') && allAns.answer.includes('〔出处待核实〕'));

    const digest = await library.digestMeetings(root, listFn, {}, cfg, { days: 0 }, async () => '## 最重要的几件事\n- 确认交期 [1|00:00:03]');
    assert.ok(digest.summary.includes('确认交期'));

    const brief = await library.prepareBrief(root, listFn, '青湾', {}, cfg, { days: 0 }, async () => '## 上次谈到哪里\n- 确认 48,500 美元 [1|00:00:05]');
    assert.ok(brief.summary.includes('48,500'));

    // Re-summarize with template + autoTitle
    const resum = await library.resummarize(d2, {}, cfg, { template: 'brief' }, async () => '## 一句话总结\n- 3 月 15 日交 20 吨 [00:00:03]');
    assert.equal(resum.template, 'brief');
    const title = await library.autoTitle(resum.summary, {}, cfg, async () => '「青湾 20 吨交期确认」');
    assert.equal(title, '青湾 20 吨交期确认');
    library.renameMeeting(d2, { name: title }, cfg);
    const replay = (dir) => fs.readFileSync(path.join(dir, '会议回听.html'), 'utf8');
    assert.ok(replay(d2).includes('录音缺失：麦克风 00:00:01–00:00:03，麦克风 00:00:06–00:00:07'));
    assert.ok(!replay(d1).includes('录音缺失'));
    library.renameMeeting(d2, { speakers: { 对方: 'Sam' } }, { ...cfg, ui_language: 'en' });
    assert.ok(replay(d2).includes('Missing audio: Microphone 00:00:01–00:00:03'));

    // Follow-up email drafting with hallucinated number warning
    const draft = await library.draftFollowUp(
      d1,
      {},
      cfg,
      { kind: 'email' },
      async () => 'Subject: Follow-up\n\nHi ___, confirming $48,500 and $99,999 bonus.\n=====\n中文意思：确认 48,500 美元。',
    );
    assert.equal(draft.subject, 'Follow-up');
    assert.ok(draft.meaning.includes('48,500'));
    assert.ok(draft.check.includes('99999'));
    assert.ok(!draft.check.includes('48500'));

    // Chapters, guessSpeakers, suggestTerms
    const chapters = await library.generateChapters(d1, {}, cfg, async () =>
      JSON.stringify({ chapters: [{ time: '00:00:05', title: '报价与邮箱' }, { time: '00:55:55', title: '无效时间' }] }),
    );
    assert.equal(chapters.length, 1);

    // Reset speaker rename to test guessing
    library.renameMeeting(d1, { speakers: { '对方 1': '' } }, cfg);
    const guesses = await library.guessSpeakers(d1, {}, cfg, async () =>
      JSON.stringify({ names: [{ speaker: '对方 1', name: 'Elena', time: '00:00:05' }] }),
    );
    assert.equal(guesses.length, 1);
    assert.equal(guesses[0].name, 'Elena');

    const terms = await library.suggestTerms(d1, {}, cfg, ['Hearlate'], async () =>
      JSON.stringify({ terms: ['Hearlate', 'Elena', 'NotInTranscript'] }),
    );
    assert.deepEqual(
      terms.map((x) => x.term),
      ['Elena'],
    );

    // Re-translate
    const retrans = await library.retranslate(d2, 'es', {}, cfg, () => {}, async () =>
      JSON.stringify({ t: ['La entrega final es el 15 de marzo para 20 toneladas.'] }),
    );
    assert.equal(retrans.target_language, 'es');
    assert.ok(retrans.rows[0].zh.includes('15 de marzo'));

    // 重新识别：失败时旧稿一个字节都不动，成功才换
    const snapshot = () =>
      Object.fromEntries(fs.readdirSync(d2).map((n) => [n, fs.readFileSync(path.join(d2, n)).toString('base64')]));
    const before = snapshot();
    await assert.rejects(
      () =>
        library.retranscribe(d2, { language: 'es' }, {}, cfg, () => {}, async (work) => {
          fs.writeFileSync(path.join(work, '双语全文.txt'), '只做了一半');
          throw Error('转写服务网络超时或无法连接');
        }),
      /网络超时/,
    );
    assert.deepEqual(snapshot(), before);
    fs.writeFileSync(path.join(d2, '段落-0-0.json'), '[]');
    const redone = await library.retranscribe(d2, { language: 'es' }, {}, cfg, () => {}, async (work) => {
      assert.ok(fs.existsSync(path.join(work, '录音.wav')));
      fs.writeFileSync(path.join(work, '翻译进度.json'), JSON.stringify([{ s: 1, end: 2, who: '对方', text: 'Hola', zh: '你好' }]));
      fs.writeFileSync(path.join(work, '会议纪要.txt'), '\ufeff## 结论\n- 新稿');
      fs.writeFileSync(path.join(work, '已完成.json'), '{"count":1}');
    });
    assert.equal(redone.language, 'es');
    assert.equal(redone.rows[0].text, 'Hola');
    assert.ok(redone.audioBytes > 44 && !fs.existsSync(path.join(d2, '段落-0-0.json')));
    assert.ok(!fs.readdirSync(root).some((n) => n.startsWith('.')));

    // Audio clip export
    const clipOut = library.exportAudioClip(d1, { start: 0, end: 1 });
    assert.ok(fs.existsSync(clipOut.file));
    assert.equal(fs.statSync(clipOut.file).size, 44 + 16000 * 4);

    // Import pure-Node WAV file
    const srcWav = path.join(root, 'sample-input.wav');
    const monoPcm = Buffer.alloc(16000 * 2);
    for (let i = 0; i < monoPcm.length; i += 2) monoPcm.writeInt16LE(2000, i);
    fs.writeFileSync(srcWav, Buffer.concat([engine.header(monoPcm.length, 1), monoPcm]));
    const imported = await library.importMediaFile(
      root,
      srcWav,
      { name: '导入测试' },
      {},
      cfg,
      () => {},
      async (dir) => {
        fs.writeFileSync(path.join(dir, '翻译进度.json'), JSON.stringify([{ s: 0, end: 1, who: '对方', text: 'Hi', zh: '你好' }]));
        fs.writeFileSync(path.join(dir, '会议纪要.txt'), '\ufeff## 结论\n- 测试');
        fs.writeFileSync(path.join(dir, '已完成.json'), JSON.stringify({ count: 1 }));
      },
    );
    assert.equal(imported.meeting.name, '导入测试');

    // Global Todos list + toggle
    const openTodos = todos.allTodos(root, listFn, { includeDone: false });
    assert.equal(openTodos.length, 1);
    const toggled = todos.markTodos(d1, [openTodos[0].id], true);
    assert.ok(toggled.every((x) => x.done));
    assert.equal(todos.allTodos(root, listFn, { includeDone: false }).length, 0);

    // Storage list & drop audio older than 30 days (d1 is Nov 1 -> dropped; d2 is yesterday -> kept!)
    const beforeStore = library.listStorage(root, listFn);
    assert.ok(beforeStore.meetings.length >= 2);
    const dropped = await library.dropAudio(root, listFn, { days: 30 });
    assert.ok(dropped.ids.includes('20261101-100000-aaaaaaaa'));
    assert.ok(!dropped.ids.includes('20261228-100000-bbbbbbbb'));
    assert.equal(fs.existsSync(path.join(d1, '录音.wav')), false);
    assert.equal(fs.existsSync(path.join(d1, '会议纪要.txt')), true);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
}

async function testPushBots() {
  // Address validation
  assert.throws(() => push.validateAddress('feishu', 'https://evil.example.com/hook'));
  assert.throws(() => push.validateAddress('dingtalk', 'http://oapi.dingtalk.com/robot'));
  assert.ok(push.validateAddress('feishu', 'https://open.feishu.cn/open-apis/bot/v2/hook/abc'));
  assert.ok(push.validateAddress('wecom', 'http://localhost:9999/hook'));

  // UTF-8 byte splitting preserves Chinese characters cleanly
  const chunks = push.splitUtf8('你好世界'.repeat(100), 50);
  assert.ok(chunks.length > 1);
  assert.ok(chunks.every((c) => Buffer.byteLength(c, 'utf8') <= 50 && !c.includes('\ufffd')));

  // Feishu & DingTalk signing
  const fsReq = push.buildPayload('feishu', 'https://open.feishu.cn/hook', 'sec123', '标题 会议纪要', '内容');
  assert.ok(fsReq.body.sign && fsReq.body.timestamp);
  const dtReq = push.buildPayload('dingtalk', 'https://oapi.dingtalk.com/robot/send?access_token=1', 'SECabc', '标题', '内容');
  assert.ok(dtReq.url.includes('&timestamp=') && dtReq.url.includes('&sign='));

  // Mock send + error mapping
  const origFetch = global.fetch;
  const sentBodies = [];
  try {
    global.fetch = async (url, opt) => {
      sentBodies.push({ url, body: JSON.parse(opt.body) });
      return { ok: true, text: async () => JSON.stringify({ code: 0 }) };
    };
    const fakeStore = {
      'hearlate-push-feishu': 'https://open.feishu.cn/open-apis/bot/v2/hook/test',
      'hearlate-push-feishu-secret': 'my-secret',
      'hearlate-push-webhook': 'https://hooks.example.com/hearlate',
    };
    const meeting = {
      name: '报价沟通',
      date: '2026-12-29',
      duration: 120,
      summary: '## 结论\n- <at user_id="all">确认报价</at> [00:00:05]\n- [ ] 发合同',
      todos: [{ id: '1', text: '发合同', done: false }],
    };
    const count = await push.sendToTarget(meeting, 'feishu', fakeStore);
    assert.equal(count, 1);
    const md = sentBodies[0].body.card.body.elements[0].content;
    assert.ok(!md.includes('<at') && md.includes('＜at') && md.includes('☐ 发合同'));

    // 按界面语言发；钉钉和飞书的关键词在外语标题里也要保留
    const { createI18n } = require('../i18n.cjs');
    sentBodies.length = 0;
    await push.sendToTarget(meeting, 'feishu', fakeStore, { t: createI18n('en').t });
    const card = JSON.stringify(sentBodies[0].body);
    assert.match(card, /duration 02:00/);
    assert.match(card, /Meeting Minutes \(会议纪要\)/);

    // Platform error code translation
    global.fetch = async () => ({ ok: true, text: async () => JSON.stringify({ code: 19024 }) });
    await assert.rejects(() => push.sendToTarget(meeting, 'feishu', fakeStore), /关键词/);
  } finally {
    global.fetch = origFetch;
  }
}

async function testUpdateChecker() {
  assert.equal(updates.isNewer('1.10.0', '1.9.0'), true);
  assert.equal(updates.isNewer('1.4', '1.4.0'), false);
  assert.equal(updates.isNewer('1.0.9', '1.0.8'), true);

  // Release without Windows exe is ignored
  assert.equal(
    updates.parseLatestWindowsVersion({
      tag_name: 'v1.0.9',
      assets: [{ name: 'Hearlate-1.0.9-macOS-arm64.dmg' }],
    }),
    null,
  );
  // Release with Windows exe is detected
  const res = await updates.checkForUpdate('1.0.8', async () => ({
    tag_name: 'v1.0.9',
    assets: [{ name: 'Hearlate-1.0.9-Windows-x64.exe' }],
  }));
  assert.equal(res.status, 'available');
  assert.equal(res.version, '1.0.9');
}

(async () => {
  await testLibrarySearchQAAndEditing();
  await testPushBots();
  await testUpdateChecker();
  console.log('PASS Phase 2: library, search, Q&A, 9 templates, drafts, chapters, speakers, terms, clip, import, Obsidian sync, todos, push bots, storage, updates');
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
