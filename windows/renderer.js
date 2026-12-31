'use strict';
const $ = (id) => document.getElementById(id);
const api = window.meeting;

let micLink = null;
let micSource = null;
let quiet = false;
let desktop;
let ctx;
let node;
let stopAck;
let interval;
let meeting = false;
let active = false;
let started = 0;
let mode = 'normal';
let last = '';
let hasDraft = false;
let heard = false;
let shareHidden = false;
let appConfig = {
  ui_language: 'zh-Hans',
  language: 'auto',
  target_language: 'zh-Hans',
  live_asr: 'xai',
  final_asr: 'xai',
  chat_provider: 'xai',
  fallback_provider: '',
  hide_numbers: false,
  diarize: false,
  live_minutes: true,
  caption_calibration: true,
  ai_term_correction: true,
  caption_size: 22,
  caption_opacity: 90,
  caption_original: true,
  caption_highlight: true,
  hide_from_share: false,
  exports: ['srt', 'md'],
  replacements: {},
  summary_template: 'general',
  auto_title: true,
  notes_dir: '',
  check_updates: true,
  meeting_mode: 'online',
};
let appCatalog = null;
let appTemplates = [];
let appMeetings = [];
let pushTargets = [];
let savedKeySet = new Set();
let i18nTable = {};
let liveMinutesState = null;
let liveNotes = [];
let checkedLiveTodos = new Set();
let exportTargetId = null;
let currentDetail = null;
let lastDraft = null;
let pendingUpdateVer = null;
let quickProviders = [];
let quickCurrent = null;
let quickPicked = '';
const logNodes = new Map();

const t = (key, ...args) =>
  args.reduce((text, arg, i) => text.replaceAll(`{${i}}`, () => String(arg ?? '')), i18nTable[key] ?? key);
const labelSep = () => (t('：') === '：' ? '：' : ': ');
// 会议默认名和默认发言人是中文存的，只在显示时换语言。用户自己起的名字不动。
const meetingName = (name) => (name === '未命名会议' ? t('未命名会议') : name);
const speakerName = (who) =>
  String(who || '').replace(/^(对方|我（疑似回声）|我|发言人)(?= \d+$|$)/, (word) => t(word));

// 页面里写死的中文在启动时全部收集一遍，换语言时按原文重新翻。新加的文字不用另外标记。
const staticTexts = [];
{
  const hasChinese = /[\u4e00-\u9fff]/;
  const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  while (walker.nextNode()) {
    const el = walker.currentNode;
    if (hasChinese.test(el.data) && !el.parentElement.closest('[data-lang-name]')) {
      const [, head, key, tail] = el.data.match(/^(\s*)([\s\S]*?)(\s*)$/);
      const clean = key.replace(/\s*\n\s*/g, ' ');
      staticTexts.push(() => (el.data = head + t(clean) + tail));
    }
  }
  for (const attr of ['placeholder', 'title', 'aria-label']) {
    for (const el of document.querySelectorAll(`[${attr}]`)) {
      const key = el.getAttribute(attr);
      if (hasChinese.test(key)) staticTexts.push(() => el.setAttribute(attr, t(key)));
    }
  }
}

function applyI18n(lang) {
  document.documentElement.lang = lang === 'zh-Hans' ? 'zh-CN' : lang;
  for (const apply of staticTexts) apply();
}

function note(msg = '') {
  $('message').hidden = !msg;
  $('message').textContent = msg;
}

// Electron 不支持 prompt()。取消返回 null。给了 options 就从里面选，格式是 [[文字, 值]]
function askText(label, value = '', options = null) {
  const field = $(options ? 'askSelect' : 'askInput');
  $('askLabel').textContent = label;
  $('askInput').hidden = !!options;
  $('askSelect').hidden = !options;
  if (options) field.replaceChildren(...options.map(([text, v]) => new Option(text, v)));
  field.value = value;
  $('askDlg').returnValue = 'cancel';
  return new Promise((resolve) => {
    $('askDlg').onclose = () =>
      resolve($('askDlg').returnValue === 'ok' ? field.value.trim() : null);
    $('askDlg').showModal();
    field.focus();
  });
}
const optionsOf = (id) => [...$(id).options].map((o) => [o.text, o.value]);

function show(sel) {
  note();
  $('demo').hidden = sel === 'working';
  $('overlay').hidden = sel !== 'overlay';
  $('home').hidden = sel === 'overlay';
  $('topNav').hidden = !active || sel === 'onboard' || sel === 'working' || sel === 'overlay';
  for (const id of ['setup', 'onboard', 'settings', 'working', 'library', 'todos']) {
    $(id).hidden = id !== sel;
  }
  for (const btn of document.querySelectorAll('.nav-btn')) {
    btn.classList.toggle('active', btn.dataset.view === sel);
  }
}

function highlight(target, txt) {
  const el = $(target);
  el.replaceChildren();
  if (!appConfig.caption_highlight) {
    el.textContent = String(txt);
    el.scrollTop = el.scrollHeight;
    return;
  }
  for (const part of String(txt).split(
    /((?:R\$|US\$|USD|BRL|EUR|GBP|￥|\$|€|£)?\s*\d+(?:[.,:/-]\d+)*(?:\s*(?:%|％|吨|公斤|千克|毫克|克|万元|美元|雷亚尔|元|年|月|日|kg|mg|g\/t|ppm|FTU|tons?))?)/gi,
  )) {
    if (/\d/.test(part)) {
      const tag = document.createElement('mark');
      tag.textContent = part;
      el.append(tag);
    } else {
      el.append(part);
    }
  }
  el.scrollTop = el.scrollHeight;
}

function applyCaptionAppearance() {
  $('current').style.fontSize = (appConfig.caption_size || 22) + 'px';
  const alpha = Math.round(((appConfig.caption_opacity || 90) / 100) * 255)
    .toString(16)
    .padStart(2, '0');
  $('overlay').style.background = `linear-gradient(116deg, #142d32${alpha}, #101723${alpha} 72%)`;
  $('source').style.display = appConfig.caption_original === false ? 'none' : '';
}

function resetCaption() {
  last = '';
  hasDraft = false;
  heard = false;
  quiet = false;
  mode = 'normal';
  liveMinutesState = null;
  liveNotes = [];
  checkedLiveTodos = new Set();
  logNodes.clear();
  $('log').replaceChildren();
  $('notesList').replaceChildren();
  $('assistOutput').textContent = '';
  $('liveMinutesBody').textContent = t('收到几句字幕后会自动生成实时摘要、议题、结论和待办。');
  $('drawer').hidden = true;
  $('log').hidden = false;
  switchDrawerTab('log');
  $('overlay').classList.remove('slim');
  $('compact').textContent = t('精简');
  $('history').textContent = t('回看') + ' ↗';
  $('last').textContent = '';
  $('current').textContent = t('正在听对方说话…');
  $('source').textContent = '';
  const targetLabel = $('targetLang').selectedOptions[0]?.text || t('中文');
  $('language').textContent = ($('lang').selectedOptions[0]?.text || t('自动识别')) + ' → ' + targetLabel;
  $('liveLang').hidden = true;
  $('liveLang').value = $('lang').value;
  $('state').textContent = t('连接中');
  $('clock').textContent = '00:00';
  $('liveMinAuto').checked = appConfig.live_minutes !== false;
  applyCaptionAppearance();
}

function time(s) {
  const n = Math.max(0, Math.floor(s || 0));
  return [Math.floor(n / 60), n % 60].map((x) => String(x).padStart(2, '0')).join(':');
}

function formatBytes(bytes) {
  const n = Number(bytes) || 0;
  if (n < 1024 * 1024) return Math.round(n / 1024) + ' KB';
  if (n < 1024 * 1024 * 1024) return (n / (1024 * 1024)).toFixed(1) + ' MB';
  return (n / (1024 * 1024 * 1024)).toFixed(2) + ' GB';
}

function populateCatalogControls() {
  if (!appCatalog) return;
  const langName = (l) => l.label || l.name;

  const curLang = $('lang').value || appConfig.language || 'auto';
  const curTarget = $('targetLang').value || appConfig.target_language || 'zh-Hans';

  $('lang').replaceChildren(
    new Option(t('自动识别'), 'auto'),
    ...appCatalog.languages.map((l) => new Option(langName(l), l.code)),
  );
  $('lang').value = curLang;

  $('liveLang').replaceChildren(
    new Option(t('自动识别'), 'auto'),
    ...appCatalog.languages.map((l) => new Option(langName(l), l.code)),
  );
  $('liveLang').value = curLang;

  $('targetLang').replaceChildren(
    new Option(t('简体中文'), 'zh-Hans'),
    new Option(t('繁体中文'), 'zh-Hant'),
    ...appCatalog.languages.filter((l) => l.code !== 'zh').map((l) => new Option(langName(l), l.code)),
  );
  $('targetLang').value = curTarget;

  const speechEntries = Object.entries(appCatalog.speech);
  $('cfgLiveAsr').replaceChildren(...speechEntries.map(([id, p]) => new Option(t(p.name), id)));
  $('cfgFinalAsr').replaceChildren(...speechEntries.map(([id, p]) => new Option(t(p.name), id)));

  const chatEntries = Object.entries(appCatalog.chat);
  $('cfgChatProvider').replaceChildren(...chatEntries.map(([id, p]) => new Option(t(p.name), id)));
  $('cfgFallbackProvider').replaceChildren(
    new Option(t('无'), ''),
    ...chatEntries.map(([id, p]) => new Option(t(p.name), id)),
  );

  if (appTemplates.length) {
    $('cfgTemplate').replaceChildren(...appTemplates.map((tpl) => new Option(`${t(tpl.name)} — ${t(tpl.description)}`, tpl.id)));
    $('detailTemplateSel').replaceChildren(...appTemplates.map((tpl) => new Option(t(tpl.name), tpl.id)));
  }
}

