'use strict';
// 界面和后台提示里的中文，三种外语一条都不能漏
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const { createI18n, loadTable, speakerLabel, meetingLabel } = require('../i18n.cjs');
const { UI, MESSAGES, ORDER } = require('../strings.cjs');
const { loadCatalog } = require('../config.cjs');

const root = path.join(__dirname, '..');
const read = (name) => fs.readFileSync(path.join(root, name), 'utf8');
const cjk = /[\u4e00-\u9fff]/;
const holes = (s) => [...new Set(s.match(/\{\d\}/g) || [])].sort().join();

for (const [name, source] of Object.entries({ UI, MESSAGES })) {
  for (const [key, words] of Object.entries(source)) {
    assert.equal(words.length, ORDER.length, `${name} ${key}`);
    for (const word of words) {
      assert.ok(word, `${name} ${key}`);
      assert.equal(holes(word), holes(key), `占位符不一致：${key}`);
      // 群机器人的关键词必须原样写出来
      if (!key.includes('「会议纪要」')) assert.ok(!cjk.test(word), `${name} ${key} → ${word}`);
    }
  }
}

// 页面里写死的文字、t('…') 的文字、服务商和模板的名字
const page = read('index.html').replace(/<!--[\s\S]*?-->/g, '');
const body = page.slice(page.indexOf('<body>'));
const keys = new Set();
for (const m of body.matchAll(/>([^<>]*[\u4e00-\u9fff][^<>]*)</g)) keys.add(m[1].trim().replace(/\s*\n\s*/g, ' '));
for (const m of body.matchAll(/(?:placeholder|title|aria-label)="([^"]*[\u4e00-\u9fff][^"]*)"/g)) keys.add(m[1]);
for (const file of ['renderer.js', 'engine.cjs', 'library.cjs', 'exports.cjs', 'main.cjs', 'push.cjs']) {
  for (const m of read(file).matchAll(/\bt\(\s*'((?:[^'\\]|\\.)*)'/g)) {
    const key = m[1].replace(/\\n/g, '\n').replace(/\\'/g, "'");
    if (cjk.test(key)) keys.add(key);
  }
}
const catalog = loadCatalog();
for (const p of [...Object.values(catalog.speech), ...Object.values(catalog.chat)]) if (cjk.test(p.name)) keys.add(p.name);
for (const x of Object.values(catalog.templates)) keys.add(x.name).add(x.description);
assert.ok(keys.size > 400, `只找到 ${keys.size} 条，提取规则可能失效了`);
for (const lang of ORDER) {
  const table = loadTable(lang);
  assert.deepEqual([...keys].filter((k) => !table[k]), [], `${lang} 漏翻`);
}

// 界面代码里不能有没包 t() 的中文
const bare = read('renderer.js')
  .split('\n')
  .filter((line) => !/^\s*\/\//.test(line) && !/replace\(\/\^\(对方|name === '未命名会议'|track: '麦克风'|R\\\$\|US/.test(line))
  .map((line) => line.replace(/\bt\(\s*'(?:[^'\\]|\\.)*'/g, '').replace(/\/\/.*$/, ''))
  .filter((line) => cjk.test(line) && !line.includes("t('：')"));
assert.deepEqual(bare, []);

// 后台直接抛给用户的话都要认得
const shown = [];
for (const file of fs.readdirSync(root).filter((f) => f.endsWith('.cjs'))) {
  for (const m of read(file).matchAll(/(?:Error\(|error: |emit\('(?:progress|state|warn|abort)', )(?:'((?:[^'\\]|\\.)*)'|`([^`]*)`)/g)) {
    const text = (m[1] ?? m[2]).replace(/\$\{[^{}]*\}/g, 'X1');
    if (cjk.test(text)) shown.push(text);
  }
}
assert.ok(shown.length > 60, `只找到 ${shown.length} 条，提取规则可能失效了`);
for (const lang of ORDER) {
  const { message } = createI18n(lang);
  assert.deepEqual(shown.filter((x) => cjk.test(message(x).replaceAll('会议纪要', ''))), [], `${lang} 后台提示漏翻`);
}

const en = createI18n('en');
assert.equal(
  en.message('会后转写测试失败，转写服务网络超时或无法连接。'),
  'Transcription test failed: Transcription service: connection timed out or failed.',
);
assert.equal(en.message('请先配置 阿里云百炼（通义千问） 的密钥'), 'Add a key for Alibaba Cloud Model Studio (Qwen) first');
assert.equal(en.message('ENOENT: no such file'), 'ENOENT: no such file');
assert.equal(en.message(undefined), undefined);
assert.equal(createI18n('zh-Hans').message('未找到会议'), '未找到会议');
assert.equal(en.t('{0} 密钥', '$&'), '$& API key');

assert.equal(speakerLabel('对方 2', en.t), 'Other side 2');
assert.equal(speakerLabel('我（疑似回声）', en.t), 'Me (possible echo)');
assert.equal(speakerLabel('我们公司的王总', en.t), '我们公司的王总');
assert.equal(speakerLabel('Elena', en.t), 'Elena');
assert.equal(meetingLabel('未命名会议', en.t), 'Untitled meeting');
assert.equal(meetingLabel('青湾报价会', en.t), '青湾报价会');
console.log(`PASS i18n: ${keys.size} interface strings, ${shown.length} messages, 3 languages`);
