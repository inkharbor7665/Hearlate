const { chromium } = require('playwright-core'),
  { pathToFileURL } = require('url'),
  path = require('node:path'),
  assert = require('node:assert/strict');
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
      let authorised = false;
      window.meeting = {
        send: (data) => (window.samples = (window.samples || 0) + data.byteLength),
        events: (f) => (window.emit = f),
        cmd: async (cmd, opt) => {
          if (cmd === 'state') return { active: authorised, list: [] };
          if (cmd === 'saveKeys') {
            authorised = !!(opt.x && opt.d);
            return { ok: authorised };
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
      navigator.mediaDevices.getUserMedia = window.stream;
    });
    await p.goto(pathToFileURL(path.join(__dirname, '../index.html')).href);
    p.setDefaultTimeout(3500);
    await p.click('#saveKeys');
    assert.match(await p.textContent('#message'), /请填写/);
    await p.fill('#xKey', 'sample');
    await p.fill('#dKey', 'demo');
    await p.click('#saveKeys');
    assert.equal(await p.inputValue('#xKey'), '');
    assert.equal(await p.inputValue('#dKey'), '');
    await p.locator('#start').waitFor();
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
      emit('line', { text: 'Could we meet at 10 on Friday?', zh: '周五 10 点开会可以吗？', sec: 14 });
    });
    await p.click('#history');
    assert.equal(await p.locator('#log div').count(), 2);
    await p.click('#end');
    await p.locator('#start').waitFor();
    console.log('PASS renderer with synthetic streams, audio worklet, history, stop');
  } finally {
    await b.close();
  }
})().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