function renderPushBadges() {
  const box = $('pushBadges');
  box.replaceChildren();
  for (const tgt of pushTargets) {
    const pill = document.createElement('span');
    pill.className = 'pill' + (tgt.ready ? ' ok' : '');
    pill.textContent = t(tgt.name) + (tgt.ready ? ' ✓' : '');
    box.append(pill);
  }
  const selected = $('pushTargetSel').value;
  $('pushSecretRow').hidden = !['feishu', 'dingtalk'].includes(selected);
}

function syncSettingsForm() {
  populateCatalogControls();
  $('uiLangQuick').value = appConfig.ui_language === 'auto' ? 'zh-Hans' : appConfig.ui_language || 'zh-Hans';
  $('meetingMode').value = appConfig.meeting_mode || 'online';
  updateMeetingModeControls();

  $('cfgLiveAsr').value = appConfig.live_asr || 'xai';
  $('cfgFinalAsr').value = appConfig.final_asr || 'xai';
  $('cfgSttLiveModel').value = appConfig.stt_live_model || '';
  $('cfgSttModel').value = appConfig.stt_model || '';
  $('cfgSttBaseUrl').value = appConfig.stt_base_url || '';
  $('cfgDiarize').checked = !!appConfig.diarize;

  $('cfgChatProvider').value = appConfig.chat_provider || 'xai';
  $('cfgLiveModel').value = appConfig.live_model || '';
  $('cfgFinalModel').value = appConfig.final_model || '';
  $('cfgSummaryModel').value = appConfig.summary_model || '';
  $('cfgChatBaseUrl').value = appConfig.chat_base_url || '';
  $('cfgFallbackProvider').value = appConfig.fallback_provider || '';
  $('cfgFallbackModel').value = appConfig.fallback_model || '';
  $('cfgHideNumbers').checked = !!appConfig.hide_numbers;

  $('cfgLiveMinutes').checked = appConfig.live_minutes !== false;
  $('cfgCalibration').checked = appConfig.caption_calibration !== false;
  $('cfgTermCorrection').checked = appConfig.ai_term_correction !== false;
  $('cfgCaptionOriginal').checked = appConfig.caption_original !== false;
  $('cfgCaptionHighlight').checked = appConfig.caption_highlight !== false;
  $('cfgHideFromShare').checked = !!appConfig.hide_from_share;
  $('cfgCaptionSize').value = appConfig.caption_size || 22;
  $('captionSizeVal').textContent = $('cfgCaptionSize').value;
  $('cfgCaptionOpacity').value = appConfig.caption_opacity || 90;
  $('captionOpacityVal').textContent = $('cfgCaptionOpacity').value;

  $('cfgContext').value = appConfig.meeting_context || '';
  $('cfgVocabulary').value = appConfig.vocabulary || '';
  $('cfgUiLang').value = appConfig.ui_language || 'zh-Hans';
  if (appTemplates.length) $('cfgTemplate').value = appConfig.summary_template || 'general';
  $('cfgAutoTitle').checked = appConfig.auto_title !== false;
  $('cfgNotesDir').value = appConfig.notes_dir || '';
  $('cfgCheckUpdates').checked = appConfig.check_updates !== false;
  $('cfgRecordHotkey').value = appConfig.record_hotkey || '';
  $('cfgMarkHotkey').value = appConfig.mark_hotkey || '';

  const exSet = new Set(appConfig.exports || ['srt', 'md']);
  for (const box of $('exportChecks').querySelectorAll('input[type=checkbox]')) {
    box.checked = exSet.has(box.value);
  }
  renderReplacements();
  renderPushBadges();
  updateProviderHints();
}

function updateProviderHints() {
  if (!appCatalog) return;
  const sp = appCatalog.speech[$('cfgLiveAsr').value];
  const cp = appCatalog.chat[$('cfgChatProvider').value];
  $('speechKeyUrl').hidden = !sp?.key_url;
  $('chatKeyUrl').hidden = !cp?.key_url;
  if (sp) {
    const has = sp.key_optional || savedKeySet.has(sp.key_service);
    $('speechKeyStatus').className = 'status-line';
    $('speechKeyStatus').textContent = sp.key_optional
      ? t('无需密钥')
      : has
        ? t('已保存 {0} 密钥', t(sp.name))
        : t('尚未保存 {0} 密钥', t(sp.name));
  }
  if (cp) {
    const has = cp.key_optional || savedKeySet.has(cp.key_service);
    $('chatKeyStatus').className = 'status-line';
    $('chatKeyStatus').textContent = cp.key_optional
      ? t('本机或自定义服务（密钥可选）')
      : has
        ? t('已保存 {0} 密钥', t(cp.name))
        : t('尚未保存 {0} 密钥', t(cp.name));
  }
}

function renderReplacements() {
  const list = $('replacementsList');
  list.replaceChildren();
  const entries = Object.entries(appConfig.replacements || {});
  if (!entries.length) {
    const empty = document.createElement('small');
    empty.textContent = t('暂无改错词');
    list.append(empty);
    return;
  }
  for (const [wrong, right] of entries) {
    const row = document.createElement('div');
    row.className = 'rep-item';
    const txt = document.createElement('span');
    txt.textContent = `${wrong} → ${right}`;
    const del = document.createElement('button');
    del.className = 'text';
    del.textContent = t('删除');
    del.onclick = () => {
      delete appConfig.replacements[wrong];
      renderReplacements();
    };
    row.append(txt, del);
    list.append(row);
  }
}

function updateMeetingModeControls() {
  const inPerson = $('meetingMode').value === 'in_person';
  if (inPerson) $('mic').checked = true;
  $('mic').disabled = inPerson;
}

function renderUpdateBanner(ver) {
  pendingUpdateVer = ver || null;
  $('updateBanner').hidden = !pendingUpdateVer;
  if (pendingUpdateVer) {
    $('updateText').textContent = t('发现 Hearlate 新版本 v{0}，可在 GitHub 下载更新。', pendingUpdateVer);
  }
}

async function refreshStorageInfo() {
  const res = await api.cmd('storageList');
  if (!res?.ok || !Array.isArray(res.meetings)) return;
  $('storageSummary').textContent = t('已保存 {0} 场录音，共占 {1}', res.meetings.length, formatBytes(res.bytes));
}

async function home(msg = '', targetView = null) {
  await api.cmd('size', 'home');
  const data = await api.cmd('state');
  active = !!data.active;
  appMeetings = data.list || [];
  if (data.config) appConfig = { ...appConfig, ...data.config };
  if (data.catalog) appCatalog = data.catalog;
  if (Array.isArray(data.templates)) appTemplates = data.templates;
  if (Array.isArray(data.pushTargets)) pushTargets = data.pushTargets;
  if (Array.isArray(data.savedKeys)) savedKeySet = new Set(data.savedKeys);
  if (data.version) $('appVersionLabel').textContent = 'v' + data.version;
  renderUpdateBanner(data.updateNotice);
  i18nTable = data.i18n?.table || {};
  applyI18n(data.i18n?.lang || 'zh-Hans');
  quickProviders = data.quick?.providers || [];
  quickCurrent = data.quick?.current || null;
  if (active) quickPicked = '';
  shareHidden = !!appConfig.hide_from_share;
  $('shareHide').textContent = shareHidden ? t('已隐藏') : t('防共享');

  syncSettingsForm();
  $('review').disabled = !appMeetings.some((entry) => entry.done);
  if (active) await loadProfiles();
  $('quickKey').value = $('dKey').value = '';
  $('cancel').hidden = !active;
  $('legacyChoice').hidden = !data.legacy;
  $('legacy').checked = !!data.legacy;
  $('route').textContent = data.routeText || '';
  populateQuick();
  show(active ? targetView || 'setup' : 'onboard');

  $('meetings').replaceChildren();
  if (!appMeetings.length) $('meetings').textContent = t('会议结束后，可在这里查看全文和纪要。');
  for (const entry of appMeetings) {
    const el = document.createElement('div');
    const name = document.createElement('span');
    el.className = 'entry';
    name.textContent = name.title = meetingName(entry.name);
    const date = document.createElement('small');
    const id = entry.id;
    date.textContent =
      id.slice(4, 6) + '/' + id.slice(6, 8) + ' ' + id.slice(9, 11) + ':' + id.slice(11, 13);
    el.append(name, date);
    if (!entry.done) {
      const btn = document.createElement('button');
      btn.textContent = t('重新整理');
      btn.onclick = () => finish(id);
      el.append(btn);
    } else {
      const detail = document.createElement('button');
      detail.textContent = t('详情');
      detail.onclick = () => openLibraryMeeting(id);
      const exp = document.createElement('button');
      exp.textContent = t('导出');
      exp.onclick = () => {
        exportTargetId = id;
        $('exportDlg').returnValue = 'cancel';
        $('exportDlg').showModal();
      };
      el.append(detail, exp);
    }
    const open = document.createElement('button');
    open.textContent = t('打开') + ' ↗';
    open.onclick = () => api.cmd('open', id);
    el.append(open);
    $('meetings').append(el);
  }
  note(msg || data.error);
}

