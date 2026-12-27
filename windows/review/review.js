'use strict';
const by = (id) => document.getElementById(id);
const handler = window.webkit?.messageHandlers?.review;
const request = (op, id, extra = {}) =>
  handler ? handler.postMessage({ op, id, ...extra }) : window.review({ op, id, ...extra });
const demo = !handler && !window.review;
const isWeb = /^https?:$/.test(location.protocol);

const SOURCE_LANGS = ['en', 'es', 'pt-BR'];
const LANG_META = {
  en: { bcp47: 'en', voiceExact: /^en[-_]US/i, voiceAny: /^en/i },
  es: { bcp47: 'es', voiceExact: /^es[-_](?:ES|MX|419)/i, voiceAny: /^es/i },
  'pt-BR': { bcp47: 'pt-BR', voiceExact: /^pt[-_]BR/i, voiceAny: /^pt/i },
  zh: { bcp47: 'zh-CN', voiceExact: /^zh[-_](?:CN|Hans)/i, voiceAny: /^zh/i },
};

function parseLang(raw) {
  if (!raw) return null;
  const s = String(raw).trim().toLowerCase();
  if (/^en(?:$|[-_])/.test(s)) return 'en';
  if (/^es(?:$|[-_])/.test(s)) return 'es';
  if (/^pt(?:$|[-_])/.test(s)) return 'pt-BR';
  if (/^zh(?:$|[-_])/.test(s)) return 'zh';
  return null;
}

function detectUiLang() {
  const injected = parseLang(window.__hearlateUiLang);
  if (injected) return injected;
  if (!demo) return 'zh';
  const query = parseLang(new URLSearchParams(location.search).get('lang'));
  if (query) return query;
  const browserLangs =
    Array.isArray(navigator.languages) && navigator.languages.length
      ? navigator.languages
      : [navigator.language || ''];
  for (const candidate of browserLangs) {
    const matched = parseLang(candidate);
    if (matched) return matched;
  }
  return 'en';
}

const defaultSourceLang = (ui) => (ui === 'en' ? 'es' : 'en');
let uiLang = detectUiLang();
let sourceLang = defaultSourceLang(uiLang);

