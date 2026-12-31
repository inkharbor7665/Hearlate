'use strict';
const crypto = require('node:crypto');
const { LOCAL_HOSTS } = require('./config.cjs');
const { BOX } = require('./todos.cjs');

// 与 meeting_translate/push.py 完全对齐的群机器人推送（飞书 / 钉钉 / 企业微信 / Slack / 自定义 Webhook）。
// 地址和加签密钥均通过 credentials.cjs 加密保存，不写入配置或报错。

const MOST = 10;
const FOOT = '由 AI 根据录音整理，可能有认错的地方。';
const STAMP = /\[(\d{1,3}:\d{2}(?::\d{2})?)\]/g;

const TARGETS = {
  feishu: { name: '飞书', hosts: ['open.feishu.cn', 'open.larksuite.com'], size: 15000, hasSecret: true },
  dingtalk: { name: '钉钉', hosts: ['oapi.dingtalk.com'], size: 15000, hasSecret: true },
  wecom: { name: '企业微信', hosts: ['qyapi.weixin.qq.com'], size: 4096, hasSecret: false },
  slack: { name: 'Slack', hosts: ['hooks.slack.com'], size: 12000, hasSecret: false },
  webhook: { name: '自定义地址', hosts: [], size: 0, hasSecret: false },
};

const REASONS = {
  'feishu:19021': '签名不对，请检查签名密钥和电脑时间',
  'feishu:19022': '机器人设了 IP 白名单，这台电脑不在里面',
  'feishu:19024': '机器人设了关键词，请加上「会议纪要」',
  'dingtalk:310000': '没通过机器人的安全设置。请检查加签密钥，或把「会议纪要」加进关键词',
  'wecom:93000': '机器人地址不对，或机器人已被移除',
  'wecom:45009': '发得太频繁，请过一会儿再试',
};

function serviceName(target, secret = false) {
  return `hearlate-push-${target}${secret ? '-secret' : ''}`;
}

function envName(target, secret = false) {
  return `HEARLATE_PUSH_${target}${secret ? '_SECRET' : ''}`.toUpperCase();
}

function readSecret(keyStore, target, secret = false) {
  if (!keyStore) return '';
  if (typeof keyStore.getKey === 'function') {
    return keyStore.getKey(serviceName(target, secret), envName(target, secret)) || '';
  }
  return keyStore[serviceName(target, secret)] || '';
}

function readyTargets(keyStore) {
  return Object.entries(TARGETS).map(([id, info]) => ({
    id,
    name: info.name,
    hasSecret: info.hasSecret,
    ready: !!readSecret(keyStore, id, false),
    secretSaved: info.hasSecret ? !!readSecret(keyStore, id, true) : false,
  }));
}

function validateAddress(target, rawUrl) {
  const info = TARGETS[target];
  if (!info) throw Error('不支持发到这里');
  const url = String(rawUrl || '').trim();
  if (!url) {
    throw Error(target === 'webhook' ? '还没填自定义地址' : `还没填${info.name}的机器人地址`);
  }
  let parsed;
  try {
    parsed = new URL(url);
  } catch {
    throw Error('地址要以 https:// 开头');
  }
  const host = parsed.hostname || '';
  if (LOCAL_HOSTS.has(host)) return url;
  if (parsed.protocol !== 'https:' || !host || parsed.username || parsed.password) {
    throw Error('地址要以 https:// 开头');
  }
  if (info.hosts.length && !info.hosts.includes(host)) {
    throw Error(`这不是${info.name}的机器人地址`);
  }
  return url;
}

function fmtTime(sec) {
  const s = Math.max(0, Math.floor(Number(sec) || 0));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const r = s % 60;
  return h > 0
    ? `${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}:${String(r).padStart(2, '0')}`
    : `${String(m).padStart(2, '0')}:${String(r).padStart(2, '0')}`;
}

// t 按界面语言翻译，格式和 Mac 的 push.py 一致
const plain = (key, ...args) => args.reduce((text, arg, i) => text.replaceAll(`{${i}}`, () => arg), key);