// ---------------------------------------------------------------- 顶部导航：新会议 / 会议库 / 待办 / 设置

for (const navBtn of document.querySelectorAll('.nav-btn')) {
  navBtn.onclick = async () => {
    const view = navBtn.dataset.view;
    show(view);
    if (view === 'library') renderLibraryList(appMeetings);
    if (view === 'todos') await loadGlobalTodos();
    if (view === 'settings') {
      syncSettingsForm();
      refreshStorageInfo();
    }
  };
}

$('updateDownloadBtn').onclick = () => api.cmd('updateOpenPage');
$('updateSkipBtn').onclick = async () => {
  if (pendingUpdateVer) await api.cmd('updateSkip', pendingUpdateVer);
  renderUpdateBanner(null);
};

// ---------------------------------------------------------------- 会议库、搜索、跨会提问与详情

function renderLibraryList(entries, searchResults = null) {
  const box = $('libResults');
  box.replaceChildren();
  if (searchResults) {
    if (!searchResults.length) {
      box.textContent = t('没有找到匹配的会议内容。');
      return;
    }
    for (const r of searchResults) {
      const row = document.createElement('div');
      row.className = 'min-item';
      const head = document.createElement('div');
      head.className = 'row';
      const title = document.createElement('strong');
      title.textContent = t('{0}（{1} · {2} 处匹配）', meetingName(r.name), r.date, r.count);
      const btn = document.createElement('button');
      btn.className = 'text';
      btn.textContent = t('打开详情');
      btn.onclick = () => openLibraryMeeting(r.id);
      head.append(title, btn);
      row.append(head);
      for (const hit of r.hits.slice(0, 3)) {
        const sub = document.createElement('small');
        sub.style.display = 'block';
        sub.textContent = (hit.time ? `[${hit.time}] ` : '') + hit.text;
        row.append(sub);
      }
      box.append(row);
    }
    return;
  }
  const doneList = (entries || []).filter((x) => x.done);
  if (!doneList.length) {
    box.textContent = t('还没有已整理的会议记录。可以开始一场会议或点击上方「导入录音/视频」。');
    return;
  }
  for (const item of doneList) {
    const row = document.createElement('div');
    row.className = 'entry';
    const name = document.createElement('span');
    name.textContent = meetingName(item.name);
    const date = document.createElement('small');
    date.textContent = item.id.slice(0, 8);
    const btn = document.createElement('button');
    btn.textContent = t('查看详情');
    btn.onclick = () => openLibraryMeeting(item.id);
    row.append(name, date, btn);
    box.append(row);
  }
}

async function openLibraryMeeting(id) {
  show('library');
  renderLibraryList(appMeetings);
  const res = await api.cmd('meetingShow', id);
  if (!res?.ok) return note(res?.error || t('加载会议失败'));
  renderMeetingDetail(res.meeting);
}

function renderMeetingDetail(m) {
  currentDetail = m;
  lastDraft = null;
  $('meetingDetail').hidden = false;
  $('detailTitle').textContent = meetingName(m.name);
  const template = appTemplates.find((x) => x.id === (m.template || 'general'));
  $('detailMeta').textContent = [
    m.date,
    t('时长 {0}', time(m.duration)),
    t('模板：{0}', template ? t(template.name) : m.template || 'general'),
    m.audioBytes ? t('录音 {0}', formatBytes(m.audioBytes)) : t('录音已清理'),
  ].join(' · ');
  if (appTemplates.length) $('detailTemplateSel').value = m.template || 'general';

  const audio = $('detailAudio');
  if (m.audioUrl) {
    audio.src = m.audioUrl;
    audio.hidden = false;
  } else {
    audio.removeAttribute('src');
    audio.hidden = true;
  }

  $('detailTalk').replaceChildren(
    ...(m.talk || []).map((tk) => {
      const span = document.createElement('span');
      span.className = 'pill';
      span.textContent = `${speakerName(tk.name)} ${tk.percent}% (${time(tk.seconds)})`;
      return span;
    }),
  );

  $('detailChapters').replaceChildren(
    ...(m.chapters || []).map((ch) => {
      const b = document.createElement('button');
      b.className = 'chip';
      b.textContent = `[${ch.time || time(ch.start)}] ${ch.title}`;
      b.onclick = () => {
        if (!audio.hidden) {
          audio.currentTime = ch.start;
          audio.play().catch(() => {});
        }
      };
      return b;
    }),
  );

  $('detailSummary').textContent = m.summary || t('（暂无纪要，可点击上方「重写纪要」）');

  const transBox = $('detailTranscript');
  transBox.replaceChildren();
  for (const r of m.rows || []) {
    const row = document.createElement('div');
    row.className = 't-row';
    const head = document.createElement('div');
    head.className = 't-row-head';
    const jump = document.createElement('button');
    jump.className = 'text';
    jump.textContent = `[${time(r.s)}] ${speakerName(r.who)}`;
    jump.onclick = () => {
      if (!audio.hidden) {
        audio.currentTime = r.s;
        audio.play().catch(() => {});
      }
    };
    const clipBtn = document.createElement('button');
    clipBtn.className = 'text';
    clipBtn.textContent = t('截此段录音');
    clipBtn.hidden = !m.audioUrl;
    clipBtn.onclick = async () => {
      const res = await api.cmd('meetingClip', { id: m.id, start: r.s, end: r.end || r.s + 10 });
      note(res?.ok ? t('已导出片段：{0}', res.name) : res?.error || t('截取失败'));
    };
    head.append(jump, clipBtn);
    const orig = document.createElement('small');
    orig.style.display = 'block';
    orig.textContent = r.text;
    const zh = document.createElement('div');
    zh.textContent = r.zh || '';
    row.append(head, orig, zh);
    transBox.append(row);
  }
  $('detailAskOut').textContent = '';
  $('draftOut').textContent = '';
  $('draftWarn').textContent = '';
}

for (const mtab of document.querySelectorAll('.mtab')) {
  mtab.onclick = () => {
    const target = mtab.dataset.mtab;
    for (const b of document.querySelectorAll('.mtab')) b.classList.toggle('active', b === mtab);
    for (const p of document.querySelectorAll('.mpane')) p.hidden = p.dataset.mpane !== target;
  };
}

$('libSearchBtn').onclick = async () => {
  const q = $('libSearch').value.trim();
  if (!q) return renderLibraryList(appMeetings);
  const res = await api.cmd('meetingSearch', q);
  if (res?.ok) renderLibraryList(appMeetings, res.results);
};
$('libSearch').onkeydown = (e) => {
  if (e.key === 'Enter') $('libSearchBtn').click();
};

$('crossAskToggle').onclick = () => ($('crossPanel').hidden = !$('crossPanel').hidden);
$('crossCloseBtn').onclick = () => ($('crossPanel').hidden = true);

$('askAllBtn').onclick = async () => {
  const question = $('crossInput').value.trim();
  if (!question) return note(t('请输入问题'));
  $('crossOutput').textContent = t('正在检索全部会议并回答…');
  const res = await api.cmd('meetingAskAll', { question });
  $('crossOutput').textContent = res?.ok ? res.answer : res?.error || t('查询失败');
};
$('prepareBtn').onclick = async () => {
  const about = $('crossInput').value.trim();
  if (!about) return note(t('请输入跟谁开会或谈什么主题'));
  $('crossOutput').textContent = t('正在整理会前简报…');
  const res = await api.cmd('meetingPrepare', { about });
  $('crossOutput').textContent = res?.ok ? res.summary : res?.error || t('生成失败');
};
$('digest7Btn').onclick = async () => {
  $('crossOutput').textContent = t('正在汇总近 7 天会议…');
  const res = await api.cmd('meetingDigest', { days: 7 });
  $('crossOutput').textContent = res?.ok ? res.summary : res?.error || t('汇总失败');
};
$('digest30Btn').onclick = async () => {
  $('crossOutput').textContent = t('正在汇总近 30 天会议…');
  const res = await api.cmd('meetingDigest', { days: 30 });
  $('crossOutput').textContent = res?.ok ? res.summary : res?.error || t('汇总失败');
};

