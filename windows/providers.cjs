'use strict';
const { loadCatalog, isLocalUrl, trimSlash } = require('./config.cjs');
const { NumberMask } = require('./privacy.cjs');
const { toProviderMap } = require('./credentials.cjs');

function resolveKeyFromSource(keySource, keyService, envName = '') {
  if (!keySource) return '';
  if (typeof keySource === 'function') return keySource(keyService, envName) || '';
  if (typeof keySource.getKey === 'function') return keySource.getKey(keyService, envName) || '';
  if (typeof keySource === 'object') {
    if (envName && process.env[envName]) return process.env[envName].trim();
    const map = toProviderMap(keySource);
    return map[keyService] || '';
  }
  return '';
}

function getSpeechEndpoint(cfg, stage = 'live') {
  const { speech } = loadCatalog();
  const id = stage === 'live' ? cfg.live_asr || 'xai' : cfg.final_asr || cfg.live_asr || 'xai';
  const raw = speech[id];
  if (!raw) return null;
  const live = stage === 'live';
  let model = live ? cfg.stt_live_model || '' : cfg.stt_model || '';
  if (live && !model && raw.model === raw.live_model && (cfg.final_asr || id) === id) {
    model = cfg.stt_model || '';
  }
  const stages = [cfg.final_asr || 'xai', cfg.live_asr || 'xai'];
  const owner = stages.includes('custom') ? 'custom' : stages[0];
  const ownUrl = cfg.stt_base_url || '';
  return {
    id,
    name: raw.name || id,
    api: raw.api || 'openai',
    baseUrl: trimSlash(ownUrl && owner === id ? ownUrl : raw.base_url || ''),
    keyService: raw.key_service || '',
    env: raw.env || '',
    keyOptional: !!raw.key_optional,
    keyUrl: raw.key_url || '',
    model: model || (live ? raw.live_model : raw.model) || '',
    stream: raw.stream || null,
    timing: raw.timing || 'words',
    hints: raw.hints || null,
    upload: raw.upload || null,
    diarize: !!raw.diarize,
  };
}

function getChatEndpoint(cfg, role = 'live', providerOverride = null, modelOverride = null) {
  const { chat } = loadCatalog();
  const id = providerOverride || cfg.chat_provider || 'xai';
  const raw = chat[id];
  if (!raw) return null;
  const field = `${role}_model`;
  const customModel = modelOverride != null ? modelOverride : cfg[field] || '';
  const ownUrl = providerOverride ? '' : cfg.chat_base_url || '';
  return {
    id,
    name: raw.name || id,
    api: raw.api || 'openai',
    baseUrl: trimSlash(ownUrl || raw.base_url || ''),
    keyService: raw.key_service || '',
    env: raw.env || '',
    keyOptional: !!raw.key_optional,
    keyUrl: raw.key_url || '',
    model: customModel || raw[field] || raw.live_model || '',
    limitField: raw.limit_field || 'max_tokens',
    fast: raw.fast || {},
    deep: raw.deep || {},
  };
}

function getFallbackChatEndpoint(cfg, role = 'live') {
  if (!cfg.fallback_provider || cfg.fallback_provider === cfg.chat_provider) return null;
  return getChatEndpoint(cfg, role, cfg.fallback_provider, cfg.fallback_model || null);
}

function isServiceReady(cfg, keySource) {
  const liveSpeech = getSpeechEndpoint(cfg, 'live');
  const finalSpeech = getSpeechEndpoint(cfg, 'final');
  if (!liveSpeech || !finalSpeech) return false;
  if (!liveSpeech.baseUrl || !liveSpeech.model) return false;
  if (!liveSpeech.keyOptional && !resolveKeyFromSource(keySource, liveSpeech.keyService, liveSpeech.env)) {
    return false;
  }
  if (!finalSpeech.keyOptional && !resolveKeyFromSource(keySource, finalSpeech.keyService, finalSpeech.env)) {
    return false;
  }
  const chat = getChatEndpoint(cfg, 'live');
  if (chat && chat.baseUrl && chat.model) {
    if (!chat.keyOptional && !resolveKeyFromSource(keySource, chat.keyService, chat.env)) {
      return false;
    }
  }
  return true;
}

