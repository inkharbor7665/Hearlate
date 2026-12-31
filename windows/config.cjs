'use strict';
const fs = require('node:fs');
const path = require('node:path');

function resolveSharedDir() {
  const candidates = [
    process.resourcesPath ? path.join(process.resourcesPath, 'shared') : null,
    path.resolve(__dirname, '../meeting_translate'),
    path.resolve(__dirname, 'shared'),
  ].filter(Boolean);
  for (const dir of candidates) {
    if (fs.existsSync(path.join(dir, 'providers.json'))) return dir;
  }
  throw Error('找不到共享服务配置文件 providers.json');
}

let cachedCatalog = null;
function loadCatalog() {
  if (cachedCatalog) return cachedCatalog;
  const dir = resolveSharedDir();
  const readJson = (name) => JSON.parse(fs.readFileSync(path.join(dir, name), 'utf8'));
  const rawProviders = readJson('providers.json');
  // Windows 不包含 macOS 专属系统识别（system）和 MLX 本机 Whisper（whisper）
  const speech = {};
  for (const [id, info] of Object.entries(rawProviders.speech || {})) {
    if (id === 'system' || id === 'whisper') continue;
    speech[id] = info;
  }
  const chat = { ...(rawProviders.chat || {}) };
  const languages = readJson('languages.json');
  const templates = fs.existsSync(path.join(dir, 'templates.json')) ? readJson('templates.json') : {};
  cachedCatalog = { dir, speech, chat, languages, templates };
  return cachedCatalog;
}

const DEFAULTS = Object.freeze({
  ui_language: 'zh-Hans',
  language: 'auto',
  target_language: 'zh-Hans',
  live_asr: 'xai',
  final_asr: 'xai',
  stt_model: '',
  stt_live_model: '',
  stt_base_url: '',
  chat_provider: 'xai',
  chat_base_url: '',
  live_model: '',
  final_model: '',
  summary_model: '',
  fallback_provider: '',
  fallback_model: '',
  hide_numbers: false,
  meeting_context: '',
  vocabulary: '',
  replacements: {},
  summary_template: 'general',
  summary_instructions: '',
  auto_title: true,
  notes_dir: '',
  check_updates: true,
  skipped_update: '',
  diarize: false,
  exports: ['srt', 'md'],
  compact: false,
  hide_from_share: false,
  live_minutes: true,
  caption_calibration: true,
  ai_term_correction: true,
  caption_size: 22,
  caption_opacity: 90,
  caption_original: true,
  caption_highlight: true,
  record_hotkey: '',
  mark_hotkey: '',
  meeting_mode: 'online',
});

const UI_LANGUAGES = new Set(['auto', 'zh-Hans', 'en', 'es', 'pt-BR']);
const EXPORT_FORMATS = new Set(['srt', 'vtt', 'md', 'csv', 'json', 'docx', 'txt']);
const LOCAL_HOSTS = new Set(['localhost', '127.0.0.1', '::1', '[::1]']);

function validAddress(text) {
  if (!text) return true;
  try {
    const u = new URL(String(text).trim());
    if (!u.hostname || u.username || u.password || u.search || u.hash) return false;
    return u.protocol === 'https:' || (u.protocol === 'http:' && LOCAL_HOSTS.has(u.hostname));
  } catch {
    return false;
  }
}

function isLocalUrl(text) {
  try {
    const u = new URL(String(text || '').trim());
    return LOCAL_HOSTS.has(u.hostname);
  } catch {
    return false;
  }
}

function trimSlash(url) {
  const s = String(url || '').trim();
  return s.endsWith('/') ? s.slice(0, -1) : s;
}

