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
  const langs = { source_lang: pair.source_lang || '', target_lang: pair.target_lang || '' };
  assert.equal(trade.warning({ text: pair.source, zh: pair.correct, ...langs }), '', pair.id);
  if (pair.incorrect)
    assert.ok(trade.warning({ text: pair.source, zh: pair.incorrect, ...langs }), pair.id);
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
const UI_CASES = [
  {
    ui: 'en',
    htmlLang: 'en',
    defaultSource: 'es',
    altSource: 'pt-BR',
    defaultPair: 'Spanish → English',
    altPair: 'Portuguese → English',
    searchWord: 'freight',
    allTab: 'All',
    pricesTab: 'Prices & Qty',
    payTab: 'Payment terms',
    deliveryTab: 'Delivery & Tasks',
    minutesTab: 'Minutes',
    tasksTab: 'Tasks',
    quotePattern: /48,500/,
  },
  {
    ui: 'es',
    htmlLang: 'es',
    defaultSource: 'en',
    altSource: 'pt-BR',
    defaultPair: 'Inglés → Español',
    altPair: 'Portugués → Español',
    searchWord: 'flete',
    allTab: 'Todo',
    pricesTab: 'Precios y cant.',
    payTab: 'Condiciones de pago',
    deliveryTab: 'Entrega y tareas',
    minutesTab: 'Acta',
    tasksTab: 'Tareas',
    quotePattern: /48\.500/,
  },
  {
    ui: 'pt-BR',
    htmlLang: 'pt-BR',
    defaultSource: 'en',
    altSource: 'es',
    defaultPair: 'Inglês → Português (BR)',
    altPair: 'Espanhol → Português (BR)',
    searchWord: 'frete',
    allTab: 'Tudo',
    pricesTab: 'Preços e qtd.',
    payTab: 'Pagamento',
    deliveryTab: 'Entrega e tarefas',
    minutesTab: 'Ata',
    tasksTab: 'Tarefas',
    quotePattern: /48\.500/,
  },
  {
    ui: 'zh',
    htmlLang: 'zh-CN',
    defaultSource: 'en',
    altSource: 'pt-BR',
    defaultPair: '英语 → 简体中文',
    altPair: '葡萄牙语 → 简体中文',
    searchWord: '运费',
    allTab: '全文',
    pricesTab: '报价与数量',
    payTab: '付款条件',
    deliveryTab: '交期与承诺',
    minutesTab: '纪要',
    tasksTab: '待办',
    quotePattern: /48,500/,
  },
];
(async () => {
  fixture();
  const browser = await chromium.launch({
    channel: 'chrome',
    headless: true,
    args: ['--disable-background-networking'],
  });
  try {
    // Chinese is the default whatever the browser language is; only ?lang changes it.
    for (const [locale, url, expectedHtml, expectedSource] of [
      ['fr-FR', target, 'zh-CN', 'en'],
      ['en-US', target, 'zh-CN', 'en'],
      ['es-MX', target, 'zh-CN', 'en'],
      ['pt-BR', target, 'zh-CN', 'en'],
      ['zh-CN', target, 'zh-CN', 'en'],
      ['en-US', target + '?lang=fr', 'zh-CN', 'en'],
      ['en-US', target + '?lang=pt', 'pt-BR', 'en'],
      ['zh-CN', target + '?lang=en', 'en', 'es'],
      ['en-US', target + '?lang=zh', 'zh-CN', 'en'],
      ['en-US', target + '?lang=es', 'es', 'en'],
      ['en-US', target + '?lang=pt-BR', 'pt-BR', 'en'],
    ]) {
      const ctx = await browser.newContext({ locale });
      const page = await ctx.newPage();
      const errs = [];
      page.on('pageerror', (e) => errs.push(e.message));
      page.on('request', (req) => {
        if (!req.url().startsWith('file:')) errs.push(req.url());
      });
      await page.goto(url);
      assert.equal(await page.locator('html').getAttribute('lang'), expectedHtml, `${locale} ${url}`);
      assert.equal(
        await page.locator('#original').getAttribute('lang'),
        expectedSource,
        `${locale} source`,
      );
      assert.equal(await page.locator('#source-lang').inputValue(), expectedSource);
      assert.deepEqual(errs, []);
      await ctx.close();
    }

    // Verify local speech voice selection follows chosen source language.
    {
      const vctx = await browser.newContext({ locale: 'en-US' });
      await vctx.addInitScript(() => {
        window.__spoken = [];
        const fakeVoices = [
          { lang: 'en-US', localService: true, name: 'English' },
          { lang: 'es-MX', localService: true, name: 'Spanish' },
          { lang: 'pt-BR', localService: true, name: 'Portuguese' },
          { lang: 'zh-CN', localService: true, name: 'Chinese' },
        ];
        window.SpeechSynthesisUtterance = class {
          constructor(text) {
            this.text = text;
          }
        };
        Object.defineProperty(window, 'speechSynthesis', {
          configurable: true,
          value: {
            getVoices: () => fakeVoices,
            cancel: () => {},
            speak: (u) => {
              window.__spoken.push({ lang: u.lang, text: u.text });
            },
          },
        });
      });
      const vp = await vctx.newPage();
      await vp.goto(target + '?lang=zh');
      await vp.click('#play');
      await vp.selectOption('#source-lang', 'es');
      await vp.click('#play');
      await vp.selectOption('#source-lang', 'pt-BR');
      await vp.click('#play');
      const spoken = await vp.evaluate(() => window.__spoken);
      assert.deepEqual(
        spoken.map((s) => s.lang),
        ['en-US', 'es-MX', 'pt-BR'],
      );
      assert.match(spoken[0].text, /updated quote/i);
      assert.match(spoken[1].text, /cotizaci/i);
      assert.match(spoken[2].text, /cota/i);
      assert.match(await vp.textContent('#voice'), /葡萄牙语/);
      await vctx.close();
    }

    // Exercise all four UI languages and all three spoken source languages.
    const ctx = await browser.newContext({
      locale: 'en-US',
      viewport: { width: 980, height: 760 },
      colorScheme: 'light',
    });
    const p = await ctx.newPage();
    const errors = [];
    p.on('pageerror', (e) => errors.push(e.message));
    p.on('request', (req) => {
      if (!req.url().startsWith('file:')) errors.push(req.url());
    });
    p.setDefaultTimeout(5000);
    await p.goto(target + '?lang=en');
    assert.equal(await p.locator('#columns section').count(), 2);
    assert.equal(await p.locator('.warning').count(), 0);
    if (process.env.PREVIEW_DIR)
      await p.screenshot({ path: path.join(process.env.PREVIEW_DIR, 'review.png') });

    for (const c of UI_CASES) {
      await p.goto(target + '?lang=' + c.ui);
      assert.equal(await p.locator('html').getAttribute('lang'), c.htmlLang, c.ui);
      assert.equal(await p.locator('#switch-lang').inputValue(), c.ui);
      assert.equal(await p.locator('#source-lang').inputValue(), c.defaultSource);
      assert.equal(await p.locator('#original').getAttribute('lang'), c.defaultSource);
      assert.equal(await p.textContent('#lang'), c.defaultPair);
      assert.equal(await p.locator('.warning').count(), 0, `${c.ui} default warnings`);
      assert.equal(await p.locator('article').count(), 12, `${c.ui} all lines`);

      // Switch to alternative spoken source language and confirm lang, pair, and zero warnings.
      await p.selectOption('#source-lang', c.altSource);
      assert.equal(await p.locator('#original').getAttribute('lang'), c.altSource);
      assert.equal(await p.textContent('#lang'), c.altPair);
      assert.equal(await p.locator('.warning').count(), 0, `${c.ui}/${c.altSource} warnings`);

      // For zh UI, also test the third source language (es) so all 3 spoken languages are exercised.
      if (c.ui === 'zh') {
        await p.selectOption('#source-lang', 'es');
        assert.equal(await p.locator('#original').getAttribute('lang'), 'es');
        assert.equal(await p.textContent('#lang'), '西班牙语 → 简体中文');
        assert.equal(await p.locator('.warning').count(), 0, 'zh/es warnings');
        await p.selectOption('#source-lang', 'en');
      }

      // Check stage navigation, search, topic filters, minutes timestamps, and tasks.
      await p.click('#next');
      assert.match(await p.textContent('#caption'), new RegExp(c.searchWord, 'i'));
      await p.click('#play');
      await p.fill('#find', c.searchWord);
      assert.equal(await p.locator('article').count(), 4, `${c.ui} search count`);
      await p.fill('#find', '');

      await p.getByText(c.pricesTab, { exact: true }).click();
      assert.ok((await p.locator('article').count()) >= 6, `${c.ui} prices count`);
      await p.getByText(c.payTab, { exact: true }).click();
      assert.match(await p.textContent('#columns'), /30%/);
      await p.getByText(c.deliveryTab, { exact: true }).click();
      assert.ok((await p.locator('article').count()) >= 5, `${c.ui} delivery count`);

      await p.getByText(c.minutesTab, { exact: true }).click();
      assert.equal(await p.locator('article').count(), 6, `${c.ui} minutes count`);
      await p.locator('.stamp').first().click();
      assert.match(await p.textContent('#caption'), c.quotePattern);

      await p.getByText(c.tasksTab, { exact: true }).click();
      assert.equal(await p.locator('.task input').count(), 3, `${c.ui} tasks count`);
    }

    // Switching UI language preserves task completion and never leaves source === ui.
    await p.goto(target + '?lang=zh');
    await p.getByText('待办', { exact: true }).click();
    await p.locator('.task input').first().check();
    assert.equal(await p.locator('.task input:checked').count(), 1);
    await p.selectOption('#switch-lang', 'en');
    assert.equal(await p.locator('html').getAttribute('lang'), 'en');
    assert.equal(await p.locator('#source-lang').inputValue(), 'es');
    assert.equal(await p.locator('.task input:checked').count(), 1);
    await p.selectOption('#switch-lang', 'es');
    assert.equal(await p.locator('html').getAttribute('lang'), 'es');
    assert.equal(await p.locator('#source-lang').inputValue(), 'en');
    assert.equal(await p.locator('.task input:checked').count(), 1);

    // Narrow viewport check.
    await p.setViewportSize({ width: 482, height: 550 });
    assert.ok(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    await p.selectOption('#other', '');
    assert.equal(await p.locator('#columns section').count(), 1);
    assert.ok(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth));

    // Embedded real-meeting mode without injected language (Windows) stays strictly in Chinese and behaves identically.
    await p.exposeFunction('review', (msg) => store.read(temp, list, msg));
    await p.goto(target);
    assert.equal(await p.locator('html').getAttribute('lang'), 'zh-CN');
    assert.equal(await p.textContent('#mode'), '商务核对');
    // Windows 打开时带上界面语言
    for (const lang of ['en', 'es', 'pt-BR']) {
      await p.goto(target + '?lang=' + lang);
      assert.equal(await p.locator('html').getAttribute('lang'), lang);
      assert.doesNotMatch(await p.textContent('#mode'), /[\u4e00-\u9fff]/);
      assert.ok(await p.isHidden('#demo'));
    }
    await p.goto(target);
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
    await ctx.close();

    // Injected language (macOS WKUserScript) works in both demo and embedded real-meeting modes.
    for (const [injected, expectedHtml, expectedMode, expectedPrices, expectedWarn] of [
      ['en', 'en', 'Business Review', 'Prices & Qty', 'Check numbers, units, or currency'],
      ['es', 'es', 'Revisión comercial', 'Precios y cant.', 'Revisar cifras, unidades o moneda'],
      ['pt-BR', 'pt-BR', 'Revisão comercial', 'Preços e qtd.', 'Conferir números, unidades ou moeda'],
      ['zh-Hans', 'zh-CN', '商务核对', '报价与数量', '核对数字、单位或币种'],
    ]) {
      const mctx = await browser.newContext({ locale: 'fr-FR' });
      await mctx.addInitScript((lang) => {
        window.__hearlateUiLang = lang;
      }, injected);
      const mp = await mctx.newPage();
      const merrs = [];
      mp.on('pageerror', (e) => merrs.push(e.message));
      mp.on('request', (req) => {
        if (!req.url().startsWith('file:')) merrs.push(req.url());
      });
      // Demo mode follows injected app language over browser locale.
      await mp.goto(target);
      assert.equal(await mp.locator('html').getAttribute('lang'), expectedHtml, `demo ${injected}`);
      assert.ok(await mp.isVisible('#demo'));
      assert.ok(await mp.isVisible('#switch-lang'));
      // Embedded real-meeting mode follows injected app language too, keeping switcher hidden.
      await mp.exposeFunction('review', (msg) => store.read(temp, list, msg));
      await mp.goto(target);
      assert.equal(await mp.locator('html').getAttribute('lang'), expectedHtml, `real ${injected}`);
      assert.equal(await mp.textContent('#mode'), expectedMode, `mode ${injected}`);
      assert.ok(await mp.isHidden('#demo'));
      assert.ok(await mp.isHidden('#switch-lang'));
      await mp.locator('.warning').waitFor();
      assert.equal(await mp.textContent('.warning'), expectedWarn, `warn ${injected}`);
      assert.ok((await mp.getByText(expectedPrices, { exact: true }).count()) >= 1, `tab ${injected}`);
      assert.deepEqual(merrs, []);
      await mctx.close();
    }
    console.log(
      'PASS offline sample (4 UI languages, 3 spoken languages), two-meeting review, injected language, Windows zh-CN lock, quote pairs, glossary, time links and persisted commitments',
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