const I18N = {
  zh: {
    htmlLang: 'zh-CN',
    title: 'Hearlate · 商务核对',
    modeDemo: '示例会议',
    modeReview: '商务核对',
    scopeDemo: '本机体验 · 不保存',
    scopeReview: '本机核对 · 不上传',
    switchAria: '界面语言',
    labelSource: '原文',
    sourceAria: '示例对话原文语言',
    labelMain: '本次会议',
    labelOther: '对比另一场',
    noCompare: '不对比',
    langNames: { en: '英语', es: '西班牙语', 'pt-BR': '葡萄牙语', zh: '简体中文' },
    play: '播放示例',
    pause: '暂停',
    resume: '继续播放',
    replay: '重新播放',
    prev: '上一句',
    next: '下一句',
    tip: '虚构双语对话，纪要和待办由本机规则提取。无需密钥或录音权限。搜「运费」或点时间重听。',
    stop: '暂停回听',
    tabsAria: '会议内容',
    findAria: '搜索所选会议',
    findText: '搜索所选会议的原文和译文',
    findTab: (label) => '搜索所选会议的' + label,
    labelOnly: '只看待核对',
    footnote: '分类和数字比对由本机规则完成，可能有遗漏。点时间回听，核实发言人、价格和承诺。',
    download: '下载应用',
    tabs: {
      all: '全文',
      报价与数量: '报价与数量',
      付款条件: '付款条件',
      交期与承诺: '交期与承诺',
      summary: '纪要',
      todos: '待办',
    },
    lineAria: (n, t) => '播放第 ' + n + ' 句，' + t,
    voiceSilent: '未检测到本机语音，播放字幕',
    voiceTranslated: () => '本机朗读译文',
    voiceOriginal: (name) => '本机朗读' + name + '原句',
    replayTitle: (name) => '回听 ' + name,
    unverifiedTime: '〔时间待核实〕',
    emptyTodos: '没有匹配的待办',
    emptyOther: '没有匹配的内容',
    loading: '正在读取…',
    result: (meetings, items, openTodos) =>
      meetings +
      ' 场会议 · ' +
      items +
      ' 条' +
      (openTodos != null ? ' · ' + openTodos + ' 项未完成' : ''),
    errAudio: '录音不可用。可以对照下方原句核实。',
    errTodo: '保存待办失败，请重新打开这场会议。',
    errRead: '无法读取记录，请确认会议文件仍在原位置。',
    errEmpty: '没有已整理的会议。',
    errInit: '无法载入会议。请关闭后重试。',
    warnings: {
      翻译待补: '翻译待补',
      '核对数字、单位或币种': '核对数字、单位或币种',
      核对数字对应项目: '核对数字对应项目',
    },
  },
  en: {
    htmlLang: 'en',
    title: 'Hearlate · Interactive Demo',
    modeDemo: 'Demo',
    modeReview: 'Business Review',
    scopeDemo: 'Runs locally · Not saved',
    scopeReview: 'Local check · No upload',
    switchAria: 'Interface language',
    labelSource: 'Original',
    sourceAria: 'Sample spoken language',
    labelMain: 'Current meeting',
    labelOther: 'Compare with',
    noCompare: 'No comparison',
    langNames: { en: 'English', es: 'Spanish', 'pt-BR': 'Portuguese', zh: 'Simplified Chinese' },
    play: 'Play demo',
    pause: 'Pause',
    resume: 'Resume',
    replay: 'Replay',
    prev: 'Prev',
    next: 'Next',
    tip: 'Fictional bilingual dialogue; minutes and tasks extracted by local rules. No API key or microphone needed. Search "freight" or click a timestamp.',
    stop: 'Pause playback',
    tabsAria: 'Meeting sections',
    findAria: 'Search selected meetings',
    findText: 'Search source & translation across selected meetings',
    findTab: (label) => 'Search ' + label.toLowerCase(),
    labelOnly: 'Flagged only',
    footnote:
      'Categories and number checks run locally via deterministic rules and may miss edge cases. Click a timestamp to verify speakers, prices, and commitments.',
    download: 'Download app',
    tabs: {
      all: 'All',
      报价与数量: 'Prices & Qty',
      付款条件: 'Payment terms',
      交期与承诺: 'Delivery & Tasks',
      summary: 'Minutes',
      todos: 'Tasks',
    },
    lineAria: (n, t) => 'Play line ' + n + ', ' + t,
    voiceSilent: 'No local voice found; showing captions',
    voiceTranslated: (name) => 'Local voice: ' + name,
    voiceOriginal: (name) => 'Local voice: ' + name,
    replayTitle: (name) => 'Play from ' + name,
    unverifiedTime: '[unverified time]',
    emptyTodos: 'No matching tasks',
    emptyOther: 'No matching items',
    loading: 'Loading…',
    result: (meetings, items, openTodos) =>
      meetings +
      (meetings === 1 ? ' meeting' : ' meetings') +
      ' · ' +
      items +
      (items === 1 ? ' item' : ' items') +
      (openTodos != null ? ' · ' + openTodos + ' open' : ''),
    errAudio: 'Audio unavailable. Check the original transcript below.',
    errTodo: 'Failed to save task status. Please reopen this meeting.',
    errRead: 'Unable to read meeting files.',
    errEmpty: 'No processed meetings found.',
    errInit: 'Unable to load meetings. Please close and try again.',
    warnings: {
      翻译待补: 'Translation pending',
      '核对数字、单位或币种': 'Check numbers, units, or currency',
      核对数字对应项目: 'Check number-to-item mapping',
    },
  },
  es: {
    htmlLang: 'es',
    title: 'Hearlate · Demostración interactiva',
    modeDemo: 'Ejemplo',
    modeReview: 'Revisión comercial',
    scopeDemo: 'En este equipo · Sin guardar',
    scopeReview: 'Revisión local · Sin subir',
    switchAria: 'Idioma de la interfaz',
    labelSource: 'Original',
    sourceAria: 'Idioma hablado del ejemplo',
    labelMain: 'Reunión actual',
    labelOther: 'Comparar con',
    noCompare: 'Sin comparación',
    langNames: { en: 'Inglés', es: 'Español', 'pt-BR': 'Portugués', zh: 'Chino simplificado' },
    play: 'Reproducir',
    pause: 'Pausar',
    resume: 'Continuar',
    replay: 'Repetir',
    prev: 'Anterior',
    next: 'Siguiente',
    tip: 'Diálogo bilingüe ficticio; actas y tareas extraídas con reglas locales. Sin claves ni micrófono. Busca «flete» o pulsa una marca de tiempo.',
    stop: 'Pausar audio',
    tabsAria: 'Secciones de la reunión',
    findAria: 'Buscar en las reuniones seleccionadas',
    findText: 'Buscar original y traducción en las reuniones seleccionadas',
    findTab: (label) => 'Buscar en ' + label.toLowerCase(),
    labelOnly: 'Solo por revisar',
    footnote:
      'Las categorías y la comprobación de cifras se ejecutan localmente con reglas y pueden omitir casos. Pulsa una marca de tiempo para verificar ponentes, precios y compromisos.',
    download: 'Descargar app',
    tabs: {
      all: 'Todo',
      报价与数量: 'Precios y cant.',
      付款条件: 'Condiciones de pago',
      交期与承诺: 'Entrega y tareas',
      summary: 'Acta',
      todos: 'Tareas',
    },
    lineAria: (n, t) => 'Reproducir línea ' + n + ', ' + t,
    voiceSilent: 'Sin voz local disponible; mostrando subtítulos',
    voiceTranslated: (name) => 'Voz local: ' + name,
    voiceOriginal: (name) => 'Voz local: ' + name,
    replayTitle: (name) => 'Escuchar desde ' + name,
    unverifiedTime: '[hora sin verificar]',
    emptyTodos: 'No hay tareas coincidentes',
    emptyOther: 'No hay elementos coincidentes',
    loading: 'Cargando…',
    result: (meetings, items, openTodos) =>
      meetings +
      (meetings === 1 ? ' reunión' : ' reuniones') +
      ' · ' +
      items +
      (items === 1 ? ' elemento' : ' elementos') +
      (openTodos != null
        ? ' · ' + openTodos + (openTodos === 1 ? ' pendiente' : ' pendientes')
        : ''),
    errAudio: 'Audio no disponible. Revisa la transcripción original abajo.',
    errTodo: 'No se pudo guardar el estado de la tarea. Vuelve a abrir esta reunión.',
    errRead: 'No se pudieron leer los archivos de la reunión.',
    errEmpty: 'No se encontraron reuniones procesadas.',
    errInit: 'No se pudieron cargar las reuniones. Cierra e inténtalo de nuevo.',
    warnings: {
      翻译待补: 'Traducción pendiente',
      '核对数字、单位或币种': 'Revisar cifras, unidades o moneda',
      核对数字对应项目: 'Revisar correspondencia de cifras',
    },
  },
  'pt-BR': {
    htmlLang: 'pt-BR',
    title: 'Hearlate · Demonstração interativa',
    modeDemo: 'Exemplo',
    modeReview: 'Revisão comercial',
    scopeDemo: 'Execução local · Não salva',
    scopeReview: 'Verificação local · Sem envio',
    switchAria: 'Idioma da interface',
    labelSource: 'Original',
    sourceAria: 'Idioma falado do exemplo',
    labelMain: 'Reunião atual',
    labelOther: 'Comparar com',
    noCompare: 'Sem comparação',
    langNames: { en: 'Inglês', es: 'Espanhol', 'pt-BR': 'Português (BR)', zh: 'Chinês simplificado' },
    play: 'Reproduzir',
    pause: 'Pausar',
    resume: 'Continuar',
    replay: 'Repetir',
    prev: 'Anterior',
    next: 'Próxima',
    tip: 'Diálogo bilíngue fictício; ata e tarefas extraídas por regras locais. Sem chave de API ou microfone. Busque "frete" ou clique em um horário.',
    stop: 'Pausar áudio',
    tabsAria: 'Seções da reunião',
    findAria: 'Buscar nas reuniões selecionadas',
    findText: 'Buscar original e tradução nas reuniões selecionadas',
    findTab: (label) => 'Buscar em ' + label.toLowerCase(),
    labelOnly: 'Só a conferir',
    footnote:
      'Categorias e checagem de números rodam localmente por regras e podem deixar passar casos. Clique em um horário para conferir falantes, preços e compromissos.',
    download: 'Baixar app',
    tabs: {
      all: 'Tudo',
      报价与数量: 'Preços e qtd.',
      付款条件: 'Pagamento',
      交期与承诺: 'Entrega e tarefas',
      summary: 'Ata',
      todos: 'Tarefas',
    },
    lineAria: (n, t) => 'Reproduzir fala ' + n + ', ' + t,
    voiceSilent: 'Nenhuma voz local encontrada; exibindo legendas',
    voiceTranslated: (name) => 'Voz local: ' + name,
    voiceOriginal: (name) => 'Voz local: ' + name,
    replayTitle: (name) => 'Ouvir de ' + name,
    unverifiedTime: '[horário não verificado]',
    emptyTodos: 'Nenhuma tarefa encontrada',
    emptyOther: 'Nenhum item encontrado',
    loading: 'Carregando…',
    result: (meetings, items, openTodos) =>
      meetings +
      (meetings === 1 ? ' reunião' : ' reuniões') +
      ' · ' +
      items +
      (items === 1 ? ' item' : ' itens') +
      (openTodos != null
        ? ' · ' + openTodos + (openTodos === 1 ? ' pendente' : ' pendentes')
        : ''),
    errAudio: 'Áudio indisponível. Confira a transcrição original abaixo.',
    errTodo: 'Não foi possível salvar o status da tarefa. Reabra esta reunião.',
    errRead: 'Não foi possível ler os arquivos da reunião.',
    errEmpty: 'Nenhuma reunião processada encontrada.',
    errInit: 'Não foi possível carregar as reuniões. Feche e tente novamente.',
    warnings: {
      翻译待补: 'Tradução pendente',
      '核对数字、单位或币种': 'Conferir números, unidades ou moeda',
      核对数字对应项目: 'Conferir relação entre números e itens',
    },
  },
};

