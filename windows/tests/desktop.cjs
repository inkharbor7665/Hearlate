const path = require('node:path'),
  fs = require('node:fs'),
  assert = require('node:assert/strict');
const { app, ipcMain, clipboard } = require('electron');
const { loadCatalog, standardPatch } = require('../config.cjs');

// 模拟父进程已配置 Groq。启动主进程前隔离所有服务商，包括以后加入的服务。
process.env.GROQ_API_KEY = 'fixture-inherited';
const { chat, speech } = loadCatalog();
for (const provider of [...Object.values(chat), ...Object.values(speech)]) {
  if (provider.env) delete process.env[provider.env];
}
assert.equal(process.env.GROQ_API_KEY, undefined);
const temp = fs.mkdtempSync(path.join(app.getPath('temp'), 'mt-desk-'));
process.env.MEETING_HOME = path.join(temp, 'settings');
process.env.MEETING_OUTPUT_DIR = path.join(temp, 'out');
app.commandLine.appendSwitch('disable-background-networking');
app.setPath('appData', temp);
app.setPath('documents', temp);
app.setPath('userData', temp);

// 只用虚构凭证和独立的临时文件，禁止访问系统钥匙串、剪贴板或真实验证服务。
const credentials = require('../credentials.cjs');
const { createStore } = credentials;
const fakeStorage = {
  isEncryptionAvailable: () => true,
  encryptString: (s) => Buffer.from(s),
  decryptString: (b) => b.toString(),
};
credentials.createStore = (file) => createStore(file, fakeStorage);
const checks = [];
let clipboardReads = 0;
clipboard.readText = () => {
  clipboardReads++;
  return '';
};
global.fetch = async () => { throw Error('Unexpected network request'); };
const engine = require('../engine.cjs');
engine.checkKeys = async (keys, _, cfg) => {
  checks.push({ keys, cfg });
  return { ok: true };
};

async function expectWriteFailure(op, dest, connect) {
  const original = fs[op];
  let failed = false;
  fs[op] = (...args) => {
    if (args[op === 'renameSync' ? 1 : 0] === dest) {
      failed = true;
      throw Error('Simulated locked file');
    }
    return original(...args);
  };
  try {
    assert.ok((await connect()).error);
    assert.ok(failed);
  } finally {
    fs[op] = original;
  }
}

