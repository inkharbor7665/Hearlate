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
} = require('electron');
const fs = require('node:fs'),
  path = require('node:path'),
  crypto = require('node:crypto');
const { pathToFileURL } = require('node:url');
const engine = require('./engine.cjs');
app.setName('Hearlate');
app.setPath(
  'userData',
  process.env.MEETING_HOME
    ? path.resolve(process.env.MEETING_HOME)
    : path.join(app.getPath('appData'), 'Hearlate'),
);
// 界面只能传代号，打开哪个网址由这里决定
const KEY_SITES = {
  x: 'https://console.x.ai/team/default/api-keys',
  d: 'https://platform.deepseek.com/api_keys',
};
const root = process.env.MEETING_OUTPUT_DIR
  ? path.resolve(process.env.MEETING_OUTPUT_DIR)
  : path.join(app.getPath('documents'), 'Hearlate');
const vault = path.join(app.getPath('userData'), 'keys.bin');
const entry = path.join(__dirname, 'index.html');
let win,
  live,
  writer,
  folder,
  busy = false,
  shareHidden = false,
  blocker;
const emit = (kind, payload) => {
  if (win && !win.isDestroyed()) win.webContents.send('notice', kind, payload);
};
const trusted = (e) =>
  e.sender === win.webContents &&
  e.senderFrame === win.webContents.mainFrame &&
  e.senderFrame.url === pathToFileURL(entry).href;
const keysStore = require('./credentials.cjs').createStore(vault, safeStorage);
function list() {
  return fs
    .readdirSync(root, { withFileTypes: true })
    .filter(
      (x) => x.isDirectory() && !x.isSymbolicLink() && /^\d{8}-\d{6}-[a-f0-9]{8}$/.test(x.name),
    )
    .flatMap((x) => {
      const dir = path.join(root, x.name);
      try {
        const { name } = JSON.parse(fs.readFileSync(path.join(dir, 'meeting.json'), 'utf8'));
        return [{ id: x.name, name, done: fs.existsSync(path.join(dir, '已完成.json')) }];
      } catch {
        return [];
      }
    })
    .reverse();
}
function state() {
  let active = false, legacy = false;
  try {
    const keys = keysStore.read();
    active = true;
    legacy = !!keys.d;
  } catch {}
  return { active, legacy, list: list() };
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
    const count = await engine.organize(dir, keysStore.read(), (p) => emit('progress', p));
    return { count };
  } catch (e) {
    const msg = /^(转写服务|翻译服务|未录到|没有识别|录音读取|译文缺行|返回内容|请先配置)/.test(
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
  const size = { normal: [720, 215], compact: [720, 134], history: [720, 555], home: [620, 680] }[
    mode
  ];
  if (!size) return;
  const { screen } = require('electron');
  const area = screen.getDisplayMatching(win.getBounds()).workArea;
  const w = Math.min(area.width, size[0]),
    h = Math.min(area.height - 12, size[1]);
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
let reader, readerIsDemo;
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
  view.loadFile(reviewURL);
}
function bind() {
  ipcMain.handle('review', (e, message) => {
    if (
      readerIsDemo ||
      !reader ||
      reader.isDestroyed() ||
      e.sender !== reader.webContents ||
      e.senderFrame !== reader.webContents.mainFrame ||
      e.senderFrame.url !== pathToFileURL(reviewURL).href
    )
      throw Error('无效窗口');
    return reviewData.read(root, list, message);
  });
  ipcMain.handle('cmd', async (e, cmd, opt = {}) => {
    if (!trusted(e)) return;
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
        return { hidden: shareHidden };
      }
      if (cmd === 'state') return state();
      if (cmd === 'site') {
        if (Object.hasOwn(KEY_SITES, opt)) await shell.openExternal(KEY_SITES[opt]);
        return;
      }
      if (cmd === 'end' && writer) {
        stopRecording();
        return finish(folder);
      }
      if (writer || busy) return { error: '会议进行中' };
      if (cmd === 'open' || cmd === 'retry') {
        const item = list().find((x) => x.id === opt);
        if (!item && opt !== 'root') return { error: '未找到记录' };
        const dir = item ? path.join(root, item.id) : root;
        if (cmd === 'open') {
          const err = await shell.openPath(dir);
          return err ? { error: '打开文件夹失败' } : {};
        }
        if (item && !item.done) return finish(dir);
        return { error: '无法重新整理' };
      }
      if (cmd === 'demo' || cmd === 'review') {
        reviewWindow(cmd === 'demo');
        return { ok: true };
      }
      if (cmd === 'profiles')
        return { profiles: reviewData.profiles(profilesFile, opt.name ? opt : null) };
      if (cmd === 'saveKeys') {
        if (opt.paste === true) {
          const x = clipboard.readText().trim();
          if (!/^xai-[!-~]{12,2044}$/.test(x))
            return { error: '剪贴板中没有可识别的 xAI 密钥，请手动粘贴。' };
          opt = { x, provider: 'xai' };
        }
        busy = true;
        try {
          return await keysStore.connect(opt, engine.checkKeys);
        } finally {
          busy = false;
        }
      }
      if (cmd === 'forget') return keysStore.forget();
      if (cmd === 'begin') {
        const keys = keysStore.read();
        const meta = {
          name: String(opt.name || '未命名会议').slice(0, 100),
          lang: ['auto', 'pt', 'en', 'es', 'zh'].includes(opt.lang) ? opt.lang : 'auto',
          terms: String(opt.terms || '')
            .split(/[,，;；\n]/)
            .map((x) => x.trim().slice(0, 50))
            .filter(Boolean)
            .slice(0, 60),
          start: new Date().toISOString(),
          mic: !!opt.mic,
        };
        const t = new Date(),
          local = new Date(t.getTime() - t.getTimezoneOffset() * 60000)
            .toISOString()
            .slice(0, 19)
            .replace(/[-:]/g, '')
            .replace('T', '-');
        folder = path.join(root, local + '-' + crypto.randomBytes(4).toString('hex'));
        writer = engine.recorder(folder, meta);
        live = engine.live(keys, meta, emit);
        blocker = powerSaveBlocker.start('prevent-app-suspension');
        fit('normal');
        return { ok: true };
      }
    } catch {
      if (cmd === 'begin') stopRecording();
      return { error: '无法完成操作，请检查录音目录和密钥' };
    }
  });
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
if (!app.requestSingleInstanceLock()) app.quit();
else {
  app.on('second-instance', () => {
    win?.restore();
    win?.focus();
  });
  app.whenReady().then(() => {
    fs.mkdirSync(root, { recursive: true });
    fs.mkdirSync(app.getPath('userData'), { recursive: true });
    win = new BrowserWindow({
      width: 620,
      height: 680,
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
    fit('home');
    win.once('ready-to-show', () => win.show());
    win.loadFile(entry);
  });
  app.on('window-all-closed', () => {
    if (!busy) app.quit();
  });
}