function canTranslate(cfg, keySource) {
  const chat = getChatEndpoint(cfg, 'live');
  if (!chat || !chat.baseUrl || !chat.model) return false;
  return chat.keyOptional || !!resolveKeyFromSource(keySource, chat.keyService, chat.env);
}

function buildAuthHeaders(endpoint, key) {
  if (endpoint.api === 'anthropic') {
    return {
      'x-api-key': key,
      'anthropic-version': '2023-06-01',
    };
  }
  return key ? { Authorization: 'Bearer ' + key } : {};
}

function buildChatBody(endpoint, messages, { jsonMode = false, thinking = false, maxTokens = 4096, plain = false } = {}) {
  const extra = plain ? {} : { ...(thinking ? endpoint.deep : endpoint.fast) };
  if (endpoint.api === 'anthropic') {
    const system = messages
      .filter((m) => m.role === 'system')
      .map((m) => m.content)
      .join('\n\n');
    const turns = messages.filter((m) => m.role !== 'system');
    return {
      model: endpoint.model,
      max_tokens: maxTokens,
      ...(system ? { system } : {}),
      messages: turns,
      ...extra,
    };
  }
  const body = {
    model: endpoint.model,
    messages,
    [endpoint.limitField || 'max_tokens']: maxTokens,
    ...extra,
  };
  if (jsonMode && !plain) body.response_format = { type: 'json_object' };
  return body;
}

function extractChatText(endpoint, reply) {
  if (endpoint.api === 'anthropic') {
    const content = Array.isArray(reply?.content)
      ? reply.content
          .filter((b) => b && b.type === 'text' && typeof b.text === 'string')
          .map((b) => b.text)
          .join('')
      : '';
    const cut = reply?.stop_reason === 'max_tokens' || reply?.stop_reason === 'refusal';
    if (cut || !content.trim()) throw Error('返回内容不完整');
    return content.trim();
  }
  const choice = reply?.choices?.[0];
  const content = choice?.message?.content;
  if (
    choice?.finish_reason === 'length' ||
    typeof content !== 'string' ||
    !content.trim()
  ) {
    throw Error('返回内容不完整');
  }
  return content.trim();
}

async function fetchJson(url, { method = 'POST', headers = {}, body, timeout = 30000, kind = '服务' } = {}) {
  let res;
  try {
    res = await fetch(url, {
      method,
      headers,
      body,
      redirect: 'error',
      signal: AbortSignal.timeout(timeout),
    });
  } catch {
    throw Error(kind + '网络超时或无法连接');
  }
  if (!res.ok) {
    throw Object.assign(Error(kind + '返回 HTTP ' + res.status), { status: res.status });
  }
  return res.json();
}

async function askChat(
  endpoint,
  key,
  messages,
  {
    jsonMode = false,
    thinking = false,
    maxTokens = 4096,
    timeout = 30000,
    hideNumbers = false,
    retries = 1,
    kind = '翻译服务',
  } = {},
) {
  if (!endpoint?.baseUrl) throw Object.assign(Error(`请先填写 ${endpoint?.name || ''} 的服务地址`), { status: 400 });
  if (!endpoint?.model) throw Object.assign(Error(`请先为 ${endpoint?.name || ''} 选择模型`), { status: 400 });
  if (!endpoint.keyOptional && !key) {
    throw Object.assign(Error(`请先配置 ${endpoint.name} 的密钥`), { status: 401 });
  }

  const mask = hideNumbers && !isLocalUrl(endpoint.baseUrl) ? new NumberMask() : null;
  const maskedMessages = mask
    ? messages.map((m) => ({ ...m, content: mask.hide(m.content) }))
    : messages;

  const url = endpoint.baseUrl + (endpoint.api === 'anthropic' ? '/messages' : '/chat/completions');
  const headers = {
    ...buildAuthHeaders(endpoint, key),
    'Content-Type': 'application/json',
  };

  async function attempt(plain) {
    const body = JSON.stringify(
      buildChatBody(endpoint, maskedMessages, { jsonMode, thinking, maxTokens, plain }),
    );
    let lastError;
    for (let i = 0; i < Math.max(1, retries); i++) {
      try {
        const reply = await fetchJson(url, { method: 'POST', headers, body, timeout, kind });
        const text = extractChatText(endpoint, reply);
        return mask ? mask.show(text) : text;
      } catch (e) {
        lastError = e;
        if (e.status === 400 || e.status === 422) throw e;
        if ([401, 402, 403, 404, 413].includes(e.status)) throw e;
        if (i + 1 < retries) await new Promise((r) => setTimeout(r, 1500 * (i + 1)));
      }
    }
    throw lastError;
  }

  try {
    return await attempt(false);
  } catch (e) {
    if (e.status === 400 || e.status === 422) {
      return attempt(true);
    }
    throw e;
  }
}

