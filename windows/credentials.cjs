'use strict';
const fs = require('node:fs');
const path = require('node:path');

const validSecret = (value) => typeof value === 'string' && /^[!-~]{1,2048}$/.test(value);
const validServiceName = (name) =>
  typeof name === 'string' && /^[a-z0-9][a-z0-9._-]{1,80}$/i.test(name);

// 各家密钥的开头，和 Services.swift 一致。Google AI Studio 新建的以 AQ. 开头，旧的以 AIza 开头。
const KEY_PREFIXES = {
  xai: ['xai-'],
  openai: ['sk-'],
  qwen: ['sk-'],
  gemini: ['AIza', 'AQ.'],
  groq: ['gsk_'],
};

// 剪贴板里的文字像不像这家的密钥，不像返回空。没有固定开头的只看长度和字符。
function looksLikeKey(text, provider) {
  const key = String(text || '').trim();
  if (!validSecret(key) || key.length < 16 || key.includes('://')) return '';
  const prefixes = KEY_PREFIXES[provider];
  return !prefixes || prefixes.some((p) => key.startsWith(p)) ? key : '';
}

// 旧版只存 {x,d} 或 {x, provider:'xai'}。不能把损坏的双密钥记录当成用户选择了单服务。
// 新版多服务商格式为 { v: 2, providers: { [keyService]: secret } }。
function normalize(keys) {
  if (!keys || typeof keys !== 'object' || Array.isArray(keys)) return null;
  if (keys.v === 2) {
    if (!keys.providers || typeof keys.providers !== 'object' || Array.isArray(keys.providers)) {
      return null;
    }
    const clean = {};
    for (const [service, value] of Object.entries(keys.providers)) {
      if (!validServiceName(service) || !validSecret(value)) return null;
      clean[service] = value;
    }
    return { v: 2, providers: clean };
  }
  if (!validSecret(keys.x)) return null;
  if (keys.provider === 'xai' && keys.d === undefined) return { x: keys.x, provider: 'xai' };
  return keys.provider === undefined && validSecret(keys.d) ? { x: keys.x, d: keys.d } : null;
}

function toProviderMap(raw) {
  if (!raw) return {};
  if (raw.v === 2) return { ...raw.providers };
  const map = {};
  if (raw.x) map['hearlate-xai'] = raw.x;
  if (raw.d) map['hearlate-chat'] = raw.d;
  return map;
}

function createStore(file, storage) {
  function readRaw() {
    if (!fs.existsSync(file)) throw Error('请先配置密钥');
    if (!storage.isEncryptionAvailable()) throw Error('Windows 本地加密不可用');
    try {
      const keys = normalize(JSON.parse(storage.decryptString(fs.readFileSync(file))));
      if (!keys) throw Error();
      return keys;
    } catch {
      throw Error('请先配置密钥');
    }
  }

  function read() {
    return readRaw();
  }

  function writeSealed(value, saveConfig) {
    if (!storage.isEncryptionAvailable()) return { error: 'Windows 加密服务不可用' };
    try {
      fs.mkdirSync(path.dirname(file), { recursive: true });
      const sealed = storage.encryptString(JSON.stringify(value));
      fs.writeFileSync(file + '.new', sealed, { mode: 0o600 });
      // 配置切换成功后才能让新密钥生效。两个文件的替换必须同步完成。
      const publish = () => fs.renameSync(file + '.new', file);
      if (saveConfig) return saveConfig(publish);
      publish();
      return { ok: true };
    } catch {
      return { error: '密钥保存失败，请检查系统加密服务和目录权限' };
    } finally {
      try { fs.rmSync(file + '.new', { force: true }); } catch {}
    }
  }

  function save(keys, saveConfig) {
    const value = normalize(keys);
    if (!value) return { error: '请填写有效的 API 密钥' };
    if (value.v !== 2 && fs.existsSync(file)) {
      // 已经存过多家密钥时只更新这一两项，别家的密钥和群机器人地址要留着
      let current = null;
      try {
        current = readRaw();
      } catch {}
      if (current?.v === 2) {
        return writeSealed({ v: 2, providers: { ...current.providers, ...toProviderMap(value) } }, saveConfig);
      }
    }
    return writeSealed(value, saveConfig);
  }

  async function connect(keys, verify, saveConfig) {
    const value = normalize(keys);
    if (!value) return { error: '请填写有效的 API 密钥' };
    if (!storage.isEncryptionAvailable()) return { error: 'Windows 加密服务不可用' };
    const result = await verify(value);
    if (!result.ok) return result;
    const saved = save(value, saveConfig);
    return saved.ok ? { ok: true, sample: result.sample } : saved;
  }

  // 快速连接用：先拿这把密钥测一遍，通过了才保存，别家的密钥不动。
  async function connectProvider(service, secret, verify, { save: keep = true, saveConfig } = {}) {
    if (!validServiceName(service) || !validSecret(secret)) return { error: '请填写有效的 API 密钥' };
    if (keep && !storage.isEncryptionAvailable()) return { error: 'Windows 加密服务不可用' };
    const result = await verify(secret);
    if (!result.ok) return result;
    const saved = keep ? setKey(service, secret, saveConfig) : saveConfig?.() ?? { ok: true };
    return saved.ok ? { ok: true, sample: result.sample } : saved;
  }

  function readMap() {
    if (!fs.existsSync(file)) return {};
    try {
      return toProviderMap(readRaw());
    } catch {
      return {};
    }
  }

  function getKey(service, envName = '') {
    if (envName && process.env[envName]) return process.env[envName].trim();
    if (!service) return '';
    return readMap()[service] || '';
  }

  function hasKey(service, envName = '') {
    return !!getKey(service, envName);
  }

  function setKey(service, secret, saveConfig) {
    if (!validServiceName(service) || !validSecret(secret)) {
      return { error: '请填写有效的 API 密钥' };
    }
    const map = readMap();
    map[service] = secret;
    return writeSealed({ v: 2, providers: map }, saveConfig);
  }

  function deleteKey(service) {
    if (!validServiceName(service)) return { error: '服务名无效' };
    const map = readMap();
    delete map[service];
    if (!Object.keys(map).length) return forget();
    return writeSealed({ v: 2, providers: map });
  }

  function listSaved() {
    return Object.keys(readMap());
  }

  function forget() {
    fs.rmSync(file, { force: true });
    fs.rmSync(file + '.new', { force: true });
    return { ok: true };
  }

  return {
    read,
    save,
    connect,
    connectProvider,
    forget,
    readMap,
    getKey,
    hasKey,
    setKey,
    deleteKey,
    listSaved,
  };
}

module.exports = { createStore, looksLikeKey, normalize, toProviderMap };
