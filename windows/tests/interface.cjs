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
      let authorised = false,
        profiles = [];
      window.meeting = {
        send: (data) => (window.samples = (window.samples || 0) + data.byteLength),
        events: (f) => (window.emit = f),
        cmd: async (cmd, opt) => {
          if (cmd === 'site') (window.sites ??= []).push(opt);
          if (cmd === 'state') return { active: authorised, list: [] };
          if (cmd === 'profiles') {
            if (opt?.name) profiles = opt.remove ? [] : [opt];
            return { profiles };
          }
          if (cmd === 'demo') window.demoOpened = true;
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
    if (process.env.PREVIEW_DIR)
      await p.screenshot({ path: path.join(process.env.PREVIEW_DIR, 'windows.png') });
    await p.click('#demo');
    assert.ok(await p.evaluate(() => window.demoOpened));
    await p.click('#saveKeys');
    assert.match(await p.textContent('#message'), /请填写/);
    await p.click('#siteX');
    await p.click('#siteD');
    assert.deepEqual(await p.evaluate(() => window.sites), ['x', 'd']);
    await p.fill('#xKey', 'sample');
    await p.fill('#dKey', 'demo');
    await p.click('#saveKeys');
    assert.equal(await p.inputValue('#xKey'), '');
    assert.equal(await p.inputValue('#dKey'), '');
    await p.locator('#start').waitFor();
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