function normalizeConfig(raw) {
  const catalog = loadCatalog();
  const cfg = { ...DEFAULTS, replacements: {}, exports: [...DEFAULTS.exports] };
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return cfg;

  const speechIds = new Set(Object.keys(catalog.speech));
  const chatIds = new Set(Object.keys(catalog.chat));
  const langCodes = new Set(['auto', ...catalog.languages.map((l) => l.code)]);
  const targetCodes = new Set([
    'zh-Hans',
    'zh-Hant',
    ...catalog.languages.map((l) => l.code).filter((c) => c !== 'zh'),
  ]);

  if (UI_LANGUAGES.has(raw.ui_language)) cfg.ui_language = raw.ui_language;
  if (langCodes.has(raw.language)) cfg.language = raw.language;
  if (targetCodes.has(raw.target_language)) cfg.target_language = raw.target_language;
  if (speechIds.has(raw.live_asr)) cfg.live_asr = raw.live_asr;
  if (speechIds.has(raw.final_asr)) cfg.final_asr = raw.final_asr;
  if (chatIds.has(raw.chat_provider)) cfg.chat_provider = raw.chat_provider;
  if (raw.fallback_provider === '' || chatIds.has(raw.fallback_provider)) {
    cfg.fallback_provider = raw.fallback_provider || '';
  }

  for (const field of [
    'stt_model',
    'stt_live_model',
    'live_model',
    'final_model',
    'summary_model',
    'fallback_model',
    'summary_template',
    'record_hotkey',
    'mark_hotkey',
    'skipped_update',
  ]) {
    if (typeof raw[field] === 'string') cfg[field] = raw[field].trim().slice(0, 200);
  }
  if (typeof raw.notes_dir === 'string') cfg.notes_dir = raw.notes_dir.trim().slice(0, 500);
  for (const field of ['meeting_context', 'vocabulary', 'summary_instructions']) {
    if (typeof raw[field] === 'string') cfg[field] = raw[field].trim().slice(0, 4000);
  }
  for (const field of ['stt_base_url', 'chat_base_url']) {
    if (typeof raw[field] === 'string' && validAddress(raw[field].trim())) {
      cfg[field] = trimSlash(raw[field].trim());
    }
  }
  for (const field of [
    'hide_numbers',
    'diarize',
    'compact',
    'hide_from_share',
    'live_minutes',
    'caption_calibration',
    'ai_term_correction',
    'caption_original',
    'caption_highlight',
    'auto_title',
    'check_updates',
  ]) {
    if (typeof raw[field] === 'boolean') cfg[field] = raw[field];
  }
  if (typeof raw.caption_size === 'number' && Number.isFinite(raw.caption_size)) {
    cfg.caption_size = Math.max(14, Math.min(36, Math.round(raw.caption_size)));
  }
  if (typeof raw.caption_opacity === 'number' && Number.isFinite(raw.caption_opacity)) {
    cfg.caption_opacity = Math.max(50, Math.min(100, Math.round(raw.caption_opacity)));
  }
  if (raw.meeting_mode === 'online' || raw.meeting_mode === 'in_person') {
    cfg.meeting_mode = raw.meeting_mode;
  }
  if (Array.isArray(raw.exports)) {
    cfg.exports = [...new Set(raw.exports.filter((x) => EXPORT_FORMATS.has(x)))];
  }
  if (raw.replacements && typeof raw.replacements === 'object' && !Array.isArray(raw.replacements)) {
    const clean = {};
    for (const [k, v] of Object.entries(raw.replacements)) {
      const wrong = String(k || '').trim().slice(0, 80);
      const right = String(v || '').trim().slice(0, 80);
      if (wrong && right && wrong !== right) clean[wrong] = right;
    }
    cfg.replacements = clean;
  }
  return cfg;
}

function validatePatch(patch) {
  if (!patch || typeof patch !== 'object' || Array.isArray(patch)) {
    return '配置格式无效';
  }
  const catalog = loadCatalog();
  if ('stt_base_url' in patch && patch.stt_base_url && !validAddress(patch.stt_base_url)) {
    return '语音识别服务地址无效（仅支持 HTTPS 或本机 HTTP）';
  }
  if ('chat_base_url' in patch && patch.chat_base_url && !validAddress(patch.chat_base_url)) {
    return '翻译服务地址无效（仅支持 HTTPS 或本机 HTTP）';
  }
  if ('live_asr' in patch && !catalog.speech[patch.live_asr]) return '不支持的实时识别服务';
  if ('final_asr' in patch && !catalog.speech[patch.final_asr]) return '不支持的会后识别服务';
  if ('chat_provider' in patch && !catalog.chat[patch.chat_provider]) return '不支持的翻译服务';
  if (
    'fallback_provider' in patch &&
    patch.fallback_provider &&
    !catalog.chat[patch.fallback_provider]
  ) {
    return '不支持的备用翻译服务';
  }
  return null;
}

