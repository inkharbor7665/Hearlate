'use strict';
// 与 meeting_translate/trade.py 是同一套规则，两边要一起改，共用 tests/quote_pairs.json。
// 金额以原有币种比较。用十进制字符串移位，避免转换后的重量受浮点舍入影响。
const Trade = (() => {
  const names = {
    USD: /^(?:US\$|(?<![A-Za-z])\$|USD|dollars?|d[óo]lar(?:es)?|美元|美金)/i,
    BRL: /^(?:R\$|BRL|reais|real\b|雷亚尔|巴西币|巴币)/i,
    EUR: /^(?:€|EUR|euros?|欧元)/i,
    CNY: /^(?:CNY|RMB|yuan|人民币|元|￥)/i,
    GBP: /^(?:£|GBP|英镑)/i,
    t: /^(?:t(?:ons?|onnes?|oneladas?)?\b|吨)/i,
    kg: /^(?:kg\b|kilograms?|quilos?|kilos?|公斤|千克)/i,
    mg: /^(?:mg\b|毫克)/i,
    g: /^(?:g\b|grams?|gramas?|克)/i,
    box: /^(?:boxes|box|caixas?|cajas?|cartons?|箱)/i,
    piece: /^(?:pieces?|pcs|units?|unidades?|件)/i,
    percent: /^(?:%|％|percent|por cento|por ciento|百分之)/i,
    ppm: /^ppm/i,
    FTU: /^FTU/i,
  };
  const mass = { t: 6, kg: 3, g: 0, mg: -3 };
  const unit = (s) => Object.keys(names).find((k) => names[k].test(s)) || '';
  // 只收各语言独有的常见小词，用来认出一句话说的是哪种语言。与 trade.py 一致。
  const words = {
    en: 'the|is|are|was|we|you|and|of|to|for|with|will|our|this|that|it|per|dollars',
    pt: 'o|os|é|uma|não|com|em|são|você|da|dos|das|e|na|ao|preço|reais',
    es: 'el|la|los|las|es|una|y|en|con|del|son|usted|precio',
  };
  const heardWords = Object.entries(words).map(([lang, list]) => [
    lang,
    new RegExp('(?<![\\p{L}\\p{N}_])(?:' + list + ')(?![\\p{L}\\p{N}_])', 'giu'),
  ]);
  const cjk = /[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]/;
  const commaDecimal = ['pt', 'de', 'it', 'nl', 'fr', 'pl', 'ru', 'tr', 'id', 'vi'];
  // 「48.500」这种写法怎么读。西班牙语各国习惯不同，两种都算对。
  const reading = (lang) =>
    lang === 'es' ? ['pt', 'en'] : [commaDecimal.includes(lang) ? 'pt' : 'en'];
  function modes(lang, text) {
    const base = String(lang || '')
      .trim()
      .toLowerCase()
      .split(/[-_]/)[0];
    if (!base) return [''];
    const hits = heardWords.map(([name, r]) => [name, (text.match(r) || []).length]);
    let [heard, most] = hits.reduce((a, b) => (b[1] > a[1] ? b : a));
    if (most <= (hits.find(([name]) => name === base)?.[1] ?? 0)) heard = '';
    if (cjk.test(text)) heard = 'zh';
    const found = [base, heard].filter((x) => x && x !== 'auto').flatMap(reading);
    return found.length ? [...new Set(found)] : ['pt', 'en'];
  }
  function value(raw, kind, label, mode = '') {
    if (raw.includes(',') && raw.includes('.'))
      raw = raw.replaceAll(raw.lastIndexOf(',') > raw.lastIndexOf('.') ? '.' : ',', '');
    else if (/^[1-9]\d{0,2}(?:[.,]\d{3})+$/.test(raw)) {
      const grouped =
        raw.split(/[.,]/).length > 2 ||
        (mode === 'en'
          ? raw.includes(',')
          : mode === 'pt'
            ? raw.includes('.')
            : (kind === 'BRL' && raw.includes('.')) ||
              (raw.includes(',') &&
                (['USD', 'CNY'].includes(kind) || /[\u4e00-\u9fff]/.test(label[0] || ''))));
      if (grouped) raw = raw.replace(/[.,]/g, '');
    }
    const parts = raw.split(/[.,]/);
    if (parts.length > 2) return raw;
    const digits = parts.join('').replace(/^0+/, '');
    if (!digits) return '0';
    const trimmed = digits.replace(/0+$/, '');
    return (
      trimmed + 'e' + ((mass[kind] || 0) - (parts[1] || '').length + digits.length - trimmed.length)
    );
  }
  const months = Object.fromEntries(
    [
      'janeiro fevereiro março abril maio junho julho agosto setembro outubro novembro dezembro',
      'enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre',
      'january february march april may june july august september october november december',
    ].flatMap((list) => list.split(' ').map((month, i) => [month, i + 1])),
  );
  const month = Object.keys(months).join('|');
  const named = new RegExp(
    '(?<!\\d)(?:(\\d{1,2})\\s+(?:de\\s+)?(' +
      month +
      ')\\b|\\b(' +
      month +
      ')\\s+(\\d{1,2})(?:st|nd|rd|th)?\\b)(?:,?\\s+(?:de\\s+)?(\\d{4})\\b)?',
    'gi',
  );
  function facts(text, mode = '') {
    const all = [];
    text = text.replace(
      /(?<!\d)(\d{4})\s*[-/.年]\s*(\d{1,2})\s*[-/.月]\s*(\d{1,2})\s*日?(?!\d)/g,
      (_, y, m, d) => {
        all.push('date/' + y + '/' + Number(m) + '/' + Number(d));
        return ' ';
      },
    );
    text = text
      .replace(named, (_, d, m, m2, d2, y) => {
        all.push(
          'date/' + (y || 0) + '/' + months[(m || m2).toLowerCase()] + '/' + Number(d || d2),
        );
        return ' ';
      })
      .replace(/(?<!\d)(\d{1,2})\s*月\s*(\d{1,2})\s*[日号]/g, (_, m, d) => {
        all.push('date/0/' + Number(m) + '/' + Number(d));
        return ' ';
      });
    for (const m of text.matchAll(/\d+(?:[.,]\d+)*/g)) {
      const prefix = text
        .slice(Math.max(0, m.index - 14), m.index)
        .match(/(US\$|R\$|USD|BRL|EUR|CNY|RMB|GBP|€|￥|£|人民币|百分之|(?<![A-Za-z])\$)\s*$/i);
      const label =
        prefix?.[1] || text.slice(m.index + m[0].length, m.index + m[0].length + 22).trimStart();
      const kind = unit(label);
      all.push((kind in mass ? 'g' : kind) + '/' + value(m[0], kind, label, mode));
    }
    for (const m of text.matchAll(/(?:\/|\bper\s+|\bpor\s+|每)\s*/gi)) {
      const kind = unit(text.slice(m.index + m[0].length));
      if (kind in mass) all.push('per/' + kind);
    }
    return all.sort();
  }
  const roles = {
    freight: /运费|运输费|\b(?:frete|freight|shipping|flete)\b/i,
    total: /总额|总价|合计|\btotal\b/i,
    sample: /样品|样本|\b(?:samples?|amostras?|muestras?)\b/i,
    order: /订单|订货|\b(?:orders?|pedidos?)\b/i,
    deposit: /预付|[定订]金|\b(?:deposit|entrada|anticipo)\b/i,
    balance: /尾款|余款|\b(?:balance|restante|saldo)\b/i,
  };
  function byRole(text, mode = '') {
    const result = {};
    for (const part of text.split(/[。！？；，;!?\n]|[.,](?!\d)/)) {
      if (!/\d/.test(part)) continue;
      const keys = Object.keys(roles).filter((key) => roles[key].test(part));
      if (keys.length !== 1) continue;
      const value = facts(part, mode);
      if (value.length === 1) (result[keys[0]] ??= []).push(value[0]);
    }
    return result;
  }
  function numbering(...groups) {
    const all = {};
    for (const [start, step, list] of groups)
      list.split(' ').forEach((same, i) => {
        for (const word of same.split('/')) all[word] = start + i * step;
      });
    return all;
  }
  // 会上报数常用的英语、葡语、西语数词。斜线隔开的是同一个数的不同写法
  const spoken = numbering(
    [1, 1, 'one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen'],
    [16, 1, 'sixteen seventeen eighteen nineteen'],
    [20, 10, 'twenty thirty forty fifty sixty seventy eighty ninety'],
    [1, 1, 'um/uma dois/duas três quatro cinco seis sete oito nove dez onze doze treze catorze/quatorze'],
    [15, 1, 'quinze dezesseis/dezasseis dezessete/dezassete dezoito dezenove/dezanove'],
    [20, 10, 'vinte trinta quarenta cinquenta sessenta setenta oitenta noventa cem/cento'],
    [200, 100, 'duzentos/duzentas trezentos/trezentas quatrocentos/quatrocentas quinhentos/quinhentas'],
    [600, 100, 'seiscentos/seiscentas setecentos/setecentas oitocentos/oitocentas novecentos/novecentas'],
    [1, 1, 'un/uno/una dos tres cuatro cinco seis siete ocho nueve diez once doce trece catorce quince'],
    [16, 1, 'dieciséis diecisiete dieciocho diecinueve veinte veintiuno/veintiún/veintiuna veintidós'],
    [23, 1, 'veintitrés veinticuatro veinticinco veintiséis veintisiete veintiocho veintinueve'],
    [30, 10, 'treinta cuarenta cincuenta sesenta setenta ochenta noventa cien/ciento'],
    [200, 100, 'doscientos/doscientas trescientos/trescientas cuatrocientos/cuatrocientas'],
    [500, 100, 'quinientos/quinientas seiscientos/seiscientas setecientos/setecientas'],
    [800, 100, 'ochocientos/ochocientas novecientos/novecientas'],
  );
  const ordinals = numbering(
    [1, 1, 'first second third fourth fifth sixth seventh eighth ninth tenth eleventh twelfth'],
    [1, 1, 'primeiro/primeira segundo/segunda terceiro/terceira quarto/quarta quinto/quinta'],
    [1, 1, 'primer/primero/primera segundo/segunda tercer/tercero/tercera cuarto/cuarta quinto/quinta'],
  );
  const big = numbering(
    [1e3, 0, 'thousand mil'],
    [1e6, 0, 'million millions milhão milhões millón millones'],
    [1e9, 0, 'billion billions bilhão bilhões'],
  );
  const dozen = numbering([12, 0, 'dozen dúzia dúzias docena docenas']);
  const short = { k: 1e3, K: 1e3, M: 1e6, MM: 1e6, mn: 1e6, bn: 1e9 };
  const hanBig = { 百: 100, 千: 1e3, 万: 1e4, 萬: 1e4, 百万: 1e6, 千万: 1e7, 亿: 1e8, 億: 1e8 };
  const has = (table, key) => Object.hasOwn(table, key);
  const any = (table) =>
    Object.keys(table)
      .sort((a, b) => b.length - a.length)
      .join('|');
  // \b 只认英文字母，带重音的词要自己看两边
  const L = '(?<![\\p{L}\\p{N}_])',
    R = '(?![\\p{L}\\p{N}_])';
  const amount = '\\d+(?:[.,]\\d+)*';
  const half = '\\s+(?:and\\s+a\\s+half|e\\s+mei[oa]|y\\s+medi[oa])' + R;
  const word = '(?:' + any({ ...spoken, ...big, ...dozen, hundred: 100 }) + ')';
  const inWords = new RegExp(
    `${L}${word}${R}(?:(?:${half}|\\s+(?:and|e|y)(?=\\s)|[\\s\\-])\\s*${word}${R})*(?:${half})?`,
    'giu',
  );
  const inBig = new RegExp(
    `(${amount})\\s*(mil\\s+(?:milhões|millones)|${any(big)})${R}(${half})?` +
      `(?:\\s+(?:[ey]\\s+)?(\\d{3})(?![\\d.,]*\\d|\\s*(?:mil|k)))?`,
    'giu',
  );
  const inShort = new RegExp(`(${amount})(\\s?[kK]|MM?|mn|bn)(?![A-Za-z])`, 'g');
  // 千瓦、千米这些是单位，不是一千
  const inHanBig = new RegExp(
    `(${amount})\\s*(百万|千万|[万萬亿億]|[百千](?![分克瓦米卡伏赫焦帕字]))`,
    'g',
  );
  const inHan =
    /[一二两兩三四五六七八九十](?:[零〇一二两兩三四五六七八九十百万萬亿億]|千(?![克瓦米卡伏赫焦帕字]))*(?:[点點][零〇一二三四五六七八九]+[万萬亿億]?)?/g;
  const han = { 零: 0, 〇: 0, 一: 1, 二: 2, 两: 2, 兩: 2, 三: 3, 四: 4, 五: 5, 六: 6, 七: 7, 八: 8, 九: 9 };
  const hanDate = /([一二三四五六七八九十]{1,2})月([一二三四五六七八九十]{1,3})[日号]/g;
  // 打九五折是减 5%，打八折是减 20%
  const off = /(\d+(?:\.\d+)?|[一二三四五六七八九]+|对|對)\s*折(?![扣叠疊页頁])/g;
  const tenths = /(\d+(?:\.\d+)?|[一二两兩三四五六七八九])\s*成(?![本为為立功熟交员員果都不品长長分])/g;
  // one point two million
  const zeroToNine = { zero: 0, oh: 0 };
  for (const [name, n] of Object.entries(spoken)) if (n < 10) zeroToNine[name] = n;
  const point = new RegExp(
    `${L}(${any(spoken)})\\s+(?:point|ponto|punto|vírgula|coma)\\s+` +
      `((?:${any(zeroToNine)})${R}(?:\\s+(?:${any(zeroToNine)})${R})*)`,
    'giu',
  );
  const ofPrice =
    /(\d+(?:[.,]\d+)?)\s*(?:%|％)\s*(?:of|do|del)\s+(?:the\s+|our\s+)?(?:[\p{L}\p{N}_]+\s+)?(?:price|preço|precio)(?![\p{L}\p{N}_])/giu;
  const halfPrice =
    /\bhalf(?:\s+the)?\s+price\b|\bhalf\s+off\b|\bmetade\s+do\s+preço\b|\bmitad\s+de(?:l|\s+su)?\s+precio\b|半价|半價|价格的一半|一半的?价格/gi;
  const week = '\\s*(?:weeks?\\b|semanas?\\b|周(?!年)|週(?!年)|个?星期|个?礼拜)';
  const weekNext = new RegExp('^' + week, 'i'),
    weekAny = new RegExp(week, 'i'),
    weekCount = new RegExp('(\\d+)' + week, 'gi');
  const dayAny = /(?:\bdays?|(?<![\p{L}\p{N}_])d[ií]as?)(?![\p{L}\p{N}_])|天/iu;
  const monthNext = new RegExp(`^\\s*(?:de\\s+)?(?:${month})${R}`, 'iu');
  // 小数乘完会带出一串尾数，留 15 位有效数字
  const digits = (n) =>
    Number(n.toPrecision(15)).toLocaleString('en-US', { useGrouping: false, maximumFractionDigits: 12 });

  function read(raw, mode) {
    const [, head, exponent] = value(raw, '', '', mode).match(/^(\d+)(?:e(-?\d+))?$/) || [];
    return head === undefined ? NaN : Number(head + 'e' + (exponent || 0));
  }
  // 一个数词最低的有效位：四十后面还能接个位，十五后面不能再接
  const place = (n) => (n < 20 ? 1 : n % 100 === 0 ? 100 : n % 10 === 0 ? 10 : 1);
  // 「forty-eight thousand five hundred」是一个数，「five and ten」是两个。返回各数和用了几个词
  function speak(phrase) {
    const out = [];
    let total, part, size, count, last;
    const reset = () => (total = part = size = count = last = 0);
    const close = () => {
      if (count) out.push([total + part, count]);
      reset();
    };
    reset();
    const list = phrase.toLowerCase().replace(new RegExp(half, 'giu'), ' half').split(/[\s-]+/);
    for (const w of list) {
      if (['and', 'e', 'y', ''].includes(w)) continue;
      if (w === 'half') {
        if (last >= 1000) total += last / 2;
        else part += 0.5;
        continue;
      }
      if (w === 'hundred') {
        if (part >= 100) close();
        part = (part || 1) * 100;
        last = 100;
      } else if (has(dozen, w)) {
        part = (part || 1) * 12;
        last = 1;
      } else if (has(big, w)) {
        const scale = big[w];
        if (size && scale > size) {
          total = (total + part) * scale; // mil millones 是十亿
        } else if (size === scale) {
          const following = part || 1; // mil y dos mil 是两个数
          part = 0;
          close();
          total = following * scale;
        } else total += (part || 1) * scale;
        part = 0;
        size = last = scale;
      } else {
        const n = spoken[w];
        if (count && n >= last) close();
        part += n;
        last = place(n);
      }
      count++;
    }
    close();
    // twenty twenty-seven
    if (out.length === 2 && [19, 20].includes(out[0][0]) && out[1][0] >= 10 && out[1][0] < 100)
      return [[out[0][0] * 100 + out[1][0], 4]];
    return out;
  }
  function readHan(text) {
    let [whole, tail = ''] = text.split(/[点點]/),
      scale = 1;
    if (has(hanBig, tail.slice(-1))) {
      scale = hanBig[tail.slice(-1)];
      tail = tail.slice(0, -1);
    }
    let sum = 0;
    if (!/[十百千万萬亿億]/.test(whole)) sum = Number([...whole].map((c) => han[c]).join(''));
    else {
      let section = 0,
        digit = 0,
        unitSize = 0;
      for (const c of whole) {
        if (has(han, c)) {
          digit = han[c];
          if (!digit) unitSize = 0;
        } else if ('十百千'.includes(c)) {
          unitSize = c === '十' ? 10 : hanBig[c];
          section += (digit || 1) * unitSize;
          digit = 0;
        } else {
          unitSize = hanBig[c];
          sum = (sum + section + digit) * unitSize;
          section = digit = 0;
        }
      }
      sum += section + (unitSize > 10 ? (digit * unitSize) / 10 : digit); // 一万五是 15000
    }
    if (tail) sum = Number(sum + '.' + [...tail].map((c) => han[c]).join(''));
    return sum * scale;
  }
  // 把数词、万、million、几折换成普通数字，好和另一种语言对照。
  // 不带单位的小数目（two options、第三季度）保持原样，另外返回：对面写成数字时算对上，没写也不算漏。
  function plain(text, mode, days) {
    const loose = new Set();
    const note = (n, tail) => {
      const near = tail.slice(0, 22).split(/\d/)[0]; // 只看它自己的单位，不带上后面的数
      for (const fact of [...facts(digits(n) + ' ' + near), ...facts(digits(n))])
        if (!fact.startsWith('per/')) loose.add(fact);
    };
    // 这个数说得够确定就换成数字，否则记下来，保持原样
    const settle = (said, n, tail, whole) => {
      const kind = /^\s*real\b/i.test(tail) ? '' : unit(tail.trimStart()); // two real problems
      const vague =
        n === 1 ||
        (['piece', 'box'].includes(kind) && n <= 10) ||
        (kind === 'percent' && n === 100) ||
        /^[多几幾来來]/.test(tail);
      if (!vague && (kind || whole || monthNext.test(tail) || (days && weekNext.test(tail))))
        return digits(n);
      note(n, tail);
      return said;
    };
    if (text.includes('百分之百')) loose.add(facts('100%')[0]);
    text = text
      .replace(hanDate, (_, m, d) => digits(readHan(m)) + '月' + digits(readHan(d)) + '日')
      .replace(off, (_, said) => {
        let n = /[对對]/.test(said) ? 5 : /^\d/.test(said) ? Number(said) : readHan(said);
        while (n >= 10) n /= 10;
        return digits(100 - n * 10) + '% ';
      })
      .replace(tenths, (_, n) => digits((/^\d/.test(n) ? Number(n) : readHan(n)) * 10) + '% ')
      .replace(
        point,
        (_, n, rest) =>
          spoken[n.toLowerCase()] +
          (mode === 'pt' ? ',' : '.') +
          rest
            .toLowerCase()
            .split(/\s+/)
            .map((w) => zeroToNine[w])
            .join(''),
      )
      .replace(/(\d+)\s*([万萬])\s*(\d)\s*千(?!克)/g, '$1.$3$2')
      .replace(inBig, (all, raw, names, halfToo, more) => {
        const n = read(raw, mode);
        if (Number.isNaN(n)) return all;
        const scale = names
          .toLowerCase()
          .split(/\s+/)
          .reduce((x, w) => x * big[w], 1);
        const add = scale === 1000 ? Number(more || 0) : 0;
        return digits((n + (halfToo ? 0.5 : 0)) * scale + add) + (more && !add ? ' ' + more : '');
      });
    const shorten = (all, raw, name) => {
      const n = read(raw, mode);
      return Number.isNaN(n) ? all : digits(n * (short[name.trim()] || hanBig[name]));
    };
    text = text
      .replace(inShort, shorten)
      .replace(inHanBig, shorten)
      .replace(inWords, (said, at, whole) => {
        const found = speak(said),
          tail = whole.slice(at + said.length);
        if (found.length === 1) {
          const [n, count] = found[0];
          return settle(said, n, tail, count > 1 && Number.isInteger(n));
        }
        const last = found[found.length - 1][0];
        for (const [n] of found) {
          note(n, tail);
          // two and three thousand 是两千到三千
          for (const scale of [1e3, 1e6]) if (n < 1000 && last % scale === 0) note(n * scale, tail);
        }
        return said;
      })
      .replace(inHan, (said, at, whole) => {
        const n = readHan(said),
          tail = whole.slice(at + said.length);
        if (whole.slice(0, at).endsWith('百分之')) return digits(n);
        const sized = /[十百千万萬亿億]/.test(said);
        if (!sized && said.length > 1 && !/[点點]/.test(said)) {
          if (said.length === 4 && tail.startsWith('年')) return digits(n);
          for (const c of said) note(han[c], tail); // 两三天
          return said;
        }
        return settle(said, n, tail, sized && said.length > 1);
      })
      .replace(/(\d{6,})\s+(?:de|of)\s+/g, '$1 ');
    for (const w of text.toLowerCase().match(/[\p{L}\p{N}_]+/gu) || [])
      if (has(ordinals, w)) loose.add(facts(String(ordinals[w]))[0]);
    if (days) text = text.replace(weekCount, (_, n) => Number(n) * 7 + ' ');
    return [text, loose];
  }
  // 两边说法不同、意思一样的：半价和五折，标价的 90% 和九折，两周和 14 天
  function align(pair) {
    if (pair.some((s) => s.search(off) >= 0))
      pair = pair.map((s) =>
        s.replace(ofPrice, (_, n) => digits(100 - Number(n.replace(',', '.'))) + '% '),
      );
    if (pair.some((s) => /[%％折]/.test(s))) pair = pair.map((s) => s.replace(halfPrice, '50% '));
    const weeks = pair.map((s) => weekAny.test(s)),
      days = pair.map((s) => dayAny.test(s));
    return [...pair, weeks[0] !== weeks[1] && days[0] !== days[1]];
  }
  // 去掉两边都有的，剩下的里面，对面用数词提过的也不算差异
  function settled(mine, theirs, loose) {
    const rest = [...theirs];
    return mine.filter((fact) => {
      const i = rest.indexOf(fact);
      if (i >= 0) rest.splice(i, 1);
      return i >= 0 || !loose.has(fact);
    });
  }
  function compare(text, zh, sourceMode, targetMode) {
    const [source, target, days] = align([text, zh]);
    const [a, looseA] = plain(source, sourceMode, days),
      [b, looseB] = plain(target, targetMode, days);
    const factsA = facts(a, sourceMode),
      factsB = facts(b, targetMode);
    const left = settled(factsA, factsB, looseB),
      right = settled(factsB, factsA, looseA);
    if (left.join('|') !== right.join('|')) return '核对数字、单位或币种';
    if (left.length > 1) {
      const x = byRole(a, sourceMode),
        y = byRole(b, targetMode);
      const keys = Object.keys(x).filter((k) => y[k]);
      if (keys.length >= 2 && keys.some((k) => x[k].sort().join('|') !== y[k].sort().join('|')))
        return '核对数字对应项目';
    }
    return '';
  }
  function warning(row) {
    if (typeof row.warnings === 'string') return row.warnings;
    if (!row.zh) return '翻译待补';
    if (row.text === row.zh) return '';
    const srcLang = row.source_lang ?? row.sourceLang ?? row.language ?? '';
    const dstLang = row.target_lang ?? row.targetLang ?? row.target_language ?? '';
    const pairs = modes(srcLang, row.text).flatMap((s) =>
      modes(dstLang, row.zh).map((t) => [s, t]),
    );
    // 有一边是中文时，原有规则认可的照样认可
    if (cjk.test(row.text + row.zh)) pairs.unshift(['', '']);
    const results = pairs.map(([s, t]) => compare(row.text, row.zh, s, t));
    return results.includes('') ? '' : results[0];
  }
  const topics = {
    报价与数量:
      /价格|报价|运费|总价|单价|货款|\d\s*(吨|件|台|箱|公斤|克|千克|kg|ton|pcs)|\$|€|USD|BRL|EUR|雷亚尔|美元|人民币|preço|precio|price|freight|frete|flete/i,
    付款条件:
      /付[款清]|付款|预付|订金|定金|尾款|余款|结清|账期|信用证|到付|[0-9]\s*[%％]|payment|deposit|balance|net \d|pagamento|entrada|pagamos|pago|anticipo/i,
    交期与承诺:
      /交[期付货]|到货|发货|截止|承诺|答应|确认|我[们方]*会|下周|周[一二三四五六日]|\d\s*月|明天|deliver|ship|deadline|will |entrega|prazo|plazo|amanhã|vou |voy a |confirm/i,
  };
  return { warning, topics };
})();
if (typeof module !== 'undefined') module.exports = Trade;
