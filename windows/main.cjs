'use strict';
const {
  app,
  BrowserWindow,
  ipcMain,
  desktopCapturer,
  session,
  shell,
  safeStorage,
  clipboard,
  powerSaveBlocker,
  globalShortcut,
  dialog,
} = require('electron');
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { pathToFileURL } = require('node:url');
const pkg = require('./package.json');
const engine = require('./engine.cjs');
const {
  loadCatalog,
  createConfigStore,
  migrateLegacyChat,
  RECOMMENDED_STANDARD,
  standardProviders,
  standardPatch,
  standardProvider,
} = require('./config.cjs');
const { createI18n } = require('./i18n.cjs');
const {
  getSpeechEndpoint,
  getChatEndpoint,
  isServiceReady,
  listModels,
  testChatProvider,
} = require('./providers.cjs');
const { testSpeechProvider } = require('./speech.cjs');
const library = require('./library.cjs');
const todosMod = require('./todos.cjs');
const pushMod = require('./push.cjs');
const updatesMod = require('./updates.cjs');

app.setName('Hearlate');
app.setPath(
  'userData',
  process.env.MEETING_HOME
    ? path.resolve(process.env.MEETING_HOME)
    : path.join(app.getPath('appData'), 'Hearlate'),
);

const root = process.env.MEETING_OUTPUT_DIR
  ? path.resolve(process.env.MEETING_OUTPUT_DIR)
  : path.join(app.getPath('documents'), 'Hearlate');
const vault = path.join(app.getPath('userData'), 'keys.bin');
const configFile = path.join(app.getPath('userData'), 'config.json');
const entry = path.join(__dirname, 'index.html');

const catalog = loadCatalog();
const configStore = createConfigStore(configFile);
const { createStore, looksLikeKey } = require('./credentials.cjs');
const keysStore = createStore(vault, safeStorage);

const KEY_SITES = {};
for (const [id, info] of Object.entries(catalog.speech)) {
  if (info.key_url) KEY_SITES['speech:' + id] = info.key_url;
}
for (const [id, info] of Object.entries(catalog.chat)) {
  if (info.key_url) KEY_SITES['chat:' + id] = info.key_url;
}

let win;
let live;
let writer;
let folder;
let busy = false;
let shareHidden = false;
let blocker;
let updateState = { status: 'idle', version: pkg.version, available: null };
let updateTimer = null;

// 后台各处用中文写提示，发到界面前在这里统一换成界面语言。
const uiMessage = (text) => createI18n(getEffectiveConfig().ui_language).message(text);
const SPOKEN = new Set(['progress', 'state', 'warn', 'abort']);
const emit = (kind, payload) => {
  if (!win || win.isDestroyed()) return;
  win.webContents.send('notice', kind, SPOKEN.has(kind) ? uiMessage(payload) : payload);
};
function localizeReply(reply) {
  if (!reply || typeof reply !== 'object') return reply;
  const out = { ...reply };
  if (typeof out.error === 'string') out.error = uiMessage(out.error);
  if (Array.isArray(out.warnings)) out.warnings = out.warnings.map(uiMessage);
  if (Array.isArray(out.results)) {
    out.results = out.results.map((x) => (typeof x?.error === 'string' ? { ...x, error: uiMessage(x.error) } : x));
  }
  return out;
}
const trusted = (e) =>
  e.sender === win.webContents &&
  e.senderFrame === win.webContents.mainFrame &&
  e.senderFrame.url === pathToFileURL(entry).href;

function list() {
  if (!fs.existsSync(root)) return [];
  return fs
    .readdirSync(root, { withFileTypes: true })
    .filter(
      (x) => x.isDirectory() && !x.isSymbolicLink() && /^\d{8}-\d{6}-[a-f0-9]{8}$/.test(x.name),
    )
    .flatMap((x) => {
      const dir = path.join(root, x.name);
      try {
        const meta = JSON.parse(fs.readFileSync(path.join(dir, 'meeting.json'), 'utf8'));
        return [
          {
            id: x.name,
            name: meta.name || x.name,
            started: meta.start || '',
            done: fs.existsSync(path.join(dir, '已完成.json')),
          },
        ];
      } catch {
        return [];
      }
    })
    .reverse();
}

function locateMeetingDir(id) {
  const item = list().find((x) => x.id === id);
  if (!item) return null;
  return { item, dir: path.join(root, item.id) };
}