async function runImportMedia() {
  show('working');
  $('step').textContent = t('选择要导入的录音或视频…');
  const res = await api.cmd('importDialog', { language: $('lang').value });
  if (res?.canceled) return home('', 'library');
  if (!res?.ok) return home(res?.error || t('导入失败'), 'library');
  const okCount = res.results.filter((x) => x.ok).length;
  const errMsgs = res.results.filter((x) => !x.ok).map((x) => `${x.file}: ${x.error}`);
  await home(
    t('导入完成：成功 {0} 个', okCount) + (errMsgs.length ? t('；失败：{0}', errMsgs.join('; ')) : ''),
    'library',
  );
  renderLibraryList(appMeetings);
}
$('importBtnHome').onclick = runImportMedia;
$('importBtnLib').onclick = runImportMedia;

$('detailCloseBtn').onclick = () => ($('meetingDetail').hidden = true);
$('detailOpenDir').onclick = () => currentDetail && api.cmd('open', currentDetail.id);
$('detailRenameBtn').onclick = async () => {
  if (!currentDetail) return;
  const next = await askText(t('修改会议名称'), meetingName(currentDetail.name));
  if (!next || next.trim() === meetingName(currentDetail.name)) return;
  const res = await api.cmd('meetingRename', { id: currentDetail.id, name: next.trim() });
  if (res?.ok) {
    renderMeetingDetail(res.meeting);
    note(t('会议名已更新'));
  } else note(res?.error || t('改名失败'));
};

$('resummarizeBtn').onclick = async () => {
  if (!currentDetail) return;
  note(t('正在按所选模板重写纪要…'));
  const res = await api.cmd('meetingResummarize', {
    id: currentDetail.id,
    template: $('detailTemplateSel').value,
  });
  if (res?.ok) {
    renderMeetingDetail(res.meeting);
    note(t('纪要已按新模板重写'));
  } else note(res?.error || t('重写失败'));
};

$('copyPromptBtn').onclick = async () => {
  if (!currentDetail) return;
  const res = await api.cmd('meetingClipboardPrompt', {
    id: currentDetail.id,
    template: $('detailTemplateSel').value,
  });
  note(res?.ok ? t('已复制纪要要求与双语全文到剪贴板，可直接粘贴给任意 AI') : res?.error || t('复制失败'));
};

$('chaptersBtn').onclick = async () => {
  if (!currentDetail) return;
  note(t('正在按话题分段…'));
  const res = await api.cmd('meetingChapters', { id: currentDetail.id });
  if (res?.ok) {
    renderMeetingDetail(res.meeting);
    note(t('已生成 {0} 个话题目录', res.chapters.length));
  } else note(res?.error || t('分话题失败'));
};

$('guessSpeakersBtn').onclick = async () => {
  if (!currentDetail) return;
  note(t('正在从对话中识别发言人名字…'));
  const res = await api.cmd('meetingGuessSpeakers', { id: currentDetail.id });
  if (!res?.ok) return note(res?.error || t('识别失败'));
  if (!res.guesses.length) return note(t('没有在对话里找到明确的发言人自我介绍或点名应答'));
  const mapping = {};
  const preview = res.guesses.map((g) => `${speakerName(g.speaker)} → ${g.name} [${g.time}]`).join('\n');
  if (confirm(t('识别到以下发言人，是否应用改名？\n\n{0}', preview))) {
    for (const g of res.guesses) mapping[g.speaker] = g.name;
    const renamed = await api.cmd('meetingRename', { id: currentDetail.id, speakers: mapping });
    if (renamed?.ok) {
      renderMeetingDetail(renamed.meeting);
      note(t('发言人名称已更新'));
    }
  }
};

$('suggestTermsBtn').onclick = async () => {
  if (!currentDetail) return;
  note(t('正在挑选专有名词…'));
  const res = await api.cmd('meetingSuggestTerms', { id: currentDetail.id });
  if (!res?.ok) return note(res?.error || t('提取失败'));
  if (!res.terms.length) return note(t('未发现新的专有名词'));
  const listStr = res.terms.map((x) => x.term).join(', ');
  if (confirm(t('发现以下新专有名词，是否加入默认词库？\n\n{0}', listStr))) {
    const merged = [appConfig.vocabulary, listStr].filter(Boolean).join(', ');
    await api.cmd('saveConfig', { vocabulary: merged });
    appConfig.vocabulary = merged;
    note(t('已加入默认词库'));
  }
};

$('correctWordBtn').onclick = async () => {
  if (!currentDetail) return;
  const wrong = await askText(t('认错的词'));
  if (!wrong) return;
  const right = await askText(t('将「{0}」替换为', wrong));
  if (!right) return;
  const remember = confirm(t('以后的会议也自动做这条替换吗？'));
  const res = await api.cmd('meetingCorrect', { id: currentDetail.id, wrong, right, remember });
  if (res?.ok) {
    renderMeetingDetail(res.meeting);
    note(t('已替换 {0} 处', res.count));
  } else note(res?.error || t('替换失败'));
};

$('retranslateBtn').onclick = async () => {
  if (!currentDetail) return;
  const target = await askText(t('译成'), appConfig.target_language || 'zh-Hans', optionsOf('targetLang'));
  if (!target) return;
  note(t('正在重新翻译全文…'));
  const res = await api.cmd('meetingRetranslate', { id: currentDetail.id, target });
  if (res?.ok) {
    renderMeetingDetail(res.meeting);
    note(t('全文已重新翻译'));
  } else note(res?.error || t('重译失败'));
};

$('retranscribeBtn').onclick = async () => {
  if (!currentDetail) return;
  if (!confirm(t('将使用存档录音重新识别、翻译和写纪要，是否继续？'))) return;
  const lang = await askText(t('会议里说的语言'), '', [[t('沿用这场会议的设置'), ''], ...optionsOf('lang')]);
  if (lang === null) return;
  show('working');
  $('step').textContent = t('正在重新识别录音…');
  const res = await api.cmd('meetingRetranscribe', { id: currentDetail.id, language: lang });
  await home(res?.ok ? t('重新识别完成') : res?.error || t('重新识别失败'), 'library');
  if (res?.ok) renderMeetingDetail(res.meeting);
};

$('detailExportBtn').onclick = () => {
  if (!currentDetail) return;
  exportTargetId = currentDetail.id;
  $('exportDlg').returnValue = 'cancel';
  $('exportDlg').showModal();
};

$('pushOpenBtn').onclick = async () => {
  if (!currentDetail) return;
  const st = await api.cmd('pushStatus');
  if (st?.ok) pushTargets = st.targets;
  const ready = pushTargets.filter((x) => x.ready);
  if (!ready.length) return note(t('请先在「设置 → 发到群里」配置群机器人地址'));
  $('pushSendTarget').replaceChildren(...ready.map((x) => new Option(t(x.name), x.id)));
  $('pushDlg').returnValue = 'cancel';
  $('pushDlg').showModal();
};

$('pushDlg').onclose = async () => {
  if ($('pushDlg').returnValue !== 'send' || !currentDetail) return;
  note(t('正在发送到群里…'));
  const res = await api.cmd('pushSend', { id: currentDetail.id, target: $('pushSendTarget').value });
  note(res?.ok ? t('发送成功（共 {0} 条消息）', res.sent) : res?.error || t('发送失败'));
};

$('detailAskBtn').onclick = async () => {
  if (!currentDetail) return;
  const question = $('detailAskInput').value.trim();
  if (!question) return;
  $('detailAskOut').textContent = t('思考中…');
  const res = await api.cmd('meetingAsk', { id: currentDetail.id, question });
  $('detailAskOut').textContent = res?.ok ? res.answer : res?.error || t('提问失败');
};
$('detailAskInput').onkeydown = (e) => {
  if (e.key === 'Enter') $('detailAskBtn').click();
};

$('draftRunBtn').onclick = async () => {
  if (!currentDetail) return;
  $('draftWarn').textContent = '';
  $('draftOut').textContent = t('正在起草…');
  const res = await api.cmd('meetingDraft', {
    id: currentDetail.id,
    kind: $('draftKind').value,
    instructions: $('draftInstr').value.trim(),
  });
  if (!res?.ok) {
    $('draftOut').textContent = res?.error || t('起草失败');
    return;
  }
  lastDraft = res.draft;
  if (res.draft.check?.length) {
    $('draftWarn').textContent = t('⚠ 草稿中出现会议记录未提及的数字，请核对：{0}', res.draft.check.join(', '));
  }
  $('draftOut').textContent =
    `${t('主题：{0}', res.draft.subject)}\n\n${res.draft.body}` +
    (res.draft.meaning ? `\n\n--- ${t('译文核对')} ---\n${res.draft.meaning}` : '');
};
$('draftCopyBtn').onclick = async () => {
  if (!lastDraft) return;
  await api.cmd('copy', `${lastDraft.subject}\n\n${lastDraft.body}`);
  note(t('已复制草稿到剪贴板'));
};

