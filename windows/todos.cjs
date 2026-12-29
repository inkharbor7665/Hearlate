'use strict';
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');

// 与 meeting_translate/todos.py 对齐的全局待办解析与勾选。
// 纪要里的「- [ ]」/「- [x]」即唯一真源；旧纪要按小节标题识别并在勾选时补齐方框。

const BOX = /^\s*[-*•]\s+\[([ xX])\]\s+(.+)$/;
const ITEM = /^\s*[-*•]\s+(.+)$/;
const STAMP = /\[(\d{1,3}:\d{2}(?::\d{2})?)\]/g;
const HEADING =
  /要做的事|待办|行动项|下一步|约定的事|接下来的计划|布置的作业|\b(?:action items?|next steps?|to-?dos?|tasks)\b|\b(?:pr[oó]ximos pasos|siguientes pasos|tareas|elementos de acci[oó]n|puntos de acci[oó]n|acciones a seguir|plan de acci[oó]n)\b|\b(?:pr[oó]ximos passos|tarefas|pend[eê]ncias|itens de a[cç][aã]o|pontos de a[cç][aã]o|a[cç][oõ]es a tomar|plano de a[cç][aã]o)\b/i;

function parseSeconds(stampText) {
  const parts = String(stampText || '')
    .split(':')
    .map(Number);
  if (parts.some((n) => !Number.isFinite(n))) return null;
  if (parts.length === 3) return parts[0] * 3600 + parts[1] * 60 + parts[2];
  if (parts.length === 2) return parts[0] * 60 + parts[1];
  return null;
}

function extractLines(summary) {
  const lines = String(summary || '').split(/\r?\n/);
  const boxes = [];
  for (let i = 0; i < lines.length; i++) {
    const m = lines[i].match(BOX);
    if (m) boxes.push([i, m[1] !== ' ', m[2].trim()]);
  }
  if (boxes.length) return boxes;
  const found = [];
  let inside = false;
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    if (line.trimStart().startsWith('#')) {
      inside = HEADING.test(line);
    } else if (inside) {
      const m = line.match(ITEM);
      if (m) found.push([i, false, m[1].trim()]);
    }
  }
  return found;
}

function keyedLines(summary) {
  const seen = new Map();
  const out = [];
  for (const [lineIdx, done, text] of extractLines(summary)) {
    const key = crypto.createHash('sha256').update(text, 'utf8').digest('hex').slice(0, 10);
    const count = (seen.get(key) || 0) + 1;
    seen.set(key, count);
    out.push([lineIdx, count > 1 ? `${key}-${count}` : key, done, text]);
  }
  return out;
}

function applySpeakerNames(text, speakers) {
  if (!speakers || typeof speakers !== 'object') return text;
  let out = text;
  for (const [raw, real] of Object.entries(speakers)) {
    if (raw && real && raw !== real) out = out.replaceAll(raw, real);
  }
  return out;
}

function todosOfSummary(summary, speakers = {}) {
  const items = [];
  for (const [, id, done, text] of keyedLines(summary)) {
    const match = text.match(/\[(\d{1,3}:\d{2}(?::\d{2})?)\]/);
    const clean = applySpeakerNames(
      text.replace(STAMP, '').replaceAll('〔时间待核实〕', '').replace(/\s+/g, ' ').trim(),
      speakers,
    );
    const when = match ? parseSeconds(match[1]) : null;
    items.push({ id, text: clean, done, time: when });
  }
  return items;
}

function todosOfMeeting(dir) {
  const sumFile = path.join(dir, '会议纪要.txt');
  const metaFile = path.join(dir, 'meeting.json');
  if (!fs.existsSync(sumFile)) return [];
  const summary = fs.readFileSync(sumFile, 'utf8').replace(/^\uFEFF/, '');
  const meta = fs.existsSync(metaFile) ? JSON.parse(fs.readFileSync(metaFile, 'utf8')) : {};
  return todosOfSummary(summary, meta.speakers || {});
}

function allTodos(root, listFn, { days = 0, includeDone = false } = {}) {
  const cutoff = days > 0 ? Date.now() - days * 86400 * 1000 : 0;
  const out = [];
  for (const item of listFn()) {
    if (!item.done) continue;
    const dir = path.join(root, item.id);
    const metaFile = path.join(dir, 'meeting.json');
    let started = '';
    try {
      started = JSON.parse(fs.readFileSync(metaFile, 'utf8')).start || '';
    } catch {}
    if (cutoff && started) {
      const ts = Date.parse(started);
      if (Number.isFinite(ts) && ts < cutoff) continue;
    }
    for (const todo of todosOfMeeting(dir)) {
      if (includeDone || !todo.done) {
        out.push({
          meetingId: item.id,
          meetingName: item.name || item.id,
          started,
          ...todo,
        });
      }
    }
  }
  return out;
}

function markTodos(dir, keys, done = true, onRewrite = null) {
  const sumFile = path.join(dir, '会议纪要.txt');
  if (!fs.existsSync(sumFile)) throw Error('这场会议还没有纪要');
  const summary = fs.readFileSync(sumFile, 'utf8').replace(/^\uFEFF/, '');
  const lines = summary.split(/\r?\n/);
  const items = keyedLines(summary);
  const keySet = new Set(Array.isArray(keys) ? keys : [keys]);
  const validIds = new Set(items.map((x) => x[1]));
  if (!keySet.size || ![...keySet].every((k) => validIds.has(k))) {
    throw Error('纪要改过了，请刷新待办后再试');
  }
  for (const [lineIdx, id, was, text] of items) {
    const indent = lines[lineIdx].slice(0, lines[lineIdx].length - lines[lineIdx].trimStart().length);
    const mark = (keySet.has(id) ? !!done : was) ? 'x' : ' ';
    lines[lineIdx] = `${indent}- [${mark}] ${text}`;
  }
  const updated = lines.join('\n');
  fs.writeFileSync(sumFile + '.tmp', '\ufeff' + updated);
  fs.renameSync(sumFile + '.tmp', sumFile);
  if (typeof onRewrite === 'function') onRewrite(updated);
  return todosOfMeeting(dir);
}

module.exports = {
  BOX,
  HEADING,
  todosOfSummary,
  todosOfMeeting,
  allTodos,
  markTodos,
};