function getEffectiveConfig() {
  const cfg = configStore.read();
  if (!fs.existsSync(configFile)) {
    try {
      const rawKeys = keysStore.read();
      if (rawKeys && rawKeys.d && rawKeys.provider !== 'xai' && rawKeys.v !== 2) {
        return { ...cfg, chat_provider: 'deepseek' };
      }
    } catch {}
  }
  return cfg;
}

function routeDescription(cfg, i18n) {
  const speech = getSpeechEndpoint(cfg, 'live');
  const chat = getChatEndpoint(cfg, 'live');
  if (speech?.id === chat?.id) return i18n.t('音频和文字发往 {0}。', chat ? i18n.t(chat.name) : '');
  return i18n.t('声音发往 {0}，文字发往 {1}。', speech ? i18n.t(speech.name) : '', chat ? i18n.t(chat.name) : '');
}

// 一把密钥快速连接。候选密钥先测识别、翻译和纪要，全部通过才保存并切换服务。
async function connectStandard(id, { key = '', paste = false } = {}) {
  if (!standardProviders().includes(id)) return { error: '这家服务不支持快速连接' };
  const { name, env, key_service: service } = catalog.chat[id];
  let secret = String(key).trim();
  if (paste && !process.env[env]?.trim()) {
    secret = looksLikeKey(clipboard.readText(), id);
    if (!secret) return { error: `剪贴板中没有可识别的 ${name} 密钥，请手动粘贴。` };
  }
  if (secret && env && process.env[env]) {
    return { error: `正在使用环境变量 ${env}，请先移除它再更换密钥` };
  }
  // 没填新密钥就用现有的，只测不重存
  const fresh = !!secret;
  secret ||= keysStore.getKey(service, env);
  const patch = standardPatch(id);
  const cfg = { ...getEffectiveConfig(), ...patch };
  const verify = (candidate) =>
    engine.checkKeys({ v: 2, providers: { [service]: candidate } }, undefined, cfg);
  return keysStore.connectProvider(service, secret, verify, {
    save: fresh,
    saveConfig: (publishKeys) => configStore.save(patch, publishKeys),
  });
}

function state() {
  const cfg = getEffectiveConfig();
  const i18n = createI18n(cfg.ui_language);
  let legacy = false;
  try {
    const rawKeys = keysStore.read();
    legacy = !!(rawKeys && rawKeys.d && rawKeys.v !== 2);
  } catch {}
  const active = isServiceReady(cfg, keysStore);
  const noticeVersion =
    cfg.check_updates &&
    updateState.status === 'available' &&
    updateState.available &&
    updateState.available !== cfg.skipped_update
      ? updateState.available
      : null;
  return {
    active,
    legacy,
    version: pkg.version,
    updateNotice: noticeVersion,
    updateState,
    quick: {
      current: standardProvider(cfg),
      providers: standardProviders().map((id) => ({
        id,
        name: catalog.chat[id].name,
        service: catalog.chat[id].key_service,
        hasEnvKey: !!process.env[catalog.chat[id].env]?.trim(),
        stream: !!catalog.speech[id].stream,
        recommended: RECOMMENDED_STANDARD.includes(id),
      })),
    },
    routeText: routeDescription(cfg, i18n),
    config: cfg,
    savedKeys: keysStore.listSaved(),
    pushTargets: pushMod.readyTargets(keysStore),
    templates: library.listTemplates(),
    i18n: i18n.exportStrings(),
    catalog: {
      speech: catalog.speech,
      chat: catalog.chat,
      languages: catalog.languages.map((l) => ({ ...l, label: i18n.languageName(l.code) })),
    },
    list: list(),
  };
}

function registerHotkeys(cfg) {
  try {
    globalShortcut.unregisterAll();
  } catch {}
  const errors = [];
  if (cfg.record_hotkey) {
    try {
      const ok = globalShortcut.register(cfg.record_hotkey, () => emit('hotkey', 'record'));
      if (!ok) errors.push(`快捷键 ${cfg.record_hotkey} 被占用`);
    } catch {
      errors.push(`快捷键 ${cfg.record_hotkey} 格式无效`);
    }
  }
  if (cfg.mark_hotkey && cfg.mark_hotkey !== cfg.record_hotkey) {
    try {
      const ok = globalShortcut.register(cfg.mark_hotkey, () => emit('hotkey', 'mark'));
      if (!ok) errors.push(`快捷键 ${cfg.mark_hotkey} 被占用`);
    } catch {
      errors.push(`快捷键 ${cfg.mark_hotkey} 格式无效`);
    }
  }
  return errors;
}

