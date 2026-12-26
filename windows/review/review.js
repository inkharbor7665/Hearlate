'use strict';
const by = (id) => document.getElementById(id);
const handler = window.webkit?.messageHandlers?.review;
const request = (op, id, extra = {}) =>
  handler ? handler.postMessage({ op, id, ...extra }) : window.review({ op, id, ...extra });
const demo = !handler && !window.review;
const audio = new Audio();
let catalog = [],
  shown = [],
  tab = '全文',
  generation = 0,
  turn = 0,
  timer,
  run = 0,
  playing = false,
  current;
const stamp = (t) =>
  [...(t >= 3600 ? [Math.floor(t / 3600)] : []), Math.floor(t / 60) % 60, Math.floor(t % 60)]
    .map((n) => String(n).padStart(2, '0'))
    .join(':');
function node(tag, text, cls) {
  const e = document.createElement(tag);
  if (text != null) e.textContent = text;
  if (cls) e.className = cls;
  return e;
}
function action(text, fn, cls) {
  const b = node('button', text, cls);
  b.onclick = fn;
  return b;
}
function report(msg = '') {
  by('error').hidden = !msg;
  by('error').textContent = msg;
}
function highlight(text, cls) {
  const p = node('p', null, cls);
  for (const piece of text.split(
    /((?:R\$|US\$|USD|EUR|BRL|€)?\s*\d+(?:[.,/-]\d+)*(?:\s*(?:吨|公斤|美元|雷亚尔|件|箱|日|月|kg|%|％))?)/gi,
  )) {
    p.append(/\d/.test(piece) ? node('mark', piece) : piece);
  }
  return p;
}
function pause() {
  clearTimeout(timer);
  run++;
  playing = false;
  if (demo) window.speechSynthesis?.cancel();
  by('play').textContent = '继续播放';
  audio.pause();
  if (handler && !by('recording').hidden) request('stop', '').catch(() => {});
  by('recording').hidden = true;
}
function caption(i) {
  const m = current,
    row = m.rows[i];
  turn = i;
  by('original').textContent = row.text;
  by('caption').textContent = row.zh;
  by('speaker').textContent = row.who + ' · ' + m.name;
  by('clock').textContent = stamp(row.s);
  by('prev').disabled = i === 0;
  by('next').disabled = i === m.rows.length - 1;
  by('timeline').replaceChildren(
    ...m.rows.map((r, n) => {
      const b = action('', () => play(m, n), n <= i ? 'past' : '');
      b.setAttribute('aria-label', '播放第 ' + (n + 1) + ' 句，' + stamp(r.s));
      return b;
    }),
  );
  for (const el of document.querySelectorAll('article[data-key]'))
    el.classList.toggle('selected', el.dataset.key === m.id + '-' + i);
}
function play(m, i) {
  pause();
  current = m;
  caption(i);
  const serial = run;
  playing = true;
  by('play').textContent = '暂停';
  const row = m.rows[i],
    synth = window.speechSynthesis;
  let finished = false;
  const next = () => {
    if (serial !== run || finished) return;
    finished = true;
    clearTimeout(timer);
    if (i + 1 === m.rows.length) {
      playing = false;
      by('play').textContent = '重新播放';
      return;
    }
    timer = setTimeout(() => play(m, i + 1), 400);
  };
  const silent = () => {
    if (serial !== run || finished) return;
    by('voice').textContent = '未检测到本机语音，播放字幕';
    clearTimeout(timer);
    timer = setTimeout(next, 1000 * (m.rows[i + 1]?.s - row.s || 5));
  };
  // 不使用在线语音服务，声音不可用时仍能逐句浏览。
  const voices = synth?.getVoices().filter((v) => v.localService) || [];
  const voice =
    voices.find((v) => /^pt[-_]BR/i.test(v.lang)) ||
    voices.find((v) => /^pt/i.test(v.lang)) ||
    voices.find((v) => /^zh/i.test(v.lang));
  if (!voice) return silent();
  const zh = /^zh/i.test(voice.lang);
  by('voice').textContent = zh ? '本机朗读译文' : '本机朗读葡语原句';
  const speech = new SpeechSynthesisUtterance(zh ? row.zh : row.text);
  speech.voice = voice;
  speech.lang = voice.lang;
  speech.onend = next;
  speech.onerror = silent;
  timer = setTimeout(next, 15000);
  synth.speak(speech);
}
async function seek(m, sec) {
  if (demo) {
    const i = m.rows.findIndex((r) => Math.floor(r.s) === Math.floor(sec));
    if (i < 0) return;
    play(m, i);
    by('demo').scrollIntoView({ block: 'nearest' });
    return;
  }
  pause();
  report();
  const serial = run;
  try {
    if (handler) await request('play', m.id, { sec });
    else {
      if (!m.audio) throw Error();
      if (audio.src !== m.audio) audio.src = m.audio;
      audio.currentTime = sec;
      await audio.play();
    }
    if (serial !== run) return;
    by('playing').textContent = m.name + ' · ' + stamp(sec);
    by('recording').hidden = false;
  } catch {
    if (serial === run) report('录音不可用。可以对照下方原句核实。');
  }
}
audio.onended = pause;
function timeLink(m, sec) {
  const b = action('▶ ' + stamp(sec), () => seek(m, sec), 'stamp');
  b.title = '回听 ' + m.name;
  return b;
}
function transcript(m, row, i) {
  const article = node('article');
  article.dataset.key = m.id + '-' + i;
  const line = node('div', null, 'line');
  line.append(timeLink(m, row.s), node('span', row.who));
  const warn = Trade.warning(row);
  if (warn) line.append(node('strong', warn, 'warning'));
  article.append(line, highlight(row.text, row.zh && row.zh !== row.text ? 'source' : ''));
  if (row.zh && row.zh !== row.text) article.append(highlight(row.zh));
  return article;
}
function task(m, item) {
  const wrap = node('div', null, 'task'),
    label = node('label'),
    box = node('input');
  box.type = 'checkbox';
  box.checked = item.done;
  label.append(box, item.text);
  wrap.append(label);
  if (item.time != null && m.rows.some((r) => Math.floor(r.s) === item.time))
    wrap.append(timeLink(m, item.time));
  box.onchange = async () => {
    box.disabled = true;
    report();
    const done = box.checked;
    try {
      if (!demo) await request('mark', m.id, { key: item.id, done });
      item.done = done;
    } catch {
      report('保存待办失败，请重新打开这场会议。');
    } finally {
      render();
    }
  };
  return wrap;
}
function entry(m, line) {
  const article = node('article');
  if (line.startsWith('#')) article.append(node('h3', line.replace(/^#+\s*/, '')));
  else {
    const t = line.replace(/^[-*•]\s*/, '');
    let from = 0;
    for (const match of t.matchAll(/\[(\d{1,3}:\d{2}(?::\d{2})?)\]/g)) {
      const sec = match[1].split(':').reduce((a, n) => 60 * a + Number(n), 0);
      article.append(t.slice(from, match.index));
      article.append(
        m.rows.some((r) => Math.floor(r.s) === sec) ? timeLink(m, sec) : '〔时间待核实〕',
      );
      from = match.index + match[0].length;
    }
    article.append(t.slice(from));
  }
  return article;
}
function render() {
  const tabs = ['全文', ...Object.keys(Trade.topics), '纪要', '待办'];
  by('tabs').replaceChildren(
    ...tabs.map((name) => {
      const b = action(name, () => {
        tab = name;
        render();
      });
      b.setAttribute('aria-pressed', String(name === tab));
      return b;
    }),
  );
  const textMode = tab !== '纪要' && tab !== '待办';
  by('flag').hidden = !textMode;
  by('find').placeholder = textMode ? '搜索所选会议的原文和译文' : '搜索所选会议的' + tab;
  const words = by('find').value.trim().toLowerCase().split(/\s+/);
  const match = (text) => words.every((w) => text.toLowerCase().includes(w));
  let total = 0;
  by('columns').replaceChildren(
    ...shown.map((m) => {
      const section = node('section'),
        head = node('div', m.name, 'heading'),
        body = node('div', null, 'content');
      head.append(node('small', m.date));
      section.append(head, body);
      if (tab === '待办') {
        for (const todo of m.todos) if (match(todo.text)) body.append(task(m, todo));
      } else if (tab === '纪要') {
        for (const line of m.summary.split(/\r?\n/))
          if (line.trim() && match(line)) body.append(entry(m, line));
      } else {
        m.rows.forEach((r, i) => {
          const text = r.text + ' ' + (r.zh || '');
          if (!match(text) || (Trade.topics[tab] && !Trade.topics[tab].test(text))) return;
          if (by('only').checked && !Trade.warning(r)) return;
          body.append(transcript(m, r, i));
        });
      }
      total += body.childElementCount;
      if (!body.childElementCount)
        body.append(node('div', tab === '待办' ? '没有匹配的待办' : '没有匹配的内容', 'empty'));
      return section;
    }),
  );
  by('result').textContent =
    shown.length +
    ' 场会议 · ' +
    total +
    ' 条' +
    (tab === '待办'
      ? ' · ' + shown.flatMap((m) => m.todos).filter((t) => !t.done).length + ' 项未完成'
      : '');
  if (demo && current) caption(turn);
}
async function load() {
  pause();
  report();
  const id = ++generation;
  const primary = by('main').value,
    second = by('other').value;
  by('other').replaceChildren(
    new Option('不对比', ''),
    ...catalog.filter((m) => m.id !== primary).map(option),
  );
  if (second !== primary) by('other').value = second;
  const ids = [primary, by('other').value].filter(Boolean);
  by('columns').replaceChildren();
  by('result').textContent = '正在读取…';
  shown = [];
  try {
    const rows = await Promise.all(
      ids.map((key) => (demo ? samples.find((m) => m.id === key) : request('read', key))),
    );
    if (id !== generation) return;
    shown = rows;
    if (demo) {
      current = shown[0];
      turn = 0;
      by('play').textContent = '播放示例';
      by('voice').textContent = '';
    }
    render();
  } catch {
    if (id === generation) {
      report('无法读取记录，请确认会议文件仍在原位置。');
      by('result').textContent = '';
    }
  }
}
const option = (m) => new Option(m.name + ' · ' + m.date, m.id);
async function init() {
  if (demo) {
    by('demo').hidden = false;
    by('mode').textContent = '示例会议';
    by('scope').textContent = '本机体验 · 不保存';
    window.speechSynthesis?.getVoices();
    catalog = samples;
  } else {
    by('scope').textContent = '本机核对 · 不上传';
    catalog = await request('list', '');
    tab = '报价与数量';
  }
  if (!catalog.length) {
    report('没有已整理的会议。');
    return;
  }
  by('main').replaceChildren(...catalog.map(option));
  if (demo) by('other').replaceChildren(option(catalog[1]));
  by('main').onchange = by('other').onchange = load;
  by('only').onchange = by('find').oninput = render;
  by('play').onclick = () =>
    playing ? pause() : play(current, by('play').textContent === '重新播放' ? 0 : turn);
  by('next').onclick = () => play(current, Math.min(turn + 1, current.rows.length - 1));
  by('prev').onclick = () => play(current, Math.max(turn - 1, 0));
  by('stop').onclick = pause;
  window.addEventListener('pagehide', pause);
  await load();
}
init().catch(() => report('无法载入会议。请关闭后重试。'));
