'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { loadCatalog } = require('./config.cjs');
const { UI, MESSAGES, ORDER } = require('./strings.cjs');

const tables = {};
const messageTables = {};

const pick = (source, lang) => {
  const at = ORDER.indexOf(lang);
  return Object.fromEntries(Object.entries(source).map(([key, words]) => [key, words[at]]));
};

// 会议默认名和默认发言人都按中文存盘，显示和导出时才换语言。用户自己起的名字不动。
const speakerLabel = (who, t) =>
  String(who || '').replace(/^(对方|我（疑似回声）|我|发言人)(?= \d+$|$)/, (word) => t(word));
const meetingLabel = (name, t) => (!name || name === '未命名会议' ? t('未命名会议') : name);

function resolveUiLanguage(pref, systemLocale = '') {
  if (pref && pref !== 'auto') return pref;
  const loc = String(systemLocale || Intl.DateTimeFormat().resolvedOptions().locale || '').toLowerCase();
  if (loc.startsWith('zh')) return 'zh-Hans';
  if (loc.startsWith('es')) return 'es';
  if (loc.startsWith('pt')) return 'pt-BR';
  return 'en';
}

function loadTable(lang) {
  if (lang === 'zh-Hans') return {};
  if (tables[lang]) return tables[lang];
  const { dir } = loadCatalog();
  const file = path.join(dir, `strings.${lang}.json`);
  const base = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, 'utf8')) : {};
  tables[lang] = { ...base, ...pick(UI, lang) };
  return tables[lang];
}

// 带 {0} 的提示要反过来认：把固定的文字当成样子去套，长的先试，免得被短的抢走。
function loadMessages(lang) {
  if (messageTables[lang]) return messageTables[lang];
  const exact = pick(MESSAGES, lang);
  const patterns = Object.keys(exact)
    .filter((key) => key.includes('{0}'))
    .sort((a, b) => b.replace(/\{\d\}/g, '').length - a.replace(/\{\d\}/g, '').length)
    .map((key) => {
      const body = key
        .split(/\{\d\}/)
        .map((part) => part.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'))
        .join('([\\s\\S]+?)');
      return { find: new RegExp('^' + body + '$'), text: exact[key] };
    });
  messageTables[lang] = { exact, patterns };
  return messageTables[lang];
}

function createI18n(lang = 'zh-Hans') {
  const active = lang === 'auto' ? resolveUiLanguage('auto') : lang;
  const table = loadTable(active);
  const { languages } = loadCatalog();
  const isZh = active === 'zh-Hans';

  function t(key, ...args) {
    let text = table[key] ?? key;
    for (let i = 0; i < args.length; i++) {
      text = text.replaceAll(`{${i}}`, () => String(args[i] ?? ''));
    }
    return text;
  }

  // 翻译后台用中文写好的整句提示。认不出的原样返回，比如服务商自己的报错。
  function message(text) {
    if (isZh || typeof text !== 'string') return text;
    const { exact, patterns } = loadMessages(active);
    if (Object.hasOwn(exact, text)) return exact[text];
    if (Object.hasOwn(table, text)) return table[text];
    for (const { find, text: template } of patterns) {
      const found = text.match(find);
      if (found) return template.replace(/\{(\d)\}/g, (_, i) => message(found[Number(i) + 1]));
    }
    return text;
  }

  function languageName(code) {
    if (code === 'auto') return t('自动识别');
    if (code === 'zh-Hans') return t('简体中文');
    if (code === 'zh-Hant') return t('繁体中文');
    const found = languages.find((l) => l.code === code);
    if (!found) return code;
    if (isZh) return found.name;
    if (active === 'en') return found.english;
    try {
      const display = new Intl.DisplayNames([active], { type: 'language' }).of(code);
      if (display) return display.charAt(0).toUpperCase() + display.slice(1);
    } catch {}
    return found.english;
  }

  function targetNameEnglish(code) {
    if (code === 'zh-Hans') return 'Simplified Chinese';
    if (code === 'zh-Hant') return 'Traditional Chinese';
    const found = languages.find((l) => l.code === code);
    return found ? found.english : code;
  }

  function exportStrings() {
    return { lang: active, table, isZh };
  }

  return { lang: active, isZh, t, message, languageName, targetNameEnglish, exportStrings };
}

module.exports = { resolveUiLanguage, loadTable, createI18n, speakerLabel, meetingLabel };