async function runUpdateCheck(manual = false) {
  const cfg = getEffectiveConfig();
  if (!manual && !cfg.check_updates) return updateState;
  try {
    const res = await updatesMod.checkForUpdate(pkg.version);
    updateState = {
      status: res.status,
      version: pkg.version,
      available: res.status === 'available' ? res.version : null,
    };
  } catch {
    if (manual) updateState = { status: 'failed', version: pkg.version, available: null };
  }
  if (
    cfg.check_updates &&
    updateState.status === 'available' &&
    updateState.available !== cfg.skipped_update
  ) {
    emit('update', updateState.available);
  }
  return updateState;
}

function scheduleUpdateChecks() {
  clearInterval(updateTimer);
  const cfg = getEffectiveConfig();
  if (!cfg.check_updates || process.env.MEETING_HOME) return;
  runUpdateCheck(false);
  updateTimer = setInterval(() => runUpdateCheck(false), 24 * 3600 * 1000);
}

function stopRecording() {
  live?.close();
  live = null;
  if (blocker != null) {
    powerSaveBlocker.stop(blocker);
    blocker = null;
  }
  const last = writer;
  writer = null;
  last?.close();
}

async function finish(dir) {
  busy = true;
  try {
    const cfg = getEffectiveConfig();
    const count = await engine.organize(dir, keysStore, (p) => emit('progress', p), null, null, {
      config: cfg,
    });
    // 如果没填会议名且开启了自动起名，按纪要生成一个标题
    try {
      const metaFile = path.join(dir, 'meeting.json');
      const meta = JSON.parse(fs.readFileSync(metaFile, 'utf8'));
      const sumFile = path.join(dir, '会议纪要.txt');
      if (
        cfg.auto_title &&
        (!meta.name || meta.name === '未命名会议') &&
        fs.existsSync(sumFile)
      ) {
        const sum = fs.readFileSync(sumFile, 'utf8').replace(/^\uFEFF/, '');
        const title = await library.autoTitle(sum, keysStore, cfg);
        if (title) library.renameMeeting(dir, { name: title }, cfg);
      } else {
        library.syncToNotesDir(dir, cfg);
      }
    } catch {}
    return { count };
  } catch (e) {
    const msg = /^(转写服务|翻译服务|未录到|没有识别|录音读取|译文缺行|返回内容|请先配置|请先填写|请先为)/.test(
      e.message,
    )
      ? e.message
      : '服务异常或文件写入失败';
    return { error: msg + '。录音保留在本机，可在记录列表重试。' };
  } finally {
    busy = false;
  }
}

function fit(mode) {
  const size = {
    normal: [760, 225],
    compact: [760, 134],
    history: [760, 580],
    home: [740, 740],
  }[mode];
  if (!size || !win || win.isDestroyed()) return;
  const { screen } = require('electron');
  const area = screen.getDisplayMatching(win.getBounds()).workArea;
  const w = Math.min(area.width, size[0]);
  const h = Math.min(area.height - 12, size[1]);
  const old = win.getBounds();
  const x = mode === 'home' ? area.x + Math.round((area.width - w) / 2) : old.x;
  const y = mode === 'home' ? area.y + Math.round((area.height - h) / 2) : old.y + old.height - h;
  win.setAlwaysOnTop(mode !== 'home', 'floating');
  win.setBounds({
    width: w,
    height: h,
    x: Math.min(area.x + area.width - w, Math.max(area.x, x)),
    y: Math.min(area.y + area.height - h, Math.max(area.y, y)),
  });
}

const reviewData = require('./review-data.cjs');
const profilesFile = path.join(app.getPath('userData'), 'customers.json');
const reviewURL = path.join(__dirname, 'review', 'index.html');
let reader;
let readerIsDemo;

function reviewWindow(demo) {
  if (reader && !reader.isDestroyed()) reader.destroy();
  const view = new BrowserWindow({
    parent: win,
    width: 1020,
    height: 760,
    minWidth: 550,
    minHeight: 440,
    autoHideMenuBar: true,
    webPreferences: {
      sandbox: true,
      contextIsolation: true,
      nodeIntegration: false,
      devTools: false,
      ...(demo ? {} : { preload: path.join(__dirname, 'review-preload.cjs') }),
    },
  });
  view.setContentProtection(shareHidden);
  reader = view;
  readerIsDemo = demo;
  view.on('closed', () => {
    if (reader === view) reader = undefined;
  });
  view.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
  view.webContents.on('will-navigate', (e) => e.preventDefault());
  const lang = createI18n(getEffectiveConfig().ui_language).lang;
  view.loadFile(reviewURL, { query: { lang } });
}

