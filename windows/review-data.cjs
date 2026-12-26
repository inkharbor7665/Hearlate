'use strict';
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { pathToFileURL } = require('node:url');

function save(file, value) {
  fs.writeFileSync(file + '.tmp', JSON.stringify(value));
  fs.renameSync(file + '.tmp', file);
}
function profiles(file, update) {
  const current = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, 'utf8')) : [];
  if (!update) return current;
  const name = String(update.name || '')
    .trim()
    .slice(0, 80);
  if (!name) throw Error('请填写客户名称');
  const next = current.filter((item) => item.name !== name);
  if (!update.remove)
    next.push({
      name,
      terms: String(update.terms || '')
        .trim()
        .slice(0, 1200),
    });
  save(file, next);
  return next;
}
function read(root, list, { op, id, key, done }) {
  const meetings = list()
    .filter((item) => item.done)
    .map(({ id, name }) => ({
      id,
      name,
      date: id.slice(0, 4) + '/' + id.slice(4, 6) + '/' + id.slice(6, 8),
    }));
  if (op === 'list') return meetings;
  const entry = meetings.find((item) => item.id === id);
  if (!entry) throw Error('找不到会议');
  const at = (name) => path.join(root, id, name);
  const rows = JSON.parse(fs.readFileSync(at('翻译进度.json'), 'utf8'));
  const summary = fs.readFileSync(at('会议纪要.txt'), 'utf8').replace(/^\uFEFF/, '');
  const file = at('跟进.json');
  const completed = new Set(fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, 'utf8')) : []);
  const todos = [];
  let inside = false;
  for (const raw of summary.split(/\r?\n/)) {
    const line = raw.trim();
    if (/^#/.test(line)) {
      inside = /待办|承诺|行动项|下一步/.test(line);
      continue;
    }
    if (!/^[-*•]\s+\[[ xX]\]/.test(line) && !(inside && /^[-*•]\s+/.test(line))) continue;
    const t = line.match(/\[(\d+:\d\d:\d\d)\]/);
    const sec = t?.[1].split(':').reduce((a, n) => 60 * a + Number(n), 0);
    const text = line
      .replace(/^[-*•]\s+(?:\[[ xX]\]\s*)?/, '')
      .replace(/\[\d+:\d\d:\d\d\]/g, '')
      .trim();
    if (!text) continue;
    const id = crypto
      .createHash('sha256')
      .update(line + '|' + todos.length)
      .digest('hex');
    todos.push({
      id,
      text,
      done: completed.has(id),
      time: rows.some((r) => Math.floor(r.s) === sec) ? sec : null,
    });
  }
  if (op === 'mark' && typeof done === 'boolean' && todos.some((t) => t.id === key)) {
    if (done) completed.add(key);
    else completed.delete(key);
    save(file, [...completed]);
    return true;
  }
  if (op !== 'read') throw Error('操作无效');
  return {
    ...entry,
    rows,
    summary,
    todos,
    audio: fs.existsSync(at('录音.wav')) ? pathToFileURL(at('录音.wav')).href : null,
  };
}
module.exports = { profiles, read };