// ---------------------------------------------------------------- 全局待办

async function loadGlobalTodos() {
  const res = await api.cmd('todosList', { includeDone: $('todosShowDone').checked });
  const box = $('todosList');
  box.replaceChildren();
  if (!res?.ok || !res.todos?.length) {
    box.textContent = t('暂无待办事项。');
    return;
  }
  for (const item of res.todos) {
    const row = document.createElement('div');
    row.className = 'min-item row';
    const label = document.createElement('label');
    label.className = 'check small-check';
    label.style.flex = '1';
    const cb = document.createElement('input');
    cb.type = 'checkbox';
    cb.checked = !!item.done;
    cb.onchange = async () => {
      const r = await api.cmd('todosToggle', {
        meetingId: item.meetingId,
        key: item.id,
        done: cb.checked,
      });
      if (!r?.ok) {
        cb.checked = !cb.checked;
        note(r?.error || t('更新失败'));
      }
    };
    const span = document.createElement('span');
    span.textContent = `${item.text}  （${meetingName(item.meetingName)}${item.time != null ? ' · ' + time(item.time) : ''}）`;
    label.append(cb, span);
    const openBtn = document.createElement('button');
    openBtn.className = 'text';
    openBtn.textContent = t('查看');
    openBtn.onclick = () => openLibraryMeeting(item.meetingId);
    row.append(label, openBtn);
    box.append(row);
  }
}
$('todosShowDone').onchange = loadGlobalTodos;

// ---------------------------------------------------------------- 设置与导航交互

for (const tab of document.querySelectorAll('.tab')) {
  tab.onclick = () => {
    const target = tab.dataset.stab;
    for (const btn of document.querySelectorAll('.tab')) btn.classList.toggle('active', btn === tab);
    for (const pane of document.querySelectorAll('.stab-pane')) {
      pane.hidden = pane.dataset.spane !== target;
    }
    if (target === 'general') refreshStorageInfo();
  };
}

$('cfgLiveAsr').onchange = () => {
  $('cfgFinalAsr').value = $('cfgLiveAsr').value;
  updateProviderHints();
};
$('cfgFinalAsr').onchange = updateProviderHints;
$('cfgChatProvider').onchange = updateProviderHints;
$('pushTargetSel').onchange = renderPushBadges;
$('cfgCaptionSize').oninput = () => ($('captionSizeVal').textContent = $('cfgCaptionSize').value);
$('cfgCaptionOpacity').oninput = () => ($('captionOpacityVal').textContent = $('cfgCaptionOpacity').value);
$('meetingMode').onchange = updateMeetingModeControls;

$('uiLangQuick').onchange = async () => {
  const ui_language = $('uiLangQuick').value;
  const res = await api.cmd('saveConfig', { ui_language });
  if (res?.ok) await home();
};

$('speechKeyUrl').onclick = () => api.cmd('site', 'speech:' + $('cfgLiveAsr').value);
$('chatKeyUrl').onclick = () => api.cmd('site', 'chat:' + $('cfgChatProvider').value);

$('saveSpeechKey').onclick = async () => {
  const sp = appCatalog?.speech[$('cfgLiveAsr').value];
  const secret = $('speechKeyInput').value.trim();
  if (!sp || !secret) return note(t('请填写语音识别 API 密钥'));
  const res = await api.cmd('setProviderKey', { service: sp.key_service, secret });
  if (res?.ok) {
    savedKeySet.add(sp.key_service);
    $('speechKeyInput').value = '';
    updateProviderHints();
    $('speechKeyStatus').textContent = t('已保存 {0} 密钥', t(sp.name));
  } else note(res?.error || t('保存失败'));
};

$('saveChatKey').onclick = async () => {
  const cp = appCatalog?.chat[$('cfgChatProvider').value];
  const secret = $('chatKeyInput').value.trim();
  if (!cp || !secret) return note(t('请填写翻译服务 API 密钥'));
  const res = await api.cmd('setProviderKey', { service: cp.key_service, secret });
  if (res?.ok) {
    savedKeySet.add(cp.key_service);
    $('chatKeyInput').value = '';
    updateProviderHints();
    $('chatKeyStatus').textContent = t('已保存 {0} 密钥', t(cp.name));
  } else note(res?.error || t('保存失败'));
};

$('savePushBtn').onclick = async () => {
  const target = $('pushTargetSel').value;
  const url = $('pushUrlInput').value.trim();
  const secret = $('pushSecretInput').value.trim();
  const res = await api.cmd('pushSave', { target, url, secret });
  if (res?.ok) {
    pushTargets = res.targets;
    $('pushUrlInput').value = '';
    $('pushSecretInput').value = '';
    renderPushBadges();
    $('pushStatusLine').className = 'status-line';
    $('pushStatusLine').textContent = t('机器人配置已加密保存 ✓');
  } else {
    $('pushStatusLine').className = 'status-line err';
    $('pushStatusLine').textContent = res?.error || t('保存失败');
  }
};

$('deletePushBtn').onclick = async () => {
  const target = $('pushTargetSel').value;
  const res = await api.cmd('pushDelete', { target });
  if (res?.ok) {
    pushTargets = res.targets;
    renderPushBadges();
    $('pushStatusLine').className = 'status-line';
    $('pushStatusLine').textContent = t('已移除该平台配置');
  }
};

$('pickNotesDirBtn').onclick = async () => {
  const res = await api.cmd('pickNotesDir');
  if (res?.ok && res.notes_dir) {
    $('cfgNotesDir').value = res.notes_dir;
    appConfig.notes_dir = res.notes_dir;
    note(t('笔记同步目录已更新'));
  }
};

$('checkUpdateNowBtn').onclick = async () => {
  $('updateStatusLine').className = 'status-line';
  $('updateStatusLine').textContent = t('正在检查 GitHub 最新版本…');
  const res = await api.cmd('updateCheck', { manual: true });
  const st = res?.state;
  if (st?.status === 'available') {
    $('updateStatusLine').textContent = t('发现新版 v{0}！', st.available);
    renderUpdateBanner(st.available);
  } else if (st?.status === 'latest') {
    $('updateStatusLine').textContent = t('当前已是最新版（v{0}）', st.version);
  } else {
    $('updateStatusLine').className = 'status-line err';
    $('updateStatusLine').textContent = t('检查更新失败，请稍后重试');
  }
};

async function dropOldAudio(days) {
  if (!confirm(t('确定把 {0} 天前的会议录音移到回收站？文字、译文和纪要会全部保留。', days))) return;
  const res = await api.cmd('storageDrop', { days });
  if (res?.ok) {
    note(res.ids.length ? t('已移走 {0} 场录音，释放 {1}', res.ids.length, formatBytes(res.bytes)) : t('没有 {0} 天前的录音', days));
    refreshStorageInfo();
  } else note(res?.error || t('清理失败'));
}
$('dropAudio30Btn').onclick = () => dropOldAudio(30);
$('dropAudio90Btn').onclick = () => dropOldAudio(90);

function collectSettingsPatch() {
  const exports = [...$('exportChecks').querySelectorAll('input[type=checkbox]:checked')].map((x) => x.value);
  return {
    ui_language: $('cfgUiLang').value,
    live_asr: $('cfgLiveAsr').value,
    final_asr: $('cfgFinalAsr').value,
    stt_live_model: $('cfgSttLiveModel').value.trim(),
    stt_model: $('cfgSttModel').value.trim(),
    stt_base_url: $('cfgSttBaseUrl').value.trim(),
    diarize: $('cfgDiarize').checked,
    chat_provider: $('cfgChatProvider').value,
    live_model: $('cfgLiveModel').value.trim(),
    final_model: $('cfgFinalModel').value.trim(),
    summary_model: $('cfgSummaryModel').value.trim(),
    chat_base_url: $('cfgChatBaseUrl').value.trim(),
    fallback_provider: $('cfgFallbackProvider').value,
    fallback_model: $('cfgFallbackModel').value.trim(),
    hide_numbers: $('cfgHideNumbers').checked,
    live_minutes: $('cfgLiveMinutes').checked,
    caption_calibration: $('cfgCalibration').checked,
    ai_term_correction: $('cfgTermCorrection').checked,
    caption_original: $('cfgCaptionOriginal').checked,
    caption_highlight: $('cfgCaptionHighlight').checked,
    hide_from_share: $('cfgHideFromShare').checked,
    caption_size: Number($('cfgCaptionSize').value),
    caption_opacity: Number($('cfgCaptionOpacity').value),
    meeting_context: $('cfgContext').value.trim(),
    vocabulary: $('cfgVocabulary').value.trim(),
    replacements: appConfig.replacements || {},
    summary_template: $('cfgTemplate').value || 'general',
    auto_title: $('cfgAutoTitle').checked,
    notes_dir: $('cfgNotesDir').value.trim(),
    check_updates: $('cfgCheckUpdates').checked,
    exports,
    record_hotkey: $('cfgRecordHotkey').value.trim(),
    mark_hotkey: $('cfgMarkHotkey').value.trim(),
  };
}

