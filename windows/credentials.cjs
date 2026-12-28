'use strict';
const fs = require('node:fs');

// 旧版只存 {x,d}。不能把损坏的双密钥记录当成用户选择了单服务。
function normalize(keys) {
  const valid = (value) => typeof value === 'string' && /^[!-~]{1,2048}$/.test(value);
  if (!valid(keys?.x)) return null;
  if (keys.provider === 'xai' && keys.d === undefined) return { x: keys.x, provider: 'xai' };
  return keys.provider === undefined && valid(keys.d) ? { x: keys.x, d: keys.d } : null;
}
function createStore(file, storage) {
  function read() {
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
  function save(keys) {
    const value = normalize(keys);
    if (!value) return { error: '请填写有效的 API 密钥' };
    if (!storage.isEncryptionAvailable()) return { error: 'Windows 加密服务不可用' };
    try {
      const sealed = storage.encryptString(JSON.stringify(value));
      fs.writeFileSync(file + '.new', sealed, { mode: 0o600 });
      fs.renameSync(file + '.new', file);
      return { ok: true };
    } catch {
      return { error: '密钥保存失败，请检查系统加密服务和目录权限' };
    }
  }
  async function connect(keys, verify) {
    const value = normalize(keys);
    if (!value) return { error: '请填写有效的 API 密钥' };
    if (!storage.isEncryptionAvailable()) return { error: 'Windows 加密服务不可用' };
    const result = await verify(value);
    if (!result.ok) return result;
    const saved = save(value);
    return saved.ok ? { ok: true, sample: result.sample } : saved;
  }
  function forget() {
    fs.rmSync(file, { force: true });
    fs.rmSync(file + '.new', { force: true });
    return { ok: true };
  }
  return { read, save, connect, forget };
}
module.exports = { createStore };