function bind() {
  ipcMain.handle('review', (e, message) => {
    if (
      readerIsDemo ||
      !reader ||
      reader.isDestroyed() ||
      e.sender !== reader.webContents ||
      e.senderFrame !== reader.webContents.mainFrame ||
      e.senderFrame.url.split('?')[0] !== pathToFileURL(reviewURL).href
    ) {
      throw Error('无效窗口');
    }
    return reviewData.read(root, list, message);
  });

  ipcMain.handle('cmd', async (e, cmd, opt = {}) => {
    if (!trusted(e)) return;
    return localizeReply(await run(cmd, opt));
  });

  async function run(cmd, opt) {
    try {
      if (cmd === 'min') {
        win.minimize();
        return;
      }
      if (cmd === 'close') {
        if (!writer && !busy) win.close();
        return;
      }
      if (cmd === 'size') {
        fit(opt);
        return;
      }
      if (cmd === 'shareHide') {
        shareHidden = !!opt;
        win.setContentProtection(shareHidden);
        if (reader && !reader.isDestroyed()) reader.setContentProtection(shareHidden);
        configStore.save({ hide_from_share: shareHidden });
        return { hidden: shareHidden };
      }
      if (cmd === 'copy') {
        clipboard.writeText(String(opt || ''));
        return { ok: true };
      }
      if (cmd === 'state') return state();
      if (cmd === 'site') {
        if (Object.hasOwn(KEY_SITES, opt)) await shell.openExternal(KEY_SITES[opt]);
        return;
      }
      if (cmd === 'updateCheck') {
        return { ok: true, state: await runUpdateCheck(opt?.manual !== false) };
      }
      if (cmd === 'updateSkip') {
        configStore.save({ skipped_update: String(opt || '') });
        return { ok: true };
      }
      if (cmd === 'updateOpenPage') {
        await shell.openExternal(updatesMod.RELEASE_PAGE);
        return { ok: true };
      }

      // 进行中会议命令
      if (cmd === 'end' && writer) {
        stopRecording();
        return finish(folder);
      }
      if (cmd === 'switchLang' && live) {
        live.setLanguage(String(opt || 'auto'));
        return { ok: true };
      }
      if (cmd === 'addNote' && live) {
        const note = live.addNote({
          text: opt?.text || '',
          mark: !!opt?.mark,
          sec: opt?.sec ?? writer?.seconds ?? 0,
        });
        return note ? { ok: true, note, notes: live.getNotes() } : { error: '请输入笔记内容' };
      }
      if (cmd === 'recordGap' && live) {
        live.recordGap(opt || {});
        return { ok: true };
      }
      if (cmd === 'liveMinutesRefresh' && live) {
        try {
          const data = await live.refreshLiveMinutes(opt?.force !== false);
          return { ok: true, data };
        } catch (err) {
          return { error: err.message || '实时纪要更新失败' };
        }
      }
      if (cmd === 'liveMinutesAuto' && live) {
        live.setLiveMinutesAuto(!!opt);
        configStore.save({ live_minutes: !!opt });
        return { ok: true };
      }
      if (cmd === 'assist' && live) {
        try {
          const reply = await live.assist(opt || {});
          return { ok: true, reply };
        } catch (err) {
          return { error: err.message || '会中帮手暂时不可用' };
        }
      }

      if (cmd === 'saveConfig') {
        const saved = configStore.save(opt || {});
        if (!saved.ok) return saved;
        const hotkeyWarnings = registerHotkeys(saved.config);
        shareHidden = !!saved.config.hide_from_share;
        win.setContentProtection(shareHidden);
        scheduleUpdateChecks();
        return { ok: true, config: saved.config, warnings: hotkeyWarnings };
      }

      // 会议库只读 & 待办（录音中也可以查）
      if (cmd === 'meetingShow') {
        const found = locateMeetingDir(typeof opt === 'string' ? opt : opt?.id);
        if (!found) return { error: '未找到会议' };
        return { ok: true, meeting: library.showMeeting(found.dir) };
      }
      if (cmd === 'meetingSearch') {
        return { ok: true, results: library.searchMeetings(root, list, opt?.query || opt) };
      }
      if (cmd === 'todosList') {
        return {
          ok: true,
          todos: todosMod.allTodos(root, list, {
            days: Number(opt?.days) || 0,
            includeDone: !!opt?.includeDone,
          }),
        };
      }
      if (cmd === 'todosToggle') {
        const found = locateMeetingDir(opt?.meetingId || opt?.id);
        if (!found) return { error: '未找到会议' };
        const cfg = getEffectiveConfig();
        const updated = todosMod.markTodos(found.dir, [opt.key], !!opt.done, () =>
          library.rewriteMeetingFiles(found.dir, cfg),
        );
        return { ok: true, todos: updated };
      }
      if (cmd === 'storageList') {
        return { ok: true, ...library.listStorage(root, list) };
      }
      if (cmd === 'pushStatus') {
        return { ok: true, targets: pushMod.readyTargets(keysStore) };
      }

      if (writer || busy) return { error: '会议进行中' };

      // 会议库编辑、AI 分析、重译/重识别、推送、导入、清理
      if (cmd === 'meetingRename') {
        const found = locateMeetingDir(opt?.id);
        if (!found) return { error: '未找到会议' };
        return {
          ok: true,
          meeting: library.renameMeeting(found.dir, opt, getEffectiveConfig()),
        };
      }
      if (cmd === 'meetingCorrect') {
        const found = locateMeetingDir(opt?.id);
        if (!found) return { error: '未找到会议' };
        return {
          ok: true,
          ...library.correctWords(found.dir, opt, getEffectiveConfig(), configStore),
        };
      }
      if (cmd === 'meetingClipboardPrompt') {
        const found = locateMeetingDir(opt?.id);
        if (!found) return { error: '未找到会议' };
        const text = library.clipboardPrompt(found.dir, getEffectiveConfig(), opt?.template || '');
        clipboard.writeText(text);
        return { ok: true };
      }
      if (cmd === 'meetingClip') {
        const found = locateMeetingDir(opt?.id);
        if (!found) return { error: '未找到会议' };
        return { ok: true, ...library.exportAudioClip(found.dir, opt) };
      }
      if (cmd === 'meetingAsk') {
        const found = locateMeetingDir(opt?.id);
        if (!found) return { error: '未找到会议' };
        busy = true;
        try {
          const answer = await library.askMeeting(
            found.dir,
            opt.question,
            keysStore,
            getEffectiveConfig(),
          );
          return { ok: true, answer };
        } finally {
          busy = false;
        }
      }
      if (cmd === 'meetingAskAll') {
        busy = true;
        try {
          return {
            ok: true,
            ...(await library.askAllMeetings(
              root,
              list,
              opt.question,
              keysStore,
              getEffectiveConfig(),
              { days: Number(opt.days) || 0 },
            )),
          };
        } finally {
          busy = false;
        }
      }
      if (cmd === 'meetingDigest') {
        busy = true;
        try {
          return {
            ok: true,
            ...(await library.digestMeetings(root, list, keysStore, getEffectiveConfig(), {
              days: Number(opt.days) || 7,
            })),
          };
        } finally {
          busy = false;
        }
      }
      if (cmd === 'meetingPrepare') {
        busy = true;
        try {
          return {
            ok: true,
            ...(await library.prepareBrief(
              root,
              list,
              opt.about,
              keysStore,
              getEffectiveConfig(),
              { days: Number(opt.days) || 0 },
            )),
          };
        } finally {
          busy = false;
        }
      }
      if (cmd === 'meetingResummarize') {
        const found = locateMeetingDir(opt?.id);
        if (!found) return { error: '未找到会议' };
        busy = true;
        try {
          return {
            ok: true,
            ...(await library.resummarize(found.dir, keysStore, getEffectiveConfig(), opt)),
          };
        } finally {
          busy = false;
        }
      }
      if (cmd === 'meetingRetranslate') {
        const found = locateMeetingDir(opt?.id);
        if (!found) return { error: '未找到会议' };
        busy = true;
        try {
          const meeting = await library.retranslate(
            found.dir,
            opt.target,
            keysStore,
            getEffectiveConfig(),
            (p) => emit('progress', p),
          );
          return { ok: true, meeting };
        } finally {
          busy = false;
        }
      }
      if (cmd === 'meetingRetranscribe') {
        const found = locateMeetingDir(opt?.id);
        if (!found) return { error: '未找到会议' };
        busy = true;
        try {
          const meeting = await library.retranscribe(
            found.dir,
            { language: opt.language || '' },
            keysStore,
            getEffectiveConfig(),
            (p) => emit('progress', p),
          );
          return { ok: true, meeting };
        } finally {
          busy = false;
        }
      }
      if (cmd === 'meetingChapters') {
        const found = locateMeetingDir(opt?.id);
        if (!found) return { error: '未找到会议' };
        busy = true;
        try {
          const chapters = await library.generateChapters(found.dir, keysStore, getEffectiveConfig());
          return { ok: true, chapters, meeting: library.showMeeting(found.dir) };
        } finally {
          busy = false;
        }
      }
      if (cmd === 'meetingGuessSpeakers') {
        const found = locateMeetingDir(opt?.id);
        if (!found) return { error: '未找到会议' };
        busy = true;
        try {
          const guesses = await library.guessSpeakers(found.dir, keysStore, getEffectiveConfig());
          return { ok: true, guesses };
        } finally {
          busy = false;
        }
      }
      if (cmd === 'meetingSuggestTerms') {
        const found = locateMeetingDir(opt?.id);
        if (!found) return { error: '未找到会议' };
        busy = true;
        try {
          const existing = reviewData.profiles(profilesFile).map((p) => p.terms || '');
          const terms = await library.suggestTerms(
            found.dir,
            keysStore,
            getEffectiveConfig(),
            existing,
          );
          return { ok: true, terms };
        } finally {
          busy = false;
        }
      }
      if (cmd === 'meetingDraft') {
        const found = locateMeetingDir(opt?.id);
        if (!found) return { error: '未找到会议' };
        busy = true;
        try {
          const draft = await library.draftFollowUp(found.dir, keysStore, getEffectiveConfig(), opt);
          return { ok: true, draft };
        } finally {
          busy = false;
        }
      }

      // 群机器人推送配置与发送
      if (cmd === 'pushSave') {
        const target = String(opt?.target || '');
        const url = pushMod.validateAddress(target, opt?.url);
        const r1 = keysStore.setKey(pushMod.serviceName(target, false), url);
        if (r1.error) return r1;
        if (opt?.secret) {
          const r2 = keysStore.setKey(pushMod.serviceName(target, true), String(opt.secret).trim());
          if (r2.error) return r2;
        }
        return { ok: true, targets: pushMod.readyTargets(keysStore) };
      }
      if (cmd === 'pushDelete') {
        const target = String(opt?.target || '');
        keysStore.deleteKey(pushMod.serviceName(target, false));
        keysStore.deleteKey(pushMod.serviceName(target, true));
        return { ok: true, targets: pushMod.readyTargets(keysStore) };
      }
      if (cmd === 'pushSend') {
        const found = locateMeetingDir(opt?.id);
        if (!found) return { error: '未找到会议' };
        busy = true;
        try {
          const sent = await pushMod.sendToTarget(
            library.showMeeting(found.dir),
            String(opt?.target || ''),
            keysStore,
            { t: createI18n(getEffectiveConfig().ui_language).t },
          );
          return { ok: true, sent };
        } finally {
          busy = false;
        }
      }

      // 导入已有录音 / 视频、选择笔记同步目录、清理旧录音
      if (cmd === 'pickNotesDir') {
        const res = await dialog.showOpenDialog(win, {
          properties: ['openDirectory', 'createDirectory'],
        });
        if (res.canceled || !res.filePaths?.length) return { canceled: true };
        const dir = res.filePaths[0];
        configStore.save({ notes_dir: dir });
        return { ok: true, notes_dir: dir };
      }
      if (cmd === 'importDialog') {
        const res = await dialog.showOpenDialog(win, {
          properties: ['openFile', 'multiSelections'],
          filters: [
            {
              name: 'Audio / Video',
              extensions: ['wav', 'mp3', 'm4a', 'aac', 'flac', 'ogg', 'opus', 'mp4', 'mov', 'mkv', 'webm'],
            },
          ],
        });
        if (res.canceled || !res.filePaths?.length) return { canceled: true };
        busy = true;
        const cfg = getEffectiveConfig();
        const results = [];
        try {
          for (let i = 0; i < res.filePaths.length; i++) {
            const fp = res.filePaths[i];
            const prefix = res.filePaths.length > 1 ? `第 ${i + 1}/${res.filePaths.length} 个：` : '';
            try {
              const out = await library.importMediaFile(
                root,
                fp,
                { language: opt?.language || '' },
                keysStore,
                cfg,
                (p) => emit('progress', prefix + p),
              );
              results.push({ ok: true, id: out.id, name: out.meeting.name });
            } catch (err) {
              results.push({ ok: false, file: path.basename(fp), error: err.message });
            }
          }
          return { ok: true, results };
        } finally {
          busy = false;
        }
      }
      if (cmd === 'storageDrop') {
        const res = await library.dropAudio(root, list, {
          ids: opt?.ids || [],
          days: Number(opt?.days) || 0,
          trashFn: (p) => shell.trashItem(p),
        });
        return { ok: true, ...res };
      }

      if (cmd === 'open' || cmd === 'retry' || cmd === 'export') {
        const id = typeof opt === 'string' ? opt : opt?.id;
        const item = list().find((x) => x.id === id);
        if (!item && id !== 'root') return { error: '未找到记录' };
        const dir = item ? path.join(root, item.id) : root;
        if (cmd === 'open') {
          const err = await shell.openPath(dir);
          return err ? { error: '打开文件夹失败' } : {};
        }
        if (cmd === 'export') {
          if (!item || !item.done) return { error: '会议尚未整理完成' };
          const res = engine.exportMeeting(dir, opt.format || 'md', opt.mode || 'both', getEffectiveConfig());
          return { ok: true, ...res };
        }
        if (item && !item.done) return finish(dir);
        return { error: '无法重新整理' };
      }

      if (cmd === 'demo' || cmd === 'review') {
        reviewWindow(cmd === 'demo');
        return { ok: true };
      }

      if (cmd === 'profiles') {
        return { profiles: reviewData.profiles(profilesFile, opt.name ? opt : null) };
      }

      if (cmd === 'setProviderKey') {
        if (!opt?.service || !opt?.secret) return { error: '请填写有效的 API 密钥' };
        return keysStore.setKey(String(opt.service), String(opt.secret).trim());
      }
      if (cmd === 'deleteProviderKey') {
        if (!opt?.service) return { error: '服务名无效' };
        return keysStore.deleteKey(String(opt.service));
      }
      if (cmd === 'testSpeech') {
        busy = true;
        try {
          const cfg = { ...getEffectiveConfig(), ...(opt?.config || {}) };
          const endpoint = getSpeechEndpoint(cfg, 'final');
          const key = opt?.key ? String(opt.key).trim() : keysStore.getKey(endpoint?.keyService, endpoint?.env);
          return await testSpeechProvider(cfg, key);
        } finally {
          busy = false;
        }
      }
      if (cmd === 'testChat') {
        busy = true;
        try {
          const cfg = { ...getEffectiveConfig(), ...(opt?.config || {}) };
          const endpoint = getChatEndpoint(cfg, 'live');
          const key = opt?.key ? String(opt.key).trim() : keysStore.getKey(endpoint?.keyService, endpoint?.env);
          return await testChatProvider(cfg, key);
        } finally {
          busy = false;
        }
      }
      if (cmd === 'listModels') {
        const cfg = { ...getEffectiveConfig(), ...(opt?.config || {}) };
        const endpoint = getChatEndpoint(cfg, 'live');
        const key = opt?.key ? String(opt.key).trim() : keysStore.getKey(endpoint?.keyService, endpoint?.env);
        try {
          const models = await listModels(endpoint, key);
          return { ok: true, models };
        } catch (err) {
          return { error: err.message || '获取模型列表失败' };
        }
      }

      if (cmd === 'saveKeys') {
        busy = true;
        try {
          if (opt?.provider) return await connectStandard(String(opt.provider), opt);
          // 旧版的 xAI 识别加 DeepSeek 翻译，两把密钥一起换
          const patch = { ...standardPatch('xai'), chat_provider: 'deepseek' };
          return await keysStore.connect(
            { x: opt?.x, d: opt?.d },
            engine.checkKeys,
            (publishKeys) => configStore.save(patch, publishKeys),
          );
        } finally {
          busy = false;
        }
      }

      if (cmd === 'forget') return keysStore.forget();

      if (cmd === 'begin') {
        const cfg = getEffectiveConfig();
        if (!isServiceReady(cfg, keysStore)) {
          return { error: '请先在设置中配置语音识别与翻译服务的密钥和模型' };
        }
        const validLangs = new Set(['auto', ...catalog.languages.map((l) => l.code)]);
        const validTargets = new Set([
          'zh-Hans',
          'zh-Hant',
          ...catalog.languages.map((l) => l.code).filter((c) => c !== 'zh'),
        ]);
        const lang = validLangs.has(opt.lang) ? opt.lang : cfg.language;
        const targetLang = validTargets.has(opt.target_language)
          ? opt.target_language
          : cfg.target_language;
        const mode = opt.mode === 'in_person' ? 'in_person' : 'online';
        const meta = {
          name: String(opt.name || '未命名会议').slice(0, 100),
          lang,
          target_language: targetLang,
          summary_template: cfg.summary_template || 'general',
          mode,
          terms: String(opt.terms || cfg.vocabulary || '')
            .split(/[,，;；\n]/)
            .map((x) => x.trim().slice(0, 50))
            .filter(Boolean)
            .slice(0, 60),
          start: new Date().toISOString(),
          mic: !!opt.mic,
        };
        const t = new Date();
        const local = new Date(t.getTime() - t.getTimezoneOffset() * 60000)
          .toISOString()
          .slice(0, 19)
          .replace(/[-:]/g, '')
          .replace('T', '-');
        folder = path.join(root, local + '-' + crypto.randomBytes(4).toString('hex'));
        writer = engine.recorder(folder, meta);
        live = engine.live(keysStore, meta, emit, undefined, null, { config: cfg, folder });
        blocker = powerSaveBlocker.start('prevent-app-suspension');
        fit(cfg.compact ? 'compact' : 'normal');
        return { ok: true, config: cfg };
      }
    } catch (err) {
      if (cmd === 'begin') stopRecording();
      return { error: err?.message || '无法完成操作，请检查录音目录和密钥' };
    }
  }

  ipcMain.on('pcm', (e, data) => {
    if (!trusted(e) || !writer || !(data instanceof ArrayBuffer) || data.byteLength > 64000) return;
    try {
      const bytes = Buffer.from(data);
      writer.push(bytes);
      live.push(bytes);
    } catch {
      try {
        stopRecording();
      } finally {
        emit('abort', '录音中断，请检查磁盘剩余空间并从记录列表恢复。');
      }
    }
  });
}

