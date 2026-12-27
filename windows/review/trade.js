'use strict';
// 金额以原有币种比较。用十进制字符串移位，避免转换后的重量受浮点舍入影响。
const Trade = (() => {
  const names = {
    USD: /^(?:US\$|(?<![A-Za-z])\$|USD|dollars?|美元|美金)/i,
    BRL: /^(?:R\$|BRL|reais|real\b|雷亚尔|巴西币|巴币)/i,
    EUR: /^(?:€|EUR|euros?|欧元)/i,
    CNY: /^(?:CNY|RMB|人民币|元|￥)/i,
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
    return all.sort().join('|');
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
      if (!value.includes('|')) (result[keys[0]] ??= []).push(value);
    }
    return result;
  }
  function compare(text, zh, sourceMode, targetMode) {
    const left = facts(text, sourceMode);
    if (left !== facts(zh, targetMode)) return '核对数字、单位或币种';
    if (left.includes('|')) {
      const a = byRole(text, sourceMode),
        b = byRole(zh, targetMode);
      const keys = Object.keys(a).filter((k) => b[k]);
      if (keys.length >= 2 && keys.some((k) => a[k].sort().join('|') !== b[k].sort().join('|')))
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
