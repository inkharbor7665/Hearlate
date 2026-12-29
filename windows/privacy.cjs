'use strict';

// 与 meeting_translate/privacy.py 和 Privacy.swift 保持一致的号码遮挡规则。
// 发给云端翻译/校准/纪要前替换手机号、邮箱、身份证号和银行卡号，返回后还原。

const DIGITS = '零〇一二三四五六七八九幺';
const RULES = [
  ['EMAIL', /[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}/g],
  ['ID', /(?<![0-9A-Za-z])[0-9]{17}[0-9Xx](?![0-9A-Za-z])/g],
  ['CARD', /(?<![0-9A-Za-z.+-])[0-9](?:[ -]?[0-9]){12,18}(?![0-9A-Za-z])/g],
  ['PHONE', /(?<![0-9A-Za-z.])\+[0-9]{1,3}(?:[ .()-]{0,2}[0-9]){7,12}(?![0-9A-Za-z])/g],
  ['PHONE', /(?<![0-9A-Za-z.-])1[3-9][0-9](?:[ -]?[0-9]{4}){2}(?![0-9A-Za-z])/g],
  [
    'PHONE',
    /(?<![0-9A-Za-z.-])(?:\([0-9]{3}\) ?|[0-9]{3}[.-])[0-9]{3}[.-][0-9]{4}(?![0-9A-Za-z])/g,
  ],
  ['PHONE', new RegExp(`(?<![${DIGITS}])[${DIGITS}]{11}(?![${DIGITS}])`, 'g')],
];
const TOKEN_RE = /(?:EMAIL|ID|CARD|PHONE)_([0-9]+)/g;

function isChineseId(text) {
  const y = Number(text.slice(6, 10));
  const m = Number(text.slice(10, 12));
  const d = Number(text.slice(12, 14));
  const date = new Date(Date.UTC(y, m - 1, d));
  if (
    date.getUTCFullYear() !== y ||
    date.getUTCMonth() !== m - 1 ||
    date.getUTCDate() !== d
  ) {
    return false;
  }
  let total = 0;
  for (let i = 0; i < 17; i++) {
    total += Number(text[i]) * (Math.pow(2, 17 - i) % 11);
  }
  return '10X98765432'[total % 11] === text[17].toUpperCase();
}

function isCard(text) {
  const digits = [...text].filter((c) => c >= '0' && c <= '9').map(Number);
  if (!digits.length || digits[0] === 0) return false;
  let sum = 0;
  for (let i = 0; i < digits.length; i++) {
    let d = digits[digits.length - 1 - i];
    if (i % 2 === 1) {
      d *= 2;
      if (d > 9) d -= 9;
    }
    sum += d;
  }
  return sum % 10 === 0;
}

const CHECKS = { ID: isChineseId, CARD: isCard };

class NumberMask {
  constructor() {
    this.tokens = new Map();
    this.last = 0;
  }

  hide(input) {
    let text = String(input ?? '');
    for (const m of text.matchAll(TOKEN_RE)) {
      const n = Number(m[1]);
      if (n > this.last) this.last = n;
    }
    for (const [kind, re] of RULES) {
      const check = CHECKS[kind];
      re.lastIndex = 0;
      text = text.replace(re, (found) => {
        if (check && !check(found)) return found;
        if (!this.tokens.has(found)) {
          this.last += 1;
          this.tokens.set(found, `${kind}_${this.last}`);
        }
        return this.tokens.get(found);
      });
    }
    return text;
  }

  show(input) {
    const text = String(input ?? '');
    if (!this.tokens.size) return text;
    const back = new Map();
    for (const [found, token] of this.tokens.entries()) back.set(token, found);
    return text.replace(TOKEN_RE, (m) => back.get(m) ?? m);
  }
}

module.exports = { NumberMask, isChineseId, isCard };