function formatMessageText(meeting, target, t = plain) {
  const safe =
    target === 'slack'
      ? (s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;')
      : (s) => s.replaceAll('<', '＜');
  const lines = [t('{0}，时长 {1}', meeting.date || '', fmtTime(meeting.duration || 0))];
  for (const raw of String(meeting.summary || '').split(/\r?\n/)) {
    let line = raw.replace(STAMP, '').replaceAll('〔时间待核实〕', '').trimEnd();
    line = safe(line.replace(/\s{2,}/g, ' '));
    if (line.startsWith('#')) {
      const star = target === 'slack' ? '*' : '**';
      lines.push('', `${star}${line.replace(/^#+\s*/, '')}${star}`);
    } else {
      const m = line.match(BOX);
      if (m) lines.push(`- ${m[1] === ' ' ? '☐' : '☑'} ${m[2]}`);
      else if (line) lines.push(line);
    }
  }
  lines.push('', t(FOOT));
  return lines.join('\n');
}

function splitUtf8(text, maxBytes) {
  const out = [];
  let current = '';
  for (let line of String(text || '').split('\n')) {
    while (Buffer.byteLength(line, 'utf8') > maxBytes) {
      let cut = 0;
      let bytes = 0;
      for (const ch of line) {
        const b = Buffer.byteLength(ch, 'utf8');
        if (bytes + b > maxBytes) break;
        bytes += b;
        cut += ch.length;
      }
      if (cut === 0) cut = 1;
      if (current.trim()) out.push(current);
      out.push(line.slice(0, cut));
      current = '';
      line = line.slice(cut);
    }
    const joined = current ? `${current}\n${line}` : line;
    if (Buffer.byteLength(joined, 'utf8') > maxBytes) {
      if (current.trim()) out.push(current);
      current = line;
    } else {
      current = joined;
    }
  }
  if (current.trim()) out.push(current);
  return out.map((x) => x.replace(/^\n+|\n+$/g, '')).filter(Boolean);
}

function hmacSign(key, message) {
  return crypto.createHmac('sha256', key).update(message).digest('base64');
}

function buildPayload(target, url, secret, title, text) {
  switch (target) {
    case 'feishu': {
      const body = {
        msg_type: 'interactive',
        card: {
          schema: '2.0',
          header: { title: { tag: 'plain_text', content: title }, template: 'blue' },
          body: { elements: [{ tag: 'markdown', content: text }] },
        },
      };
      if (secret) {
        const now = String(Math.floor(Date.now() / 1000));
        body.timestamp = now;
        body.sign = hmacSign(`${now}\n${secret}`, '');
      }
      return { url, body };
    }
    case 'dingtalk': {
      let targetUrl = url;
      const body = {
        msgtype: 'markdown',
        markdown: { title, text: `### ${title}\n\n${text}` },
      };
      if (secret) {
        const now = String(Date.now());
        const sign = encodeURIComponent(hmacSign(secret, `${now}\n${secret}`));
        targetUrl += (targetUrl.includes('?') ? '&' : '?') + `timestamp=${now}&sign=${sign}`;
      }
      return { url: targetUrl, body };
    }
    case 'wecom':
      return { url, body: { msgtype: 'markdown', markdown: { content: text } } };
    case 'slack':
      return { url, body: { text } };
    default:
      throw Error('不支持发到这里');
  }
}

async function postJson(target, url, body) {
  const name = TARGETS[target].name;
  let res;
  try {
    res = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json; charset=utf-8' },
      body: JSON.stringify(body),
      redirect: 'error',
      signal: AbortSignal.timeout(20000),
    });
  } catch {
    throw Error(`连不上${name}，不确定有没有发出去，请先到群里看看`);
  }
  const raw = await res.text().catch(() => '');
  if (!res.ok) {
    if ([400, 401, 403, 404, 410].includes(res.status)) {
      throw Error(`${name}没有收下（HTTP ${res.status}），请检查地址`);
    }
    throw Error(`${name}没有收下（HTTP ${res.status}）`);
  }
  if (target === 'webhook' || target === 'slack') return;
  let reply;
  try {
    reply = JSON.parse(raw);
  } catch {
    return;
  }
  if (!reply || typeof reply !== 'object') return;
  const code = reply.code ?? reply.errcode ?? 0;
  if (code) {
    const reason = REASONS[`${target}:${code}`] || `错误码 ${code}`;
    throw Error(`${name}没有收下：${reason}`);
  }
}

async function sendToTarget(meeting, target, keyStore, { t = plain } = {}) {
  if (!TARGETS[target]) throw Error('不支持发到这里');
  if (!String(meeting.summary || '').trim()) throw Error('这场会议还没有纪要');
  const url = validateAddress(target, readSecret(keyStore, target, false));
  const name = meeting.name || meeting.id || t('未命名会议');

  if (target === 'webhook') {
    await postJson(target, url, {
      name,
      started: meeting.started || '',
      duration: meeting.duration || 0,
      language: meeting.language || 'auto',
      target_language: meeting.target_language || 'zh-Hans',
      summary: meeting.summary,
      todos: meeting.todos || [],
    });
    return 1;
  }

  const secret = readSecret(keyStore, target, true).trim();
  let title = t('{0} 会议纪要', name);
  if ((target === 'feishu' || target === 'dingtalk') && !title.includes('会议纪要')) {
    title = `${title} (会议纪要)`;
  }
  let text = formatMessageText(meeting, target, t);
  if (target === 'wecom' || target === 'slack') {
    const star = target === 'slack' ? '*' : '**';
    text = `${star}${title.replaceAll('<', '＜')}${star}\n${text}`;
  }
  let parts = splitUtf8(text, TARGETS[target].size);
  if (parts.length > MOST) {
    parts = [...parts.slice(0, MOST - 1), t('太长，后面的没有发，请在 Hearlate 里看。')];
  }
  for (let i = 0; i < parts.length; i++) {
    const head = parts.length > 1 ? t('{0}（{1}/{2}）', title, i + 1, parts.length) : title;
    const req = buildPayload(target, url, secret, head, parts[i]);
    try {
      await postJson(target, req.url, req.body);
    } catch (err) {
      if (i === 0) throw err;
      throw Error(`只发出去前 ${i} 条，共 ${parts.length} 条。${err.message}`);
    }
  }
  return parts.length;
}

module.exports = {
  TARGETS,
  serviceName,
  readyTargets,
  validateAddress,
  splitUtf8,
  buildPayload,
  sendToTarget,
};
