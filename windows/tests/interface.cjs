const { chromium } = require('playwright-core'),
  { pathToFileURL } = require('url'),
  path = require('node:path'),
  assert = require('node:assert/strict'),
  { createI18n, loadTable } = require('../i18n.cjs');
const LANGS = ['en', 'es', 'pt-BR'];
const perLang = (make) => Object.fromEntries(['zh-Hans', ...LANGS].map((lang) => [lang, make(lang)]));
(async () => {
  const b = await chromium.launch({
    channel: 'chrome',
    headless: true,
    args: [
      '--disable-background-networking',
      '--allow-file-access-from-files',
      '--autoplay-policy=no-user-gesture-required',
    ],
  });
  try {
    const p = await b.newPage({ viewport: { width: 620, height: 680 } });
    p.on('pageerror', (e) => console.error('ERROR', e.message));
    await p.addInitScript(() => {
      let authorised = false,
        profiles = [];
      window.meeting = {
        send: (data) => (window.samples = (window.samples || 0) + data.byteLength),
        events: (f) => (window.emit = f),
        cmd: async (cmd, opt) => {
          if (cmd === 'site') (window.sites ??= []).push(opt);
          if (cmd === 'state')
            return {
              active: authorised,
              list: [],
              savedKeys: window.saved || [],
              routeText: '音频和文字发往 xAI Grok。',
              quick: {
                current: 'xai',
                providers: [
                  { id: 'qwen', name: '阿里云百炼（通义千问）', service: 'hearlate-qwen', stream: false, recommended: true },
                  { id: 'openai', name: 'OpenAI', service: 'hearlate-openai', stream: true, recommended: true, hasEnvKey: true },
                  { id: 'xai', name: 'xAI Grok', service: 'hearlate-xai', stream: true },
                  { id: 'groq', name: 'Groq', service: 'hearlate-groq', stream: false },
                ],
              },
            };
          if (cmd === 'recordGap') (window.gaps ??= []).push(opt);
          if (cmd === 'profiles') {
            if (opt?.name) profiles = opt.remove ? [] : [opt];
            return { profiles };
          }
          if (cmd === 'demo') window.demoOpened = true;
          if (cmd === 'shareHide') return { hidden: opt };
          if (cmd === 'saveKeys') {
            (window.asked ??= []).push(opt);
            if (opt.paste) return { error: '剪贴板中没有可识别的阿里云百炼密钥，请手动粘贴。' };
            authorised = opt.key === 'sample' && opt.provider === 'groq';
            return { ok: authorised, error: '测试失败' };
          }
          if (cmd === 'begin' || cmd === 'end') return { ok: true };
        },
      };
      window.stream = () => {
        const ctx = new AudioContext(),
          src = ctx.createOscillator(),
          dest = ctx.createMediaStreamDestination();
        src.connect(dest);
        src.start();
        return dest.stream;
      };
      navigator.mediaDevices.getDisplayMedia = window.stream;
      window.micOpens = 0;
      navigator.mediaDevices.getUserMedia = async () => {
        window.micOpens += 1;
        if (window.micGone) throw new DOMException('gone', 'NotFoundError');
        return (window.mic = window.stream());
      };
      // 真的拔掉设备时，浏览器停掉音轨并发 ended
      window.unplug = () => {
        const track = window.mic.getAudioTracks()[0];
        track.stop();
        track.dispatchEvent(new Event('ended'));
      };
    });
    await p.goto(pathToFileURL(path.join(__dirname, '../index.html')).href);
    p.setDefaultTimeout(3500);
    if (process.env.PREVIEW_DIR)
      await p.screenshot({ path: path.join(process.env.PREVIEW_DIR, 'windows.png') });
    await p.click('#demo');
    assert.ok(await p.evaluate(() => window.demoOpened));
    await p.click('#saveKeys');
    assert.match(await p.textContent('#message'), /剪贴板/);
    assert.deepEqual(await p.evaluate(() => window.asked), [{ provider: 'qwen', paste: true }]);
    assert.deepEqual(await p.locator('#quickProvider option').allTextContents(), [
      '阿里云百炼（通义千问）（推荐）',
      'OpenAI（推荐）',
      'xAI Grok',
      'Groq',
    ]);
    assert.match(await p.textContent('#quickHint'), /说完一句出一句.*推荐 OpenAI/);
    assert.equal(await p.isVisible('#dKey'), false);
    // 填到一半换服务商，密钥不能带给另一家
    await p.fill('#quickKey', 'for-qwen');
    await p.selectOption('#quickProvider', 'openai');
    assert.equal(await p.inputValue('#quickKey'), '');
    assert.match(await p.textContent('#saveKeys'), /环境变量/);
    assert.match(await p.textContent('#quickHint'), /边说边出字.*推荐阿里云百炼/);
    await p.click('#saveKeys');
    assert.deepEqual(await p.evaluate(() => window.asked.at(-1)), { provider: 'openai', paste: false });
    await p.selectOption('#quickProvider', 'groq');
    assert.equal(await p.inputValue('#quickKey'), '');
    assert.equal(await p.textContent('#saveKeys'), '粘贴并连接');
    assert.match(await p.textContent('#quickHint'), /说完一句出一句/);
    assert.equal(await p.textContent('#destination'), '音频和文字发往 Groq。');
    await p.click('#quickSite');
    assert.deepEqual(await p.evaluate(() => window.sites), ['chat:groq']);
    // 从自定义服务返回时，不能把输入中的 Groq 密钥交给默认的 xAI。
    await p.fill('#quickKey', 'wrong');
    await p.click('#openCustomSetup');
    await p.click('#change');
    assert.equal(await p.inputValue('#quickProvider'), 'groq');
    assert.equal(await p.inputValue('#quickKey'), 'wrong');
    await p.click('#saveKeys');
    assert.deepEqual(await p.evaluate(() => window.asked.at(-1)), { provider: 'groq', key: 'wrong' });
    assert.equal(await p.textContent('#message'), '测试失败');
    assert.equal(await p.inputValue('#quickProvider'), 'groq');
    await p.fill('#quickKey', 'sample');
    assert.equal(await p.textContent('#saveKeys'), '验证并保存');
    await p.click('#saveKeys');
    await p.locator('#start').waitFor();
    assert.deepEqual(await p.evaluate(() => window.asked.at(-1)), { provider: 'groq', key: 'sample' });
    assert.equal(await p.inputValue('#quickKey'), '');
    assert.equal(await p.inputValue('#dKey'), '');
    assert.equal(await p.textContent('#route'), '音频和文字发往 xAI Grok。');
    // 主动取消后不保留未提交的密钥和选择。
    await p.click('#manage');
    await p.click('#change');
    await p.selectOption('#quickProvider', 'groq');
    await p.fill('#quickKey', 'cancelled');
    await p.click('#cancel');
    await p.click('#manage');
    await p.click('#change');
    assert.equal(await p.inputValue('#quickProvider'), 'xai');
    assert.equal(await p.inputValue('#quickKey'), '');
    await p.click('#cancel');
    await p.fill('#terms', 'Oceano, Blue Bay');
    await p.click('#saveTerms');
    await p.fill('#profileName', '青湾');
    await p.click('#book button[value=save]');
    await p.waitForFunction(() => document.querySelector('#customer').value === '青湾');
    await p.selectOption('#customer', '');
    assert.equal(await p.inputValue('#terms'), '');
    await p.selectOption('#customer', '青湾');
    assert.equal(await p.inputValue('#terms'), 'Oceano, Blue Bay');
    p.once('dialog', (d) => d.accept());
    await p.click('#removeTerms');
    await p.locator('#removeTerms').waitFor({ state: 'hidden' });
    assert.equal(await p.inputValue('#terms'), '');
    await p.check('#mic');
    await p.click('#start');
    await p.waitForTimeout(700);
    console.log(
      'message',
      await p.textContent('#message'),
      'pcm',
      await p.evaluate(() => window.samples),
    );
    await p.waitForFunction(() => window.samples > 0);
    await p.setViewportSize({ width: 720, height: 215 });
    await p.evaluate(() => {
      emit('state', '云端转写');
      emit('line', { text: 'We agree.', zh: '我们同意。', sec: 11 });
      emit('line', {
        text: 'Could we meet at 10 on Friday?',
        zh: '周五 10 点开会可以吗？',
        sec: 14,
      });
    });
    await p.click('#shareHide');
    assert.equal(await p.textContent('#shareHide'), '已隐藏');
    await p.click('#shareHide');
    assert.equal(await p.textContent('#shareHide'), '防共享');
    await p.click('#history');
    assert.equal(await p.locator('#log div').count(), 2);

    // 麦克风拔掉：录音照走，提示重连，插回去接上并记下空档
    await p.evaluate(() => {
      window.micGone = true;
      window.unplug();
    });
    assert.match(await p.textContent('#state'), /麦克风断开/);
    const before = await p.evaluate(() => window.samples);
    await p.waitForFunction(() => window.micOpens >= 3);
    assert.ok((await p.evaluate(() => window.samples)) > before);
    assert.match(await p.textContent('#state'), /麦克风断开/);
    await p.evaluate(() => {
      window.micGone = false;
      navigator.mediaDevices.dispatchEvent(new Event('devicechange'));
    });
    await p.waitForFunction(() => window.gaps?.length === 1);
    assert.match(await p.textContent('#state'), /麦克风已重新接上/);
    // 第二次断开后没接回来就结束，也要记下来
    await p.evaluate(() => {
      window.micGone = true;
      window.unplug();
    });
    await p.waitForTimeout(300);
    await p.click('#end');
    await p.locator('#start').waitFor();
    const gaps = await p.evaluate(() => window.gaps);
    assert.equal(gaps.length, 2);
    for (const g of gaps) assert.ok(g.track === '麦克风' && g.start >= 0 && g.end > g.start, JSON.stringify(g));
    const opens = await p.evaluate(() => window.micOpens);
    await p.waitForTimeout(1200);
    assert.equal(await p.evaluate(() => window.micOpens), opens, '结束后不能再去开麦克风');
    assert.equal(await p.textContent('#route'), '音频和文字发往 xAI Grok。');
    console.log('PASS renderer with synthetic streams, audio worklet, history, stop');

    // Phase 1 UI: 多服务商设置、四语切换、悬浮窗抽屉（实时纪要 / 笔记 / 帮手 / 字幕校准）
    const p2 = await b.newPage({ viewport: { width: 660, height: 720 } });
    p2.on('pageerror', (e) => {
      throw e;
    });
    await p2.addInitScript(({ tables, labels, routes }) => {
      let uiLang = 'zh-Hans';
      const savedKeys = ['hearlate-openai', 'hearlate-gemini'];
      const cfg = {
        ui_language: 'zh-Hans',
        language: 'en',
        target_language: 'zh-Hans',
        live_asr: 'openai',
        final_asr: 'openai',
        chat_provider: 'gemini',
        live_minutes: true,
        caption_calibration: true,
        ai_term_correction: true,
        caption_size: 22,
        caption_opacity: 90,
        caption_original: true,
        caption_highlight: true,
        exports: ['docx', 'srt', 'md'],
        replacements: {},
      };
      const notes = [];
      window.meeting = {
        send: () => {},
        events: (f) => (window.emit = f),
        cmd: async (cmd, opt) => {
          if (cmd === 'state') {
            return {
              active: true,
              routeText: routes[uiLang],
              config: { ...cfg, ui_language: uiLang },
              savedKeys,
              i18n: {
                lang: uiLang,
                isZh: uiLang === 'zh-Hans',
                table: tables[uiLang] || {},
              },
              catalog: {
                speech: {
                  xai: { name: 'xAI Grok', key_service: 'hearlate-xai', key_url: 'https://console.x.ai' },
                  openai: { name: 'OpenAI', key_service: 'hearlate-openai', key_url: 'https://platform.openai.com' },
                },
                chat: {
                  gemini: { name: 'Google Gemini', key_service: 'hearlate-gemini', key_url: 'https://aistudio.google.com' },
                  ollama: { name: 'Ollama（本机）', key_service: 'hearlate-ollama', key_optional: true },
                },
                languages: [
                  { code: 'zh', name: '中文', label: labels[uiLang].zh },
                  { code: 'en', name: '英语', label: labels[uiLang].en },
                  { code: 'pt', name: '葡萄牙语', label: labels[uiLang].pt },
                ],
              },
              list: [{ id: '20261229-140000-abcdef12', name: '报价沟通', done: true }],
            };
          }
          if (cmd === 'profiles') return { profiles: [] };
          if (cmd === 'saveConfig') {
            Object.assign(cfg, opt);
            if (opt.ui_language) uiLang = opt.ui_language;
            return { ok: true, config: cfg };
          }
          if (cmd === 'testChat') return { ok: true, sample: 'See you on Friday. → 周五见。' };
          if (cmd === 'export') return { ok: true, name: '会议纪要.docx' };
          if (cmd === 'begin') return { ok: true, config: cfg };
          if (cmd === 'addNote') {
            const n = { sec: opt.sec || 5, text: opt.text || '', mark: !!opt.mark };
            notes.push(n);
            return { ok: true, note: n, notes };
          }
          if (cmd === 'assist') return { ok: true, reply: '正在确认 48,500 美元报价。' };
          if (cmd === 'end') return { ok: true };
          return { ok: true };
        },
      };
      window.stream = () => {
        const ctx = new AudioContext();
        const src = ctx.createOscillator();
        const dest = ctx.createMediaStreamDestination();
        src.connect(dest);
        src.start();
        return dest.stream;
      };
      navigator.mediaDevices.getDisplayMedia = window.stream;
      navigator.mediaDevices.getUserMedia = window.stream;
    }, {
      tables: perLang((lang) => loadTable(lang)),
      labels: perLang((lang) => Object.fromEntries(['zh', 'en', 'pt'].map((x) => [x, createI18n(lang).languageName(x)]))),
      routes: perLang((lang) => createI18n(lang).t('声音发往 {0}，文字发往 {1}。', 'OpenAI', 'Google Gemini')),
    });
    await p2.goto(pathToFileURL(path.join(__dirname, '../index.html')).href);
    p2.setDefaultTimeout(3500);
    await p2.locator('#start').waitFor();
    assert.equal(await p2.textContent('#route'), '声音发往 OpenAI，文字发往 Google Gemini。');

    // 打开设置、切换标签页、测试翻译服务
    await p2.click('#manage');
    await p2.locator('#saveSettingsBtn').waitFor();
    await p2.click('#testChatBtn');
    assert.match(await p2.textContent('#chatKeyStatus'), /周五见/);
    await p2.click('[data-stab="captions"]');
    assert.equal(await p2.isChecked('#cfgLiveMinutes'), true);
    await p2.click('[data-stab="words"]');
    await p2.fill('#repWrong', 'Hearlote');
    await p2.fill('#repRight', 'Hearlate');
    await p2.click('#addReplacement');
    assert.match(await p2.textContent('#replacementsList'), /Hearlote → Hearlate/);
    await p2.click('#saveSettingsBtn');
    await p2.locator('#start').waitFor();

    // 三种语言都不能剩下中文，切回中文要还原，最后停在英文
    const leftovers = () =>
      p2.evaluate(() => {
        const cjk = /[\u4e00-\u9fff]/;
        const found = [];
        const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
        while (walker.nextNode()) {
          const { data, parentElement: el } = walker.currentNode;
          if (!cjk.test(data) || el.closest('script, #meetings, #libResults, #uiLangQuick, #cfgUiLang')) continue;
          found.push(data.trim());
        }
        for (const el of document.querySelectorAll('[placeholder], [title], [aria-label]'))
          for (const attr of ['placeholder', 'title', 'aria-label'])
            if (!el.closest('#meetings, #libResults') && cjk.test(el.getAttribute(attr) || '')) found.push(el.getAttribute(attr));
        return found;
      });
    const title = () => p2.textContent('#setup h1');
    for (const lang of [...LANGS, 'zh-Hans', 'en']) {
      await p2.selectOption('#uiLangQuick', lang);
      const want = lang === 'zh-Hans' ? '新会议' : loadTable(lang)['新会议'];
      await p2.waitForFunction((x) => document.querySelector('#setup h1').textContent === x, want);
      assert.equal(await title(), want);
      if (lang !== 'zh-Hans') assert.deepEqual(await leftovers(), [], lang);
    }

    // 开会并验证抽屉：字幕校准、实时纪要、笔记、帮手
    await p2.click('#start');
    await p2.locator('#overlay').waitFor();
    await p2.click('#history');
    await p2.evaluate(() => {
      emit('line', { i: 0, text: 'Hearlote costs $500.', zh: 'Hearlote 报价 500 美元。', sec: 10 });
      emit('calibrated', { i: 0, text: 'Hearlate costs $500.', zh: 'Hearlate 报价 500 美元。', sec: 10 });
      emit('liveMinutes', {
        summary: '确认 Hearlate 报价 500 美元。',
        topics: [{ title: '报价', time: '00:10', status: 'ongoing', points: ['500 美元'] }],
        decisions: [{ text: '按 500 美元成交', time: '00:10' }],
        todos: [{ text: '发合同', owner: 'Elena', due: '周五', time: '00:10' }],
      });
    });
    assert.match(await p2.textContent('#log'), /Hearlate 报价 500 美元/);
    assert.ok((await p2.textContent('#log')).includes(loadTable('en')['已校准']));

    await p2.click('[data-dtab="minutes"]');
    assert.match(await p2.textContent('#liveMinutesBody'), /确认 Hearlate 报价 500 美元/);

    await p2.click('[data-dtab="notes"]');
    await p2.fill('#noteInput', '确认运费条款');
    await p2.click('#addNoteBtn');
    assert.match(await p2.textContent('#notesList'), /确认运费条款/);

    await p2.click('[data-dtab="assist"]');
    await p2.click('#assistRecap');
    assert.match(await p2.textContent('#assistOutput'), /48,500/);

    await p2.click('#end');
    await p2.locator('#start').waitFor();
    console.log('PASS Phase 1 UI: multi-provider settings, 4-lang i18n, calibration badge, live minutes, notes, assist');

    // Phase 2 UI: 顶部导航（会议库 / 待办 / 发到群里设置 / 新版横幅 / 会议详情与草稿）
    const p3 = await b.newPage({ viewport: { width: 740, height: 740 } });
    p3.on('pageerror', (e) => {
      throw e;
    });
    await p3.addInitScript(() => {
      let todoDone = false;
      const pushTargets = [
        { id: 'feishu', name: '飞书', hasSecret: true, ready: false },
        { id: 'dingtalk', name: '钉钉', hasSecret: true, ready: false },
        { id: 'wecom', name: '企业微信', hasSecret: false, ready: false },
        { id: 'slack', name: 'Slack', hasSecret: false, ready: false },
        { id: 'webhook', name: '自定义地址', hasSecret: false, ready: false },
      ];
      window.meeting = {
        send: () => {},
        events: () => {},
        cmd: async (cmd, opt) => {
          if (cmd === 'state') {
            return {
              active: true,
              version: '1.0.8',
              updateNotice: '1.0.9',
              routeText: '音频和文字发往 xAI。',
              config: { ui_language: 'zh-Hans', summary_template: 'general', auto_title: true, check_updates: true },
              savedKeys: ['hearlate-xai'],
              pushTargets,
              templates: [
                { id: 'general', name: '通用会议', description: '讨论和待办' },
                { id: 'sales', name: '客户沟通', description: '报价和下一步' },
              ],
              list: [{ id: '20261229-140000-abcdef12', name: '青湾报价会', done: true }],
            };
          }
          if (cmd === 'profiles') return { profiles: [] };
          if (cmd === 'storageList') return { ok: true, bytes: 2 * 1024 * 1024, meetings: [{ id: '20261229-140000-abcdef12' }] };
          if (cmd === 'meetingShow') {
            return {
              ok: true,
              meeting: {
                id: '20261229-140000-abcdef12',
                name: '青湾报价会',
                date: '2026-12-29',
                duration: 65,
                template: 'general',
                talk: [{ name: 'Elena', seconds: 45, percent: 69 }],
                chapters: [{ start: 5, time: '00:00:05', title: '运费确认' }],
                summary: '## 结论\n- 48,500 美元 [00:00:05]\n## 待办\n- [ ] 发合同',
                rows: [{ s: 5, end: 10, who: 'Elena', text: 'Price is $48,500.', zh: '报价 48,500 美元。' }],
              },
            };
          }
          if (['meetingRename', 'meetingCorrect', 'meetingRetranslate', 'meetingRetranscribe'].includes(cmd)) {
            (window.asked ||= []).push([cmd, opt]);
            return { error: '测试' };
          }
          if (cmd === 'meetingAskAll') return { ok: true, answer: '总价为 48,500 美元 [1]。' };
          if (cmd === 'meetingDraft') {
            return { ok: true, draft: { subject: 'Follow-up', body: 'Hi ___, confirming $48,500.', meaning: '确认 48,500 美元', check: ['999'] } };
          }
          if (cmd === 'todosList') {
            return {
              ok: true,
              todos: [{ meetingId: '20261229-140000-abcdef12', meetingName: '青湾报价会', id: 't1', text: '发合同', done: todoDone, time: 5 }],
            };
          }
          if (cmd === 'todosToggle') {
            todoDone = !!opt.done;
            return { ok: true };
          }
          if (cmd === 'pushSave') {
            pushTargets[0].ready = true;
            return { ok: true, targets: pushTargets };
          }
          if (cmd === 'updateSkip') return { ok: true };
          return { ok: true };
        },
      };
    });
    await p3.goto(pathToFileURL(path.join(__dirname, '../index.html')).href);
    p3.setDefaultTimeout(3500);
    await p3.locator('#updateBanner').waitFor();
    assert.match(await p3.textContent('#updateText'), /1\.0\.9/);
    await p3.click('#updateSkipBtn');
    await p3.locator('#updateBanner').waitFor({ state: 'hidden' });

    // 会议库 + 跨会提问 + 会议详情 + 草稿核对提醒
    await p3.click('.nav-btn[data-view="library"]');
    await p3.click('#crossAskToggle');
    await p3.fill('#crossInput', '报价多少');
    await p3.click('#askAllBtn');
    assert.match(await p3.textContent('#crossOutput'), /48,500/);
    await p3.click('#libResults button');
    await p3.locator('#meetingDetail').waitFor();
    assert.match(await p3.textContent('#detailChapters'), /运费确认/);
    await p3.click('.mtab[data-mtab="draft"]');
    await p3.click('#draftRunBtn');
    assert.match(await p3.textContent('#draftWarn'), /999/);
    assert.match(await p3.textContent('#draftOut'), /Follow-up/);

    // 要填内容的四个按钮。Electron 里 prompt() 会报错，这里也禁掉
    await p3.evaluate(() => (window.prompt = () => { throw Error('prompt() is not supported.'); }));
    p3.on('dialog', (d) => d.accept());
    const answer = async (value) => {
      await p3.locator('#askDlg').waitFor();
      if (await p3.isVisible('#askInput')) await p3.fill('#askInput', value);
      else await p3.selectOption('#askSelect', value);
      await p3.click('#askDlg button[value=ok]');
    };
    await p3.click('#detailRenameBtn');
    await p3.click('#askDlg button[value=cancel]');
    await p3.click('#detailRenameBtn');
    await answer('新名字');
    await p3.click('#correctWordBtn');
    await answer('Hearlote');
    await answer('Hearlate');
    await p3.click('#retranslateBtn');
    await answer('zh-Hans');
    await p3.click('#retranscribeBtn');
    await answer('');
    await p3.waitForFunction(() => window.asked?.length === 4);
    const id = '20261229-140000-abcdef12';
    assert.deepEqual(await p3.evaluate(() => window.asked), [
      ['meetingRename', { id, name: '新名字' }],
      ['meetingCorrect', { id, wrong: 'Hearlote', right: 'Hearlate', remember: true }],
      ['meetingRetranslate', { id, target: 'zh-Hans' }],
      ['meetingRetranscribe', { id, language: '' }],
    ]);

    // 全局待办勾选
    await p3.click('.nav-btn[data-view="todos"]');
    assert.match(await p3.textContent('#todosList'), /发合同/);
    await p3.click('#todosList input[type="checkbox"]');

    // 发到群里设置 + 通用页录音空间统计
    await p3.click('.nav-btn[data-view="settings"]');
    await p3.click('.tab[data-stab="push"]');
    await p3.fill('#pushUrlInput', 'https://open.feishu.cn/open-apis/bot/v2/hook/demo');
    await p3.click('#savePushBtn');
    assert.match(await p3.textContent('#pushBadges'), /飞书 ✓/);
    await p3.click('.tab[data-stab="general"]');
    assert.match(await p3.textContent('#storageSummary'), /2\.0 MB/);
    console.log('PASS Phase 2 UI: update banner, library, cross-Q&A, detail, draft check, global todos, push config, storage');
  } finally {
    await b.close();
  }
})().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