class ChatRouter {
  constructor(cfg, keySource) {
    this.cfg = cfg;
    this.keySource = keySource;
    this.liveFailures = 0;
    this.fallbackUntil = 0;
  }

  endpoints(role) {
    const primary = getChatEndpoint(this.cfg, role);
    const fallback = getFallbackChatEndpoint(this.cfg, role);
    const list = [];
    if (role === 'live' && fallback && Date.now() < this.fallbackUntil) {
      list.push({ endpoint: fallback, isPrimary: false });
      if (primary) list.push({ endpoint: primary, isPrimary: true });
    } else {
      if (primary) list.push({ endpoint: primary, isPrimary: true });
      if (fallback) list.push({ endpoint: fallback, isPrimary: false });
    }
    return list;
  }

  async ask(role, messages, opts = {}) {
    const targets = this.endpoints(role);
    if (!targets.length) throw Error('未配置翻译与纪要服务');
    let lastError;
    for (const { endpoint, isPrimary } of targets) {
      const key = resolveKeyFromSource(this.keySource, endpoint.keyService, endpoint.env);
      try {
        const result = await askChat(endpoint, key, messages, {
          ...opts,
          hideNumbers: !!this.cfg.hide_numbers,
        });
        if (role === 'live' && isPrimary) this.liveFailures = 0;
        return result;
      } catch (e) {
        lastError = e;
        if (role === 'live' && isPrimary) {
          this.liveFailures += 1;
          if (this.liveFailures >= 3) {
            this.fallbackUntil = Date.now() + 60000;
            this.liveFailures = 0;
          }
        }
      }
    }
    throw lastError;
  }
}

async function listModels(endpoint, key) {
  if (!endpoint?.baseUrl) return [];
  const headers = buildAuthHeaders(endpoint, key);
  const url = endpoint.baseUrl + '/models';
  const reply = await fetchJson(url, { method: 'GET', headers, timeout: 10000, kind: '模型列表' });
  const items = Array.isArray(reply?.data) ? reply.data : Array.isArray(reply?.models) ? reply.models : [];
  return items
    .map((x) => (typeof x === 'string' ? x : x?.id || x?.name || ''))
    .filter(Boolean)
    .sort();
}

function describeStatusError(stage, e) {
  const reason =
    {
      400: '请检查密钥和模型是否可用',
      401: '密钥无效，请重新复制',
      402: '账户余额不足',
      403: '密钥没有所需权限',
      404: '模型不可用或服务地址有误',
      429: '请求过多或额度不足',
    }[e?.status] || (e?.message ? e.message : '请检查网络和服务权限后重试');
  return `${stage}测试失败，${reason}。`;
}

async function testChatProvider(cfg, keyOverride = null) {
  const endpoint = getChatEndpoint(cfg, 'live');
  if (!endpoint) return { error: '未选择翻译服务' };
  const key = keyOverride != null ? keyOverride : '';
  try {
    const source = 'See you on Friday.';
    const translation = await askChat(
      endpoint,
      key,
      [
        { role: 'system', content: 'Translate into Chinese. Return only the translation.' },
        { role: 'user', content: source },
      ],
      { maxTokens: 256, timeout: 15000, retries: 1, kind: '翻译服务' },
    );
    return { ok: true, sample: `${source} → ${translation.slice(0, 120)}` };
  } catch (e) {
    return { error: describeStatusError('翻译', e) };
  }
}

module.exports = {
  resolveKeyFromSource,
  getSpeechEndpoint,
  getChatEndpoint,
  getFallbackChatEndpoint,
  isServiceReady,
  canTranslate,
  buildAuthHeaders,
  buildChatBody,
  extractChatText,
  fetchJson,
  askChat,
  ChatRouter,
  listModels,
  describeStatusError,
  testChatProvider,
};