if (!app.requestSingleInstanceLock()) {
  app.quit();
} else {
  app.on('second-instance', () => {
    win?.restore();
    win?.focus();
  });
  app.whenReady().then(() => {
    fs.mkdirSync(root, { recursive: true });
    fs.mkdirSync(app.getPath('userData'), { recursive: true });
    try {
      migrateLegacyChat(configStore, configFile, keysStore.read());
    } catch {}
    const initialCfg = getEffectiveConfig();
    shareHidden = !!initialCfg.hide_from_share;
    win = new BrowserWindow({
      width: 740,
      height: 740,
      frame: false,
      transparent: true,
      resizable: false,
      show: false,
      title: 'Hearlate',
      webPreferences: {
        preload: path.join(__dirname, 'preload.cjs'),
        sandbox: true,
        contextIsolation: true,
        nodeIntegration: false,
        backgroundThrottling: false,
        devTools: false,
      },
    });
    win.setContentProtection(shareHidden);
    win.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
    win.webContents.on('will-navigate', (e) => e.preventDefault());
    session.defaultSession.setPermissionRequestHandler((wc, p, cb) =>
      cb(wc === win.webContents && ['media', 'display-capture'].includes(p)),
    );
    session.defaultSession.setDisplayMediaRequestHandler(async (req, cb) => {
      if (req.frame !== win.webContents.mainFrame || !req.audioRequested || busy || writer)
        return cb({});
      try {
        const sources = await desktopCapturer.getSources({
          types: ['screen'],
          thumbnailSize: { width: 0, height: 0 },
        });
        cb(sources.length ? { video: sources[0], audio: 'loopback' } : {});
      } catch {
        cb({});
      }
    });
    win.on('close', (e) => {
      if (writer || busy) {
        e.preventDefault();
        win.restore();
        emit('warn', '请先结束会议或等待整理完成。');
      }
    });
    win.webContents.on('render-process-gone', () => {
      stopRecording();
      if (!busy) win.destroy();
    });
    bind();
    registerHotkeys(initialCfg);
    scheduleUpdateChecks();
    fit('home');
    win.once('ready-to-show', () => win.show());
    win.loadFile(entry);
  });
  app.on('will-quit', () => {
    clearInterval(updateTimer);
    try {
      globalShortcut.unregisterAll();
    } catch {}
  });
  app.on('window-all-closed', () => {
    if (!busy) app.quit();
  });
}
