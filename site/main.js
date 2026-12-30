'use strict';
// 一条字幕条贯穿前三屏。首屏和字幕屏循环播放示例会议，到了纪要屏从头播一遍，说一句，纪要就多一条。
const $ = (s) => document.querySelector(s);
const $$ = (s) => [...document.querySelectorAll(s)];

const film = $('.film');
const caption = $('.caption');
const say = $('.say');
const run = $('#run');
const fold = $('#fold');
const lines = $$('.lines li');
const last = lines.length - 1;
const calm = matchMedia('(prefers-reduced-motion: reduce)').matches;
const PACE = 3600; // 每句停留的毫秒数

let at = 0;
let lang = 'en';
let onMinutes = false;
let wanted = !calm; // 访客想不想让它自动播。系统开了「减少动态效果」就先不播
let finished = false; // 纪要已经完整播过一遍
let timer = 0;

const source = (line) => {
  const p = line.querySelector('.src');
  p.dataset.en ??= p.textContent;
  return p.getAttribute('data-' + lang.toLowerCase());
};

function icon(button, name, label) {
  button.querySelector('use').setAttribute('href', '#' + name);
  button.setAttribute('aria-label', label);
}

function drawCaption() {
  const line = lines[at];
  $('.now').textContent = line.querySelector('time').textContent;
  say.querySelector('.zh').replaceChildren(
    ...[...line.querySelector('.zh').childNodes].map((n) => n.cloneNode(true)),
  );
  const src = say.querySelector('.src');
  src.textContent = source(line);
  src.lang = lang;
  if (!calm) say.animate([{ opacity: 0 }, { opacity: 1 }], 300);
}

// 纪要显示到第几句。fresh 为真时，刚出现的那几条亮一下
function drawMinutes(upTo, fresh) {
  for (const el of $$('[data-at]')) {
    const n = Number(el.dataset.at);
    el.classList.toggle('on', n <= upTo);
    el.classList.toggle('new', fresh && n === upTo && !/^H4$/.test(el.tagName));
  }
}

function show(n) {
  at = n;
  drawCaption();
  if (onMinutes) drawMinutes(finished ? last : at, !finished);
}

function stop() {
  clearInterval(timer);
  timer = 0;
  film.classList.remove('playing');
  if (onMinutes && at === last) icon(run, 'again', '从头再播一遍');
  else icon(run, 'play', '播放字幕');
}

function play() {
  clearInterval(timer);
  timer = setInterval(step, PACE);
  film.classList.add('playing');
  icon(run, 'pause', '暂停字幕');
}

function step() {
  if (at < last) show(at + 1);
  else if (!onMinutes) show(0);
  if (onMinutes && at === last) {
    finished = true;
    stop();
  }
}

run.addEventListener('click', () => {
  if (timer) {
    wanted = false;
    stop();
    return;
  }
  wanted = true;
  if (onMinutes && (finished || at === last)) {
    finished = false;
    show(0);
  }
  play();
});

function setFolded(folded) {
  caption.classList.toggle('folded', folded);
  fold.setAttribute('aria-expanded', String(!folded));
  icon(fold, folded ? 'unhide' : 'hide', folded ? '展开字幕' : '收起字幕');
}
fold.addEventListener('click', () => setFolded(!caption.classList.contains('folded')));

// 换语言：字幕条上的三个按钮和字幕屏的三个人都能换
const speakers = $$('.langs button, .faces button');
for (const button of speakers) {
  button.addEventListener('click', () => {
    lang = button.value;
    film.dataset.lang = lang;
    for (const b of speakers) b.setAttribute('aria-pressed', String(b.value === lang));
    for (const line of lines) {
      const p = line.querySelector('.src');
      p.textContent = source(line);
      p.lang = lang;
    }
    drawCaption();
    if (timer) play(); // 换了语言，这一句重新计时
  });
}

// 字幕屏的几个开关，改的就是下面这条字幕。字幕收着时先展开，不然看不出变化
const SIZES = [0.85, 1, 1.2];
let size = 1;
function resize(by) {
  size += by;
  caption.style.setProperty('--k', SIZES[size]);
  caption.classList.toggle('big', size === 2);
  $('#smaller').disabled = size === 0;
  $('#bigger').disabled = size === 2;
  setFolded(false);
}
$('#smaller').addEventListener('click', () => resize(-1));
$('#bigger').addEventListener('click', () => resize(1));

function flip(button) {
  const on = button.getAttribute('aria-pressed') !== 'true';
  button.setAttribute('aria-pressed', String(on));
  setFolded(false);
  return on;
}
$('#compact').addEventListener('click', (e) => caption.classList.toggle('compact', flip(e.currentTarget)));
$('#marks').addEventListener('click', (e) => caption.classList.toggle('plain', !flip(e.currentTarget)));

// 数据去向：三种用法切着看
function showWay(way) {
  for (const b of $$('.ways button')) b.setAttribute('aria-pressed', String(b.value === way));
  for (const el of $$('[data-way]')) el.classList.toggle('on', el.dataset.way === way);
}
for (const b of $$('.ways button')) b.addEventListener('click', () => showWay(b.value));

// 另外两个人的首屏画面，等页面加载完再取
function addPicture(code, name, alt) {
  const picture = $('.pic picture').cloneNode(true);
  picture.dataset.for = code;
  const img = picture.querySelector('img');
  img.removeAttribute('fetchpriority');
  img.alt = alt;
  picture.querySelector('source').srcset = `img/${name}-narrow.webp`;
  img.src = `img/${name}.webp`;
  $('.pic').append(picture);
}
addEventListener('load', () => {
  addPicture('es', 'a2', '一位留灰白胡子的男士对着电脑开视频会，摊开一只手');
  addPicture('pt-BR', 'a3', '一位戴圆框眼镜的人拿着铅笔，对着电脑开视频会');
});

function enterMinutes() {
  if (onMinutes) return;
  onMinutes = true;
  if (!wanted) finished = true; // 不自动播的人直接看到完整纪要
  show(finished ? last : 0);
  if (finished) stop();
  else play();
}

function leaveMinutes() {
  if (!onMinutes) return;
  onMinutes = false;
  if (wanted) play();
  else stop();
}

document.documentElement.classList.add('js');
showWay('free');
lines.forEach(source); // 换语言前先记下英语原文
drawMinutes(calm ? last : 0, false);
if (wanted) play();
else stop();

new IntersectionObserver(([e]) => e.isIntersecting && enterMinutes(), { threshold: 0.45 }).observe($('.mins'));
const loops = new IntersectionObserver((seen) => seen.some((e) => e.isIntersecting) && leaveMinutes(), { threshold: 0.6 });
loops.observe($('.hero'));
loops.observe($('.faces'));
