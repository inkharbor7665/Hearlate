'use strict';
const { chromium } = require('playwright-core');
const fs = require('node:fs'),
  os = require('node:os'),
  path = require('node:path');
const { pathToFileURL } = require('node:url');
const assert = require('node:assert/strict');
const trade = require('../review/trade.js');
const store = require('../review-data.cjs');
for (const pair of require('../../tests/quote_pairs.json')) {
  assert.equal(trade.warning({ text: pair.source, zh: pair.correct }), '', pair.id);
  assert.ok(trade.warning({ text: pair.source, zh: pair.incorrect }), pair.id);
}
const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'hearlate-review-'));
const target = pathToFileURL(path.join(__dirname, '../review/index.html')).href;
const id = '20261205-123000-aaaa1111';
const list = () => [{ name: '北岸 <b>', id, done: true }];
function fixture() {
  const file = path.join(temp, 'customers.json');
  assert.equal(store.profiles(file, { name: '北岸', terms: 'Ocean' })[0].terms, 'Ocean');
  assert.equal(store.profiles(file, { name: '北岸', terms: 'Blue' })[0].terms, 'Blue');
  assert.equal(store.profiles(file, { name: '北岸', remove: true }).length, 0);
  fs.mkdirSync(path.join(temp, id));
  const rows = [{ s: 4, who: '甲', text: 'USD 50 <b>sample</b>', zh: '价格为 50 雷亚尔。' }];
  fs.writeFileSync(path.join(temp, id, '翻译进度.json'), JSON.stringify(rows));
  fs.writeFileSync(
    path.join(temp, id, '会议纪要.txt'),
    '## 待办\n- [ ] 明天发合同 [00:00:04]\n- [ ] 核对运费 [00:12:00]',
  );
  assert.throws(() => store.read(temp, list, { op: 'read', id: '../other' }));
  assert.equal(store.read(temp, list, { op: 'read', id }).todos[1].time, null);
}
(async () => {
  fixture();
  const browser = await chromium.launch({
    channel: 'chrome',
    headless: true,
    args: ['--disable-background-networking'],
  });
  try {
    const p = await browser.newPage({
      viewport: { width: 980, height: 760 },
      colorScheme: 'light',
    });
    const errors = [];
    p.on('pageerror', (e) => errors.push(e.message));
    p.on('request', (req) => {
      if (!req.url().startsWith('file:')) errors.push(req.url());
    });
    p.setDefaultTimeout(5000);
    await p.goto(target);
    assert.equal(await p.locator('#columns section').count(), 2);
    assert.equal(await p.locator('.warning').count(), 0);
    if (process.env.PREVIEW_DIR)
      await p.screenshot({ path: path.join(process.env.PREVIEW_DIR, 'review.png') });
    await p.click('#next');
    assert.match(await p.textContent('#caption'), /运费/);
    await p.click('#play');
    await p.fill('#find', '运费');
    assert.equal(await p.locator('article').count(), 4);
    await p.fill('#find', '');
    await p.getByText('付款条件', { exact: true }).click();
    assert.match(await p.textContent('#columns'), /30%/);
    await p.getByText('纪要', { exact: true }).click();
    await p.locator('.stamp').first().click();
    assert.match(await p.textContent('#original'), /48.500/);
    await p.getByText('待办', { exact: true }).click();
    assert.equal(await p.locator('.task input').count(), 3);
    await p.locator('.task input').first().check();
    assert.equal(await p.locator('.task input:checked').count(), 1);
    await p.click('#switch-lang');
    assert.equal(await p.locator('html').getAttribute('lang'), 'en');
    assert.equal(await p.locator('.task input:checked').count(), 1);
    assert.equal(await p.locator('.warning').count(), 0);
    await p.getByText('All', { exact: true }).click();
    assert.equal(await p.locator('.warning').count(), 0);
    await p.fill('#find', 'freight');
    assert.equal(await p.locator('article').count(), 4);
    await p.fill('#find', '');
    await p.getByText('Payment terms', { exact: true }).click();
    assert.match(await p.textContent('#columns'), /30%/);
    await p.getByText('Minutes', { exact: true }).click();
    await p.locator('.stamp').first().click();
    assert.match(await p.textContent('#caption'), /48,500/);
    await p.setViewportSize({ width: 482, height: 550 });
    assert.ok(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    await p.click('#switch-lang');
    assert.equal(await p.locator('html').getAttribute('lang'), 'zh-CN');
    await p.selectOption('#other', '');
    assert.equal(await p.locator('#columns section').count(), 1);
    assert.ok(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    await p.exposeFunction('review', (msg) => store.read(temp, list, msg));
    await p.reload();
    assert.ok(await p.isHidden('#demo'));
    assert.ok(await p.isHidden('#switch-lang'));
    assert.ok(await p.isHidden('#web-links'));
    await p.locator('.warning').waitFor();
    assert.equal(await p.locator('article b').count(), 0);
    assert.match(await p.textContent('article'), /<b>sample/);
    await p.getByText('待办', { exact: true }).click();
    await p.locator('.task input').first().check();
    await p.locator('.task input:checked:enabled').waitFor();
    await p.reload();
    await p.getByText('待办', { exact: true }).click();
    assert.equal(await p.locator('.task input:checked').count(), 1);
    assert.deepEqual(errors, []);
    console.log(
      'PASS offline sample, two-meeting review, quote pairs, glossary, time links and persisted commitments',
    );
  } finally {
    await browser.close();
  }
})()
  .catch((e) => {
    console.error(e);
    process.exitCode = 1;
  })
  .finally(() => fs.rmSync(temp, { recursive: true, force: true }));