async function testQuickConnect(cmd) {
  assert.equal(checks.length, 0, '缺少 Groq 密钥时不应调用验证服务');
  const file = path.join(process.env.MEETING_HOME, 'keys.bin');
  const config = path.join(process.env.MEETING_HOME, 'config.json');
  const service = chat.openai.key_service;
  process.env.OPENAI_API_KEY = 'fixture-env-only';
  const state = await cmd('state');
  assert.ok(state.quick.providers.find((p) => p.id === 'openai').hasEnvKey);
  assert.ok(!state.savedKeys.includes(service));
  assert.ok(!JSON.stringify(state).includes(process.env.OPENAI_API_KEY));
  assert.ok((await cmd('saveKeys', { provider: 'openai', key: 'replacement' })).error);
  assert.equal(checks.length, 0);
  assert.ok((await cmd('saveKeys', { provider: 'openai', paste: false })).ok);
  // 即使旧界面仍请求粘贴，也不能越过环境变量去读剪贴板。
  assert.ok((await cmd('saveKeys', { provider: 'openai', paste: true })).ok);
  assert.equal(checks.at(-1).keys.providers[service], process.env.OPENAI_API_KEY);
  assert.equal(clipboardReads, 0);
  assert.ok(!fs.existsSync(file));
  delete process.env.OPENAI_API_KEY;

  const vault = createStore(file, fakeStorage);
  const custom = 'https://custom.example.test/v1';
  assert.ok((await cmd('saveConfig', { ...standardPatch('openai'), chat_base_url: custom, stt_base_url: custom })).ok);
  assert.ok(vault.setKey(service, 'fixture-custom').ok);
  assert.ok(vault.setKey(chat.groq.key_service, 'fixture-other').ok);
  const oldConfig = fs.readFileSync(config);
  const oldKeys = fs.readFileSync(file);
  const connect = () => cmd('saveKeys', { provider: 'openai', key: 'fixture-official' });
  // 模拟配置写入、替换和最后密钥替换失败，磁盘上的旧组合都必须完整保留。
  for (const [op, dest] of [
    ['writeFileSync', file + '.new'],
    ['writeFileSync', config + '.tmp'],
    ['renameSync', config],
    ['renameSync', file],
  ]) {
    await expectWriteFailure(op, dest, connect);
    assert.deepEqual(fs.readFileSync(file), oldKeys);
    assert.deepEqual(fs.readFileSync(config), oldConfig);
    assert.ok(!fs.existsSync(file + '.new'));
    assert.ok(!fs.existsSync(config + '.tmp'));
    assert.ok(!fs.existsSync(config + '.rollback'));
  }
  assert.ok((await connect()).ok);
  assert.equal(vault.getKey(service), 'fixture-official');
  assert.equal(vault.getKey(chat.groq.key_service), 'fixture-other');
  const saved = (await cmd('state')).config;
  for (const field of ['chat_base_url', 'stt_base_url']) {
    assert.equal(saved[field], '');
    assert.ok(checks.every(({ cfg }) => cfg[field] === ''));
  }
  // 旧版双密钥入口也要一起切换。首次设置失败时不能留下半套配置。
  fs.unlinkSync(config);
  vault.forget();
  const legacy = () => cmd('saveKeys', { x: 'fixture-xai', d: 'fixture-deepseek' });
  await expectWriteFailure('renameSync', file, legacy);
  assert.ok(!fs.existsSync(config));
  assert.ok(!fs.existsSync(file));
  assert.ok((await cmd('saveConfig', { chat_base_url: custom, stt_base_url: custom })).ok);
  await expectWriteFailure('renameSync', config, legacy);
  assert.ok(!fs.existsSync(file));
  assert.equal((await cmd('state')).config.chat_base_url, custom);
  assert.ok((await legacy()).ok);
  const switched = (await cmd('state')).config;
  assert.equal(switched.chat_provider, 'deepseek');
  assert.equal(switched.chat_base_url, '');
  assert.equal(switched.stt_base_url, '');
  assert.deepEqual(vault.read(), { x: 'fixture-xai', d: 'fixture-deepseek' });
  console.log('PASS isolated quick connect, environment credentials and failed writes');
}
const timeout = setTimeout(() => {
  console.error('desktop test timeout');
  app.exit(2);
}, 18000);
app.once('browser-window-created', (_, win) => {
  win.webContents.on('did-finish-load', async () => {
    try {
      const state = await win.webContents.executeJavaScript('window.meeting.cmd("state")');
      assert.equal(state.active, false);
      assert.deepEqual(state.list, []);
      const invalid = await win.webContents.executeJavaScript(
        'window.meeting.cmd("saveKeys",{x:"",d:""})',
      );
      assert.match(invalid.error, /密钥/);
      const message = new Promise((resolve) => ipcMain.once('pcm', (e, bytes) => resolve(bytes)));
      const test = await win.webContents.executeJavaScript(String.raw`(async()=>{
        const ac=new AudioContext({sampleRate:16000})
        await ac.audioWorklet.addModule('audio.js')
        const osc=ac.createOscillator()
        const cap=new AudioWorkletNode(ac,'capture',{numberOfInputs:2,numberOfOutputs:1,outputChannelCount:[1]})
        osc.connect(cap,0,0);cap.connect(ac.destination)
        const sent=new Promise(resolve=>cap.port.onmessage=e=>{window.meeting.send(e.data);resolve(e.data.byteLength)})
        osc.start();await ac.resume()
        const size=await sent
        await ac.close(); return size
      })()`);
      const received = await message;
      assert(test === 6400 && received instanceof ArrayBuffer && received.byteLength === 6400);
      assert(Buffer.from(received).some((x) => x !== 0));
      console.log('PASS native Electron IPC, document access, 16kHz AudioWorklet');
      async function openReview(name) {
        const loaded = new Promise((resolve) =>
          app.once('browser-window-created', (_, view) =>
            view.webContents.once('did-finish-load', () => resolve(view)),
          ),
        );
        await win.webContents.executeJavaScript('window.meeting.cmd(' + JSON.stringify(name) + ')');
        return (await loaded).webContents;
      }
      const hide = (on) =>
        win.webContents.executeJavaScript('window.meeting.cmd("shareHide",' + on + ')');
      assert.deepEqual(await hide(true), { hidden: true });
      if (process.platform !== 'linux') assert.equal(win.isContentProtected(), true);
      assert.deepEqual(await hide(false), { hidden: false });
      // macOS 上设了就改不回来，这个客户端只在 Windows 上用
      if (process.platform === 'win32') assert.equal(win.isContentProtected(), false);
      const demo = await openReview('demo');
      assert.equal(
        await demo.executeJavaScript("typeof window.review + '/' + typeof window.meeting"),
        'undefined/undefined',
      );
      assert.equal(
        await demo.executeJavaScript("document.querySelectorAll('#columns section').length"),
        2,
      );
      const real = await openReview('review');
      assert.deepEqual(await real.executeJavaScript("window.review({op:'list'})"), []);
      assert.equal(await real.executeJavaScript("document.getElementById('demo').hidden"), true);
      console.log('PASS native offline sample isolation and review bridge');

      // 真的主进程：六家快速连接，换成西班牙语后状态、报错和商务核对页都跟着换
      const cmd = (name, opt) =>
        win.webContents.executeJavaScript(`window.meeting.cmd(${JSON.stringify(name)},${JSON.stringify(opt ?? null)})`);
      assert.deepEqual(state.quick.providers.map((p) => p.id), ['qwen', 'openai', 'xai', 'gemini', 'groq', 'mistral']);
      assert.match((await cmd('saveKeys', { provider: 'groq' })).error, /密钥/);
      assert.match((await cmd('saveKeys', { provider: 'deepseek', key: 'sample' })).error, /不支持快速连接/);
      assert.equal((await cmd('saveConfig', { ui_language: 'es' })).ok, true);
      const spanish = await cmd('state');
      assert.equal(spanish.i18n.lang, 'es');
      assert.doesNotMatch(spanish.routeText + spanish.catalog.languages.map((l) => l.label).join(), /[\u4e00-\u9fff]/);
      assert.equal((await cmd('saveKeys', { provider: 'groq' })).error, 'Introduce una clave de API válida');
      const localized = await openReview('review');
      assert.equal(await localized.executeJavaScript('document.documentElement.lang'), 'es');
      assert.deepEqual(await localized.executeJavaScript("window.review({op:'list'})"), []);
      console.log('PASS native quick connect list and localized replies');
      await testQuickConnect(cmd);
      clearTimeout(timeout);
      app.exit(0);
    } catch (e) {
      console.error(e);
      app.exit(1);
    }
  });
});
require('../main.cjs');