const tr = () => I18N[uiLang];
const meetingName = (m) => m.names?.[uiLang] || m.name;
const speakerName = (r) => r.whoByLang?.[uiLang] || r.who;
const sourceText = (r) => (demo && r.texts?.[sourceLang]) || r.text;
const translatedText = (r) => (demo && r.texts?.[uiLang]) || r.zh;
const summaryText = (m) => (m.summaryByLang?.[uiLang] != null ? m.summaryByLang[uiLang] : m.summary);
const todoText = (item) => item.textByLang?.[uiLang] || item.text;
const rowWarning = (row, meeting) => {
  const raw = demo
    ? Trade.warning({ text: sourceText(row), zh: translatedText(row), sourceLang, targetLang: uiLang })
    : Trade.warning({
        ...row,
        sourceLang: row.sourceLang ?? row.language ?? meeting?.language ?? '',
        targetLang: row.targetLang ?? row.target_language ?? meeting?.target_language ?? '',
      });
  return (raw && tr().warnings[raw]) || raw;
};

const audio = new Audio();
let catalog = [],
  shown = [],
  tab = 'all',
  generation = 0,
  turn = 0,
  timer,
  run = 0,
  playState = 'idle',
  voiceMode = '',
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
function updatePlayButton() {
  const t = tr();
  by('play').textContent =
    playState === 'playing'
      ? t.pause
      : playState === 'paused'
        ? t.resume
        : playState === 'ended'
          ? t.replay
          : t.play;
}
function updateVoiceLabel() {
  const t = tr();
  by('voice').textContent =
    voiceMode === 'silent'
      ? t.voiceSilent
      : voiceMode === 'translated'
        ? t.voiceTranslated(t.langNames[uiLang])
        : voiceMode === 'original'
          ? t.voiceOriginal(t.langNames[sourceLang])
          : '';
}
function syncSourceOptions() {
  if (sourceLang === uiLang) sourceLang = defaultSourceLang(uiLang);
  const t = tr();
  const select = by('source-lang');
  select.replaceChildren(
    ...SOURCE_LANGS.map((code) => {
      const opt = new Option(t.langNames[code], code);
      opt.disabled = code === uiLang;
      return opt;
    }),
  );
  select.value = sourceLang;
}
function applyChrome() {
  const t = tr();
  document.documentElement.lang = t.htmlLang;
  document.title = t.title;
  by('mode').textContent = demo ? t.modeDemo : t.modeReview;
  by('scope').textContent = demo ? t.scopeDemo : t.scopeReview;
  if (demo) {
    by('switch-lang').hidden = false;
    by('switch-lang').value = uiLang;
    by('switch-lang').setAttribute('aria-label', t.switchAria);
    syncSourceOptions();
    by('label-source').textContent = t.labelSource;
    by('source-lang').setAttribute('aria-label', t.sourceAria);
    by('lang').textContent = t.langNames[sourceLang] + ' → ' + t.langNames[uiLang];
    by('original').lang = LANG_META[sourceLang].bcp47;
  }
  by('label-main').textContent = t.labelMain;
  by('label-other').textContent = t.labelOther;
  by('prev').textContent = t.prev;
  by('next').textContent = t.next;
  by('demo-tip').textContent = t.tip;
  by('stop').textContent = t.stop;
  by('tabs').setAttribute('aria-label', t.tabsAria);
  by('find').setAttribute('aria-label', t.findAria);
  by('label-only').textContent = t.labelOnly;
  by('footnote').textContent = t.footnote;
  by('download-link').textContent = t.download;
  by('web-links').hidden = !(demo && isWeb);
  updatePlayButton();
  updateVoiceLabel();
}
function highlight(text, cls) {
  const p = node('p', null, cls);
  for (const piece of text.split(
    /((?:R\$|US\$|USD|EUR|BRL|€)?\s*\d+(?:[.,/-]\d+)*(?:\s*(?:吨|公斤|美元|雷亚尔|件|箱|日|月|%|％|(?:toneladas?|tons?|kg)\b))?)/gi,
  )) {
    p.append(/\d/.test(piece) ? node('mark', piece) : piece);
  }
  return p;
}
function pause() {
  clearTimeout(timer);
  run++;
  if (playState === 'playing') playState = 'paused';
  if (demo) window.speechSynthesis?.cancel();
  updatePlayButton();
  audio.pause();
  if (handler && !by('recording').hidden) request('stop', '').catch(() => {});
  by('recording').hidden = true;
}
function caption(i) {
  const m = current,
    row = m.rows[i];
  turn = i;
  by('original').textContent = sourceText(row);
  by('original').lang = LANG_META[sourceLang].bcp47;
  by('caption').textContent = translatedText(row);
  by('speaker').textContent = speakerName(row) + ' · ' + meetingName(m);
  by('clock').textContent = stamp(row.s);
  by('prev').disabled = i === 0;
  by('next').disabled = i === m.rows.length - 1;
  by('timeline').replaceChildren(
    ...m.rows.map((r, n) => {
      const b = action('', () => play(m, n), n <= i ? 'past' : '');
      b.setAttribute('aria-label', tr().lineAria(n + 1, stamp(r.s)));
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
  playState = 'playing';
  updatePlayButton();
  const row = m.rows[i],
    synth = window.speechSynthesis;
  let finished = false;
  const next = () => {
    if (serial !== run || finished) return;
    finished = true;
    clearTimeout(timer);
    if (i + 1 === m.rows.length) {
      playState = 'ended';
      updatePlayButton();
      return;
    }
    timer = setTimeout(() => play(m, i + 1), 400);
  };
  const silent = () => {
    if (serial !== run || finished) return;
    voiceMode = 'silent';
    updateVoiceLabel();
    clearTimeout(timer);
    timer = setTimeout(next, 1000 * (m.rows[i + 1]?.s - row.s || 5));
  };
  // Use local voices only; fall back to timed captions when none is installed.
  const voices = synth?.getVoices().filter((v) => v.localService) || [];
  const srcMeta = LANG_META[sourceLang];
  const uiMeta = LANG_META[uiLang];
  const voice =
    voices.find((v) => srcMeta.voiceExact.test(v.lang)) ||
    voices.find((v) => srcMeta.voiceAny.test(v.lang)) ||
    voices.find((v) => uiMeta.voiceExact.test(v.lang)) ||
    voices.find((v) => uiMeta.voiceAny.test(v.lang));
  if (!voice) return silent();
  const useTranslated = !srcMeta.voiceAny.test(voice.lang);
  voiceMode = useTranslated ? 'translated' : 'original';
  updateVoiceLabel();
  const speech = new SpeechSynthesisUtterance(
    useTranslated ? translatedText(row) : sourceText(row),
  );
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
    by('playing').textContent = meetingName(m) + ' · ' + stamp(sec);
    by('recording').hidden = false;
  } catch {
    if (serial === run) report(tr().errAudio);
  }
}
audio.onended = pause;
function timeLink(m, sec) {
  const b = action('▶ ' + stamp(sec), () => seek(m, sec), 'stamp');
  b.title = tr().replayTitle(meetingName(m));
  return b;
}
function transcript(m, row, i) {
  const article = node('article');
  article.dataset.key = m.id + '-' + i;
  const line = node('div', null, 'line');
  line.append(timeLink(m, row.s), node('span', speakerName(row)));
  const warn = rowWarning(row, m);
  if (warn) line.append(node('strong', warn, 'warning'));
  const src = sourceText(row);
  const target = translatedText(row);
  const srcNode = highlight(src, target && target !== src ? 'source' : '');
  if (demo) srcNode.lang = LANG_META[sourceLang].bcp47;
  article.append(line, srcNode);
  if (target && target !== src) article.append(highlight(target));
  return article;
}
function task(m, item) {
  const wrap = node('div', null, 'task'),
    label = node('label'),
    box = node('input');
  box.type = 'checkbox';
  box.checked = item.done;
  label.append(box, todoText(item));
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
      report(tr().errTodo);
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
        m.rows.some((r) => Math.floor(r.s) === sec) ? timeLink(m, sec) : tr().unverifiedTime,
      );
      from = match.index + match[0].length;
    }
    article.append(t.slice(from));
  }
  return article;
}
function render() {
  const t = tr();
  const tabKeys = ['all', ...Object.keys(Trade.topics), 'summary', 'todos'];
  by('tabs').replaceChildren(
    ...tabKeys.map((key) => {
      const b = action(t.tabs[key], () => {
        tab = key;
        render();
      });
      b.setAttribute('aria-pressed', String(key === tab));
      return b;
    }),
  );
  const textMode = tab !== 'summary' && tab !== 'todos';
  by('flag').hidden = !textMode;
  by('find').placeholder = textMode ? t.findText : t.findTab(t.tabs[tab]);
  const words = by('find').value.trim().toLowerCase().split(/\s+/);
  const match = (text) => words.every((w) => text.toLowerCase().includes(w));
  let total = 0;
  by('columns').replaceChildren(
    ...shown.map((m) => {
      const section = node('section'),
        head = node('div', meetingName(m), 'heading'),
        body = node('div', null, 'content');
      head.append(node('small', m.date));
      section.append(head, body);
      if (tab === 'todos') {
        for (const todo of m.todos) if (match(todoText(todo))) body.append(task(m, todo));
      } else if (tab === 'summary') {
        for (const line of summaryText(m).split(/\r?\n/))
          if (line.trim() && match(line)) body.append(entry(m, line));
      } else {
        m.rows.forEach((r, i) => {
          const text = sourceText(r) + ' ' + (translatedText(r) || '');
          if (!match(text) || (Trade.topics[tab] && !Trade.topics[tab].test(text))) return;
          if (by('only').checked && !rowWarning(r, m)) return;
          body.append(transcript(m, r, i));
        });
      }
      total += body.childElementCount;
      if (!body.childElementCount)
        body.append(node('div', tab === 'todos' ? t.emptyTodos : t.emptyOther, 'empty'));
      return section;
    }),
  );
  const openTodos =
    tab === 'todos' ? shown.flatMap((m) => m.todos).filter((item) => !item.done).length : null;
  by('result').textContent = t.result(shown.length, total, openTodos);
  if (demo && current) caption(turn);
}
const option = (m) => new Option(meetingName(m) + ' · ' + m.date, m.id);
function syncSelectors(primary, second) {
  by('main').replaceChildren(...catalog.map(option));
  by('main').value = primary;
  by('other').replaceChildren(
    new Option(tr().noCompare, ''),
    ...catalog.filter((m) => m.id !== primary).map(option),
  );
  if (second && second !== primary) by('other').value = second;
}
async function load() {
  pause();
  report();
  const id = ++generation;
  const primary = by('main').value,
    second = by('other').value;
  syncSelectors(primary, second);
  const ids = [primary, by('other').value].filter(Boolean);
  by('columns').replaceChildren();
  by('result').textContent = tr().loading;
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
      playState = 'idle';
      voiceMode = '';
      updatePlayButton();
      updateVoiceLabel();
    }
    render();
  } catch {
    if (id === generation) {
      report(tr().errRead);
      by('result').textContent = '';
    }
  }
}
function setUiLanguage(next) {
  if (!I18N[next]) return;
  pause();
  uiLang = next;
  if (sourceLang === uiLang) sourceLang = defaultSourceLang(uiLang);
  voiceMode = '';
  applyChrome();
  syncSelectors(by('main').value, by('other').value);
  render();
}
function setSourceLanguage(next) {
  if (!SOURCE_LANGS.includes(next) || next === uiLang) return;
  pause();
  sourceLang = next;
  voiceMode = '';
  applyChrome();
  render();
}
async function init() {
  applyChrome();
  if (demo) {
    by('demo').hidden = false;
    window.speechSynthesis?.getVoices();
    catalog = samples;
  } else {
    catalog = await request('list', '');
    tab = '报价与数量';
  }
  if (!catalog.length) {
    report(tr().errEmpty);
    return;
  }
  syncSelectors(catalog[0].id, demo && catalog[1] ? catalog[1].id : '');
  by('main').onchange = by('other').onchange = load;
  by('only').onchange = by('find').oninput = render;
  by('switch-lang').onchange = (e) => setUiLanguage(e.target.value);
  by('source-lang').onchange = (e) => setSourceLanguage(e.target.value);
  by('play').onclick = () =>
    playState === 'playing' ? pause() : play(current, playState === 'ended' ? 0 : turn);
  by('next').onclick = () => play(current, Math.min(turn + 1, current.rows.length - 1));
  by('prev').onclick = () => play(current, Math.max(turn - 1, 0));
  by('stop').onclick = pause;
  window.addEventListener('pagehide', pause);
  await load();
}
init().catch(() => report(tr().errInit));