function createConfigStore(file) {
  function read() {
    if (!fs.existsSync(file)) return normalizeConfig({});
    try {
      return normalizeConfig(JSON.parse(fs.readFileSync(file, 'utf8')));
    } catch {
      return normalizeConfig({});
    }
  }
  function save(next, publishKeys) {
    const err = validatePatch(next);
    if (err) return { error: err };
    const merged = normalizeConfig({ ...read(), ...next });
    fs.mkdirSync(path.dirname(file), { recursive: true });
    // 先保留旧配置。新地址落盘之前不替换密钥，密钥替换失败则恢复旧地址。
    const tmp = file + '.tmp';
    const backup = file + '.rollback';
    const hadConfig = publishKeys && fs.existsSync(file);
    let rollbackFailed = false;
    try {
      fs.writeFileSync(tmp, JSON.stringify(merged, null, 2));
      if (hadConfig) fs.copyFileSync(file, backup);
      fs.renameSync(tmp, file);
      if (publishKeys) {
        try {
          publishKeys();
        } catch (error) {
          rollbackFailed = true;
          if (hadConfig) fs.renameSync(backup, file);
          else fs.unlinkSync(file);
          rollbackFailed = false;
          throw error;
        }
      }
      return { ok: true, config: merged };
    } finally {
      try { fs.rmSync(tmp, { force: true }); } catch {}
      if (hadConfig && !rollbackFailed) {
        try { fs.rmSync(backup, { force: true }); } catch {}
      }
    }
  }
  return { read, save };
}

// 旧版没有 config.json，用不用 DeepSeek 只看密钥记录。第一次启动先写进配置，
// 免得之后保存别的设置时按默认值换成 xAI。
function migrateLegacyChat(store, file, keys) {
  if (fs.existsSync(file) || !keys?.d || keys.v === 2 || keys.provider === 'xai') return false;
  return !!store.save({ chat_provider: 'deepseek' }).ok;
}

// 快速连接：同一家同时做识别、翻译和纪要，共用一把密钥，而且都有默认模型。
// 挑选规则和 Services.swift、providers.py 里的一致。
const STANDARD_ORDER = ['qwen', 'openai', 'xai', 'gemini', 'groq', 'mistral'];
const RECOMMENDED_STANDARD = ['qwen', 'openai'];
// 切到快速连接时要清掉的自定义项，免得把密钥发到另一家的地址
const CUSTOM_FIELDS = [
  'chat_base_url',
  'stt_base_url',
  'stt_model',
  'stt_live_model',
  'live_model',
  'final_model',
  'summary_model',
  'fallback_provider',
  'fallback_model',
];

function standardProviders() {
  const { speech, chat } = loadCatalog();
  const rank = (id) => (STANDARD_ORDER.indexOf(id) + 1 || STANDARD_ORDER.length + 1);
  return Object.keys(chat)
    .filter((id) => {
      const c = chat[id];
      const s = speech[id];
      return (
        s &&
        !c.key_optional &&
        !s.key_optional &&
        c.base_url &&
        s.base_url &&
        c.key_service &&
        c.key_service === s.key_service &&
        c.live_model &&
        c.final_model &&
        c.summary_model &&
        s.model &&
        s.live_model
      );
    })
    .sort((a, b) => rank(a) - rank(b));
}

function standardPatch(id) {
  return {
    ...Object.fromEntries(CUSTOM_FIELDS.map((field) => [field, ''])),
    live_asr: id,
    final_asr: id,
    chat_provider: id,
  };
}

// 当前配置属于快速连接时返回服务商，自己改过地址、模型或备用服务的返回空。
function standardProvider(cfg) {
  const id = cfg.chat_provider;
  const plain = CUSTOM_FIELDS.every((field) => field === 'fallback_model' || !cfg[field]);
  return plain && cfg.live_asr === id && cfg.final_asr === id && standardProviders().includes(id) ? id : null;
}

function sameLanguage(source, target) {
  return source === target || (source === 'zh' && target === 'zh-Hans');
}

module.exports = {
  DEFAULTS,
  EXPORT_FORMATS,
  LOCAL_HOSTS,
  UI_LANGUAGES,
  resolveSharedDir,
  loadCatalog,
  validAddress,
  isLocalUrl,
  trimSlash,
  normalizeConfig,
  validatePatch,
  createConfigStore,
  migrateLegacyChat,
  RECOMMENDED_STANDARD,
  standardProviders,
  standardPatch,
  standardProvider,
  sameLanguage,
};