$('testSpeechBtn').onclick = async () => {
  $('speechKeyStatus').className = 'status-line';
  $('speechKeyStatus').textContent = t('正在测试语音识别…');
  const res = await api.cmd('testSpeech', {
    config: collectSettingsPatch(),
    key: $('speechKeyInput').value.trim() || undefined,
  });
  if (res?.ok) $('speechKeyStatus').textContent = t('语音识别测试通过 ✓');
  else {
    $('speechKeyStatus').className = 'status-line err';
    $('speechKeyStatus').textContent = res?.error || t('语音识别测试失败');
  }
};

$('testChatBtn').onclick = async () => {
  $('chatKeyStatus').className = 'status-line';
  $('chatKeyStatus').textContent = t('正在测试翻译服务…');
  const res = await api.cmd('testChat', {
    config: collectSettingsPatch(),
    key: $('chatKeyInput').value.trim() || undefined,
  });
  if (res?.ok) $('chatKeyStatus').textContent = t('翻译测试通过 ✓') + ' ' + (res.sample || '');
  else {
    $('chatKeyStatus').className = 'status-line err';
    $('chatKeyStatus').textContent = res?.error || t('翻译测试失败');
  }
};

$('fetchModelsBtn').onclick = async () => {
  $('chatKeyStatus').className = 'status-line';
  $('chatKeyStatus').textContent = t('正在查询可用模型…');
  const res = await api.cmd('listModels', {
    config: collectSettingsPatch(),
    key: $('chatKeyInput').value.trim() || undefined,
  });
  if (res?.ok && res.models?.length) {
    $('cfgLiveModel').value = res.models[0];
    $('chatKeyStatus').textContent = t('找到 {0} 个模型，已填入：{1}', res.models.length, res.models[0]);
  } else {
    $('chatKeyStatus').className = 'status-line err';
    $('chatKeyStatus').textContent = res?.error || t('未找到可用模型');
  }
};

$('addReplacement').onclick = () => {
  const wrong = $('repWrong').value.trim();
  const right = $('repRight').value.trim();
  if (!wrong || !right || wrong === right) return note(t('请填写不同的原词与正确写法'));
  appConfig.replacements = { ...(appConfig.replacements || {}), [wrong]: right };
  $('repWrong').value = '';
  $('repRight').value = '';
  renderReplacements();
};

$('saveSettingsBtn').onclick = async () => {
  const sp = appCatalog?.speech[$('cfgLiveAsr').value];
  const cp = appCatalog?.chat[$('cfgChatProvider').value];
  if (sp && $('speechKeyInput').value.trim()) {
    const r = await api.cmd('setProviderKey', {
      service: sp.key_service,
      secret: $('speechKeyInput').value.trim(),
    });
    if (r?.error) return note(r.error);
    $('speechKeyInput').value = '';
  }
  if (cp && $('chatKeyInput').value.trim()) {
    const r = await api.cmd('setProviderKey', {
      service: cp.key_service,
      secret: $('chatKeyInput').value.trim(),
    });
    if (r?.error) return note(r.error);
    $('chatKeyInput').value = '';
  }
  const patch = collectSettingsPatch();
  const res = await api.cmd('saveConfig', patch);
  if (res?.error) return note(res.error);
  const warn = res?.warnings?.length ? ' (' + res.warnings.join('; ') + ')' : '';
  await home(t('设置已保存') + warn);
};

$('exportDlg').onclose = async () => {
  if ($('exportDlg').returnValue !== 'go' || !exportTargetId) return;
  const res = await api.cmd('export', {
    id: exportTargetId,
    format: $('exportFormat').value,
    mode: $('exportMode').value,
  });
  if (res?.ok) note(t('导出成功') + labelSep() + res.name);
  else note(res?.error || t('导出失败'));
};

// ---------------------------------------------------------------- 悬浮窗与抽屉

function switchDrawerTab(name) {
  for (const btn of document.querySelectorAll('.dtab')) {
    btn.classList.toggle('active', btn.dataset.dtab === name);
  }
  for (const pane of document.querySelectorAll('.dpane')) {
    pane.hidden = pane.dataset.dpane !== name;
  }
}

for (const btn of document.querySelectorAll('.dtab')) {
  btn.onclick = () => switchDrawerTab(btn.dataset.dtab);
}

function setMode(next) {
  mode = mode === next ? 'normal' : next;
  $('overlay').classList.toggle('slim', mode === 'compact');
  $('drawer').hidden = mode !== 'history';
  $('history').textContent = mode === 'history' ? t('收起') : t('回看') + ' ↗';
  $('compact').textContent = mode === 'compact' ? t('展开') : t('精简');
  api.cmd('size', mode);
  if (mode === 'history') $('log').scrollTop = $('log').scrollHeight;
}

$('compact').onclick = () => setMode('compact');
$('history').onclick = () => setMode('history');
$('hideOverlay').onclick = () => api.cmd('min');
$('shareHide').onclick = async () => {
  shareHidden = (await api.cmd('shareHide', !shareHidden)).hidden;
  $('shareHide').textContent = shareHidden ? t('已隐藏') : t('防共享');
};
// 窄窗口里会截断，停上去能看全
for (const id of ['language', 'state']) $(id).onmouseenter = () => ($(id).title = $(id).textContent);
$('language').onclick = () => ($('liveLang').hidden = !$('liveLang').hidden);
$('liveLang').onchange = async () => {
  const next = $('liveLang').value;
  $('liveLang').hidden = true;
  await api.cmd('switchLang', next);
  const targetLabel = $('targetLang').selectedOptions[0]?.text || t('中文');
  $('language').textContent = ($('liveLang').selectedOptions[0]?.text || next) + ' → ' + targetLabel;
};

$('markMoment').onclick = async () => {
  const sec = Math.floor((Date.now() - started) / 1000);
  const res = await api.cmd('addNote', { mark: true, text: '', sec });
  if (res?.ok) {
    liveNotes = res.notes || [];
    renderLiveNotes();
    $('state').textContent = t('已标记重点') + ' ' + time(sec);
  }
};

async function submitLiveNote() {
  const text = $('noteInput').value.trim();
  if (!text) return;
  const sec = Math.floor((Date.now() - started) / 1000);
  const res = await api.cmd('addNote', { text, mark: false, sec });
  if (res?.ok) {
    $('noteInput').value = '';
    liveNotes = res.notes || [];
    renderLiveNotes();
  }
}
$('addNoteBtn').onclick = submitLiveNote;
$('noteInput').onkeydown = (e) => {
  if (e.key === 'Enter') submitLiveNote();
};

function renderLiveNotes() {
  const list = $('notesList');
  list.replaceChildren();
  for (const n of liveNotes) {
    const div = document.createElement('div');
    div.className = 'min-item';
    div.textContent = `[${time(n.sec)}] ${n.mark ? '★ ' : ''}${n.text || t('标记重点')}`;
    list.append(div);
  }
}

function renderLiveMinutes(data) {
  liveMinutesState = data;
  const box = $('liveMinutesBody');
  box.replaceChildren();
  if (!data || (!data.summary && !data.topics?.length && !data.decisions?.length && !data.todos?.length)) {
    box.textContent = t('收到几句字幕后会自动生成实时摘要、议题、结论和待办。');
    return;
  }
  const addSection = (title, build) => {
    const sec = document.createElement('div');
    sec.className = 'min-section';
    const h = document.createElement('h4');
    h.textContent = title;
    sec.append(h);
    build(sec);
    box.append(sec);
  };
  if (data.summary) {
    addSection(t('实时摘要'), (sec) => {
      const p = document.createElement('div');
      p.className = 'min-item';
      p.textContent = data.summary;
      sec.append(p);
    });
  }
  if (data.topics?.length) {
    addSection(t('实时议题'), (sec) => {
      for (const topic of data.topics) {
        const card = document.createElement('div');
        card.className = 'min-item';
        const head = document.createElement('div');
        head.textContent = `${topic.time ? `[${topic.time}] ` : ''}${topic.title}`;
        const tag = document.createElement('span');
        tag.className = 'topic-tag' + (topic.status === 'done' ? ' done' : '');
        tag.textContent = topic.status === 'done' ? t('已讨论') : t('讨论中');
        head.append(tag);
        card.append(head);
        for (const pt of topic.points || []) {
          const line = document.createElement('small');
          line.style.display = 'block';
          line.textContent = '· ' + pt;
          card.append(line);
        }
        sec.append(card);
      }
    });
  }
  if (data.decisions?.length) {
    addSection(t('结论'), (sec) => {
      for (const d of data.decisions) {
        const div = document.createElement('div');
        div.className = 'min-item';
        div.textContent = `${d.time ? `[${d.time}] ` : ''}${d.text}`;
        sec.append(div);
      }
    });
  }
  if (data.todos?.length) {
    addSection(t('待办'), (sec) => {
      for (const item of data.todos) {
        const label = document.createElement('label');
        label.className = 'check min-item';
        const cb = document.createElement('input');
        cb.type = 'checkbox';
        cb.checked = checkedLiveTodos.has(item.text);
        cb.onchange = () => {
          if (cb.checked) checkedLiveTodos.add(item.text);
          else checkedLiveTodos.delete(item.text);
        };
        const extras = [item.owner, item.due].filter(Boolean).join(' · ');
        const span = document.createElement('span');
        span.textContent =
          item.text + (extras ? ` (${extras})` : '') + (item.time ? ` [${item.time}]` : '');
        label.append(cb, span);
        sec.append(label);
      }
    });
  }
}

