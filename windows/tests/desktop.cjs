const path = require('node:path'),
  fs = require('node:fs'),
  assert = require('node:assert/strict');
const { app, ipcMain } = require('electron');
const temp = fs.mkdtempSync(path.join(app.getPath('temp'), 'mt-desk-'));
process.env.MEETING_HOME = path.join(temp, 'settings');
process.env.MEETING_OUTPUT_DIR = path.join(temp, 'out');
app.commandLine.appendSwitch('disable-background-networking');
app.setPath('appData', temp);
app.setPath('documents', temp);
app.setPath('userData', temp);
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
      clearTimeout(timeout);
      app.exit(0);
    } catch (e) {
      console.error(e);
      app.exit(1);
    }
  });
});
require('../main.cjs');