$('liveMinAuto').onchange = () => api.cmd('liveMinutesAuto', $('liveMinAuto').checked);
$('liveMinRefresh').onclick = async () => {
  $('liveMinRefresh').disabled = true;
  try {
    const res = await api.cmd('liveMinutesRefresh', { force: true });
    if (res?.ok && res.data) renderLiveMinutes(res.data);
    else if (res?.error) $('liveMinutesBody').textContent = res.error;
  } finally {
    $('liveMinRefresh').disabled = false;
  }
};
$('liveMinCopy').onclick = async () => {
  if (!liveMinutesState) return;
  const parts = [];
  if (liveMinutesState.summary) parts.push(`## ${t('实时滚动纪要')}\n` + liveMinutesState.summary);
  if (liveMinutesState.topics?.length) {
    parts.push(
      `## ${t('实时议题')}\n` +
        liveMinutesState.topics.map((x) => `- ${x.time ? `[${x.time}] ` : ''}**${x.title}**`).join('\n'),
    );
  }
  if (liveMinutesState.decisions?.length) {
    parts.push(
      `## ${t('结论')}\n` +
        liveMinutesState.decisions.map((d) => `- ${d.text}${d.time ? ` [${d.time}]` : ''}`).join('\n'),
    );
  }
  if (liveMinutesState.todos?.length) {
    parts.push(
      `## ${t('待办')}\n` +
        liveMinutesState.todos
          .map((item) => `- [${checkedLiveTodos.has(item.text) ? 'x' : ' '}] ${item.text}`)
          .join('\n'),
    );
  }
  await api.cmd('copy', parts.join('\n\n'));
  $('state').textContent = t('已复制');
};

async function runAssist(assistMode, text = '') {
  $('assistOutput').textContent = t('思考中…');
  const res = await api.cmd('assist', { mode: assistMode, text });
  $('assistOutput').textContent = res?.ok ? res.reply : res?.error || t('请求失败');
}
$('assistRecap').onclick = () => runAssist('recap');
$('assistReply').onclick = () => runAssist('reply');
$('assistSayBtn').onclick = () => {
  const txt = $('assistSayInput').value.trim();
  if (txt) runAssist('say', txt);
};
$('assistSayInput').onkeydown = (e) => {
  if (e.key === 'Enter') $('assistSayBtn').click();
};

// ---------------------------------------------------------------- 主页按钮与旧版快速连接

$('min').onclick = () => api.cmd('min');
$('close').onclick = () => api.cmd('close');
$('demo').onclick = () => api.cmd('demo');
$('review').onclick = () => api.cmd('review');
$('openCustomSetup').onclick = () => show('settings');

let customers = [];
async function loadProfiles(change) {
  const data = await api.cmd('profiles', change);
  if (data?.error) {
    note(data.error);
    return;
  }
  customers = data?.profiles || [];
  const prior = change?.name || $('customer').value;
  $('customer').replaceChildren(
    new Option(t('选择客户词库'), ''),
    ...customers.map((c) => new Option(c.name, c.name)),
  );
  $('customer').value = customers.some((c) => c.name === prior) ? prior : '';
  $('removeTerms').hidden = !$('customer').value;
}

$('customer').onchange = () => {
  const item = customers.find((c) => c.name === $('customer').value);
  $('terms').value = item?.terms || '';
  $('removeTerms').hidden = !item;
};
$('saveTerms').onclick = () => {
  if (!$('terms').value.trim()) return note(t('先填写本场词表。'));
  $('profileName').value = $('customer').value;
  $('book').returnValue = 'cancel';
  $('book').showModal();
};
$('book').onclose = () => {
  if ($('book').returnValue !== 'save') return;
  const name = $('profileName').value.trim();
  if (!name) return note(t('请填写客户名称。'));
  loadProfiles({ name, terms: $('terms').value });
};
$('removeTerms').onclick = async () => {
  if (!confirm(t('删除所选客户词库？'))) return;
  await loadProfiles({ name: $('customer').value, remove: true });
  $('terms').value = '';
};

$('folder').onclick = () => api.cmd('open', 'root');
$('manage').onclick = () => {
  syncSettingsForm();
  refreshStorageInfo();
  show('settings');
};
$('change').onclick = () => {
  // 从自定义设置返回时保留当前选择，避免切回默认服务却带着上一家的密钥。
  updateKeys();
  show('onboard');
};
$('quickSite').onclick = () => api.cmd('site', 'chat:' + quickProvider().id);
$('siteD').onclick = () => api.cmd('site', 'chat:deepseek');
$('cancel').onclick = $('back').onclick = () => home();
$('forget').onclick = async () => {
  if (!confirm(t('确认从这台电脑移除全部密钥？再次使用需要重新填写。'))) return;
  const result = await api.cmd('forget');
  if (result.error) note(result.error);
  else await home();
};

const XAI = { id: 'xai', name: 'xAI Grok', service: 'hearlate-xai', stream: true };
// 沿用旧的 DeepSeek 组合时，识别只能是 xAI
const quickProvider = () =>
  ($('legacy').checked ? null : quickProviders.find((p) => p.id === $('quickProvider').value)) || XAI;

function populateQuick() {
  $('quickProvider').replaceChildren(
    ...quickProviders.map((p) => new Option(p.recommended ? t('{0}（推荐）', t(p.name)) : t(p.name), p.id)),
  );
  // 一把密钥都没有就是还没开始用，默认选推荐的第一家；用过的保持原来那家
  const fresh = !active && !savedKeySet.size;
  $('quickProvider').value = quickPicked || (!fresh && quickCurrent) || quickProviders[0]?.id || 'xai';
  updateKeys();
}

function updateKeys() {
  const legacy = $('legacy').checked;
  const provider = quickProvider();
  const name = t(provider.name);
  const typed = !!$('quickKey').value.trim();
  const fromEnv = !legacy && provider.hasEnvKey;
  const saved = !legacy && savedKeySet.has(provider.service);
  $('secondKey').hidden = !legacy;
  $('quickChoice').hidden = legacy || !quickProviders.length;
  $('intro').textContent = legacy
    ? t('原配置使用 xAI 识别、DeepSeek 翻译和写纪要。取消勾选可改为只用一家服务。')
    : t('一把密钥即可开启实时字幕、翻译和会后纪要。');
  $('quickHint').textContent = provider.stream
    ? t('边说边出字。也推荐阿里云百炼或 Google Gemini，更省钱，说完一句出一句。')
    : t('说完一句出一句。想边说边出字，推荐 OpenAI。');
  $('quickKeyLabel').textContent = t('{0} 密钥', name);
  $('quickKey').placeholder = fromEnv
    ? t('留空使用环境变量中的密钥')
    : saved ? t('已保存，不改就留空') : t('粘贴 {0} API 密钥', name);
  $('destination').textContent = legacy
    ? t('声音发往 {0}，文字发往 {1}。', 'xAI Grok', 'DeepSeek')
    : t('音频和文字发往 {0}。', name);
  $('saveKeys').textContent = typed || legacy ? t('验证并保存')
    : fromEnv ? t('用环境变量中的密钥连接')
    : saved ? t('用已保存的密钥连接') : t('粘贴并连接');
}
$('legacy').onchange = () => {
  $('quickKey').value = $('dKey').value = '';
  updateKeys();
};
$('quickProvider').onchange = () => {
  // 换了一家，填到一半的密钥不能带过去
  quickPicked = $('quickProvider').value;
  $('quickKey').value = '';
  note();
  updateKeys();
};
$('quickKey').oninput = updateKeys;
for (const id of ['quickKey', 'dKey']) {
  $(id).onkeydown = (e) => {
    if (e.key === 'Enter') $('saveKeys').click();
  };
}
$('saveKeys').onclick = async () => {
  const key = $('quickKey').value.trim();
  const d = $('dKey').value.trim();
  const legacy = $('legacy').checked;
  if (legacy && (!key || !d)) return note(t('请填写两项 API 密钥。'));
  const provider = quickProvider();
  const paste = !provider.hasEnvKey && !savedKeySet.has(provider.service);
  const controls = ['saveKeys', 'cancel', 'quickProvider', 'quickKey', 'dKey', 'legacy', 'openCustomSetup'];
  for (const id of controls) $(id).disabled = true;
  $('saveKeys').textContent = t('正在验证语音、翻译和纪要…');
  note();
  try {
    const request = legacy
      ? { x: key, d }
      : { provider: provider.id, ...(key ? { key } : { paste }) };
    const r = await api.cmd('saveKeys', request);
    if (r.ok) {
      quickPicked = '';
      await home(t('实时识别、会后转写、翻译和纪要均已通过测试。') + ' ' + (r.sample || ''));
    } else note(r.error);
  } catch {
    note(t('验证未完成，请重试。'));
  } finally {
    for (const id of controls) $(id).disabled = false;
    updateKeys();
  }
};

// ---------------------------------------------------------------- 录音采集与生命周期

async function release() {
  clearInterval(interval);
  if (node && ctx?.state === 'running') {
    await new Promise((resolve) => {
      stopAck = resolve;
      node.port.postMessage('flush');
      setTimeout(resolve, 450);
    });
  }
  micLink?.stop();
  for (const track of desktop?.getTracks() || []) track.stop();
  node?.disconnect();
  await ctx?.close().catch(() => {});
  ctx = node = desktop = micLink = micSource = null;
}

// 接到录音的第二条声道。采集节点还没建好时先不接，建好后会再调一次。
function attachMic(stream) {
  micSource?.disconnect();
  micSource = null;
  if (!node || !stream) return;
  micSource = ctx.createMediaStreamSource(stream);
  micSource.connect(node, 0, 1);
}

// 起止都是毫秒时间戳。往两头取整，短暂断开也会留下记录。
async function recordMicGap(from, to) {
  const start = Math.max(0, Math.floor((from - started) / 1000));
  const end = Math.ceil((to - started) / 1000);
  if (end > start) await api.cmd('recordGap', { track: '麦克风', start, end }).catch(() => {});
}

function createMicLink() {
  return new MicLink({
    open: () =>
      navigator.mediaDevices.getUserMedia({ audio: { echoCancellation: true, noiseSuppression: true } }),
    attach: attachMic,
    onLost: () => {
      attachMic(null);
      if (meeting) $('state').textContent = t('麦克风断开，重连中…');
    },
    onBack: async (from, to) => {
      if (!meeting) return;
      const text = t('麦克风已重新接上');
      $('state').textContent = text;
      setTimeout(() => {
        if (meeting && $('state').textContent === text) $('state').textContent = t('录音中');
      }, 4000);
      await recordMicGap(from, to);
    },
  });
}
// 插拔设备时立刻试一次，不用等到下一次重试
navigator.mediaDevices?.addEventListener('devicechange', () => micLink?.retry());

async function start() {
  $('start').disabled = true;
  const inPerson = $('meetingMode').value === 'in_person';
  note(inPerson ? t('正在连接麦克风…') : t('正在连接电脑声音…'));
  resetCaption();
  try {
    if (!inPerson) {
      desktop = await navigator.mediaDevices.getDisplayMedia({
        audio: { echoCancellation: false, noiseSuppression: false, autoGainControl: false },
        video: { frameRate: 1 },
      });
      for (const track of desktop.getVideoTracks()) track.enabled = false;
      if (!desktop.getAudioTracks().length) throw Error(t('没有获取到电脑声音，请确认播放设备正常。'));
    }
    if ($('mic').checked || inPerson) {
      try {
        micLink = createMicLink();
        await micLink.start();
      } catch {
        throw Error(
          inPerson
            ? t('线下会议需要麦克风，请检查 Windows 麦克风权限。')
            : t('无法打开麦克风。请检查权限，或取消勾选后只录电脑声音。'),
        );
      }
    }
    ctx = new AudioContext({ sampleRate: 16000 });
    await ctx.audioWorklet.addModule('audio.js');
    node = new AudioWorkletNode(ctx, 'capture', {
      numberOfInputs: 2,
      numberOfOutputs: 1,
      outputChannelCount: [1],
    });
    if (desktop) ctx.createMediaStreamSource(desktop).connect(node, 0, 0);
    attachMic(micLink?.stream);
    await ctx.resume();
    if (ctx.sampleRate !== 16000 || ctx.state !== 'running')
      throw Error(t('无法启动 16 kHz 采集，请检查播放设备。'));
    const result = await api.cmd('begin', {
      name: $('name').value.trim(),
      terms: $('terms').value,
      lang: $('lang').value,
      target_language: $('targetLang').value,
      mode: $('meetingMode').value,
      mic: !!micLink,
    });
    if (!result.ok) throw Error(result.error);
    if (result.config) appConfig = { ...appConfig, ...result.config };
    meeting = true;
    started = Date.now();
    show('overlay');
    applyCaptionAppearance();
    node.port.onmessage = (e) => {
      if (!e.data) {
        stopAck?.();
        return;
      }
      api.send(e.data);
      const pcm = new Int16Array(e.data);
      let level = 0;
      const startIdx = inPerson ? 1 : 0;
      for (let i = startIdx; i < pcm.length; i += 2) level = Math.max(level, Math.abs(pcm[i]));
      if (level > 85) heard = true;
      Array.from($('signal').children).forEach(
        (el, i) => (el.style.opacity = level > 65 * Math.pow(3, i) ? 1 : 0.3),
      );
    };
    node.connect(ctx.destination);
    if (desktop) {
      desktop.getAudioTracks()[0].onended = () => {
        if (meeting) finish();
      };
    }
    interval = setInterval(() => {
      const sec = Math.floor((Date.now() - started) / 1000);
      $('clock').textContent = time(sec);
      if (micLink?.lostAt != null) $('state').textContent = t('麦克风断开，重连中…');
      else if (sec > 15 && !heard) {
        quiet = true;
        $('state').textContent = inPerson ? t('尚未听到麦克风声音') : t('尚未听到电脑声音');
      } else if (heard && quiet) {
        quiet = false;
        $('state').textContent = t('录音中');
      }
    }, 500);
  } catch (e) {
    await release();
    if (meeting) {
      meeting = false;
      await api.cmd('end');
    }
    await home(
      e.name === 'NotAllowedError' ? t('未获得系统音频权限，请检查 Windows 权限。') : e.message,
    );
  } finally {
    $('start').disabled = false;
  }
}

async function finish(id) {
  if (!id && !meeting) return;
  meeting = false;
  if (!id && micLink?.lostAt != null) await recordMicGap(micLink.lostAt, Date.now());
  show('working');
  $('step').textContent = t('正在保存录音');
  if (!id) await release();
  await api.cmd('size', 'home');
  const result = await api.cmd(id ? 'retry' : 'end', id);
  await home(result?.error || t('整理完成，请在会议记录中打开。'));
}

$('start').onclick = start;
$('end').onclick = () => finish();

api.events(async (kind, data) => {
  if (kind === 'progress') {
    $('step').textContent = data;
    return;
  }
  if (kind === 'update') {
    renderUpdateBanner(data);
    return;
  }
  if (kind === 'abort') {
    meeting = false;
    await release();
    await home(data);
    return;
  }
  if (kind === 'warn') {
    if (meeting) $('state').textContent = data;
    else note(data);
    return;
  }
  if (kind === 'hotkey') {
    if (data === 'record') {
      if (meeting) finish();
      else if (active && !$('setup').hidden) start();
    } else if (data === 'mark' && meeting) {
      $('markMoment').click();
    }
    return;
  }
  if (!meeting) return;
  if (kind === 'state') $('state').textContent = data;
  if (kind === 'liveMinutes') {
    renderLiveMinutes(data);
    return;
  }
  if (kind === 'draft' || kind === 'source') {
    hasDraft = kind === 'draft' && !!data.zh;
    highlight('source', data.text);
    if (data.zh) {
      highlight('last', last);
      highlight('current', data.zh);
    }
  }
  if (kind === 'line') {
    const html = document.createElement('div');
    const small = document.createElement('small');
    small.textContent = time(Math.floor(data.sec)) + '　' + data.text;
    const value = data.zh || t('译文暂缺 · {0}', data.text);
    const body = document.createElement('span');
    body.textContent = value;
    html.append(small, body);
    if (typeof data.i === 'number') logNodes.set(data.i, { html, small, body, sec: data.sec });
    const box = $('log');
    const follow = box.scrollHeight - box.scrollTop - box.clientHeight < 45;
    box.append(html);
    if (follow) box.scrollTop = box.scrollHeight;
    if (!hasDraft) {
      highlight('last', last);
      highlight('current', value);
      highlight('source', data.text);
    }
    last = value;
  }
  if (kind === 'calibrated' && typeof data?.i === 'number') {
    const ref = logNodes.get(data.i);
    if (ref) {
      ref.small.textContent = time(Math.floor(ref.sec)) + '　' + data.text;
      const badge = document.createElement('span');
      badge.className = 'cal-badge';
      badge.textContent = t('已校准');
      ref.small.append(badge);
      if (data.zh) ref.body.textContent = data.zh;
    }
  }
});

home();
