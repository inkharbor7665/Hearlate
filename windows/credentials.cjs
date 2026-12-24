'use strict';
const fs = require('node:fs');

function createStore(file, storage) {
  const valid = (value) => typeof value === 'string' && /^[!-~]{1,2048}$/.test(value);
  function read() {
    if (!fs.existsSync(file)) throw Error('请先配置密钥');
    if (!storage.isEncryptionAvailable()) throw Error('Windows 本地加密不可用');
    try {
      const { x, d } = JSON.parse(storage.decryptString(fs.readFileSync(file)));
      if (!valid(x) || !valid(d)) throw Error();
      return { x, d };
    } catch {
      throw Error('请先配置密钥');
    }
  }
  function save(keys) {
    if (!valid(keys?.x) || !valid(keys?.d)) return { error: '请填写两项有效的 API 密钥' };
    if (!storage.isEncryptionAvailable()) return { error: 'Windows 加密服务不可用' };
    try {
      const sealed = storage.encryptString(JSON.stringify({ x: keys.x, d: keys.d }));
      fs.writeFileSync(file + '.new', sealed, { mode: 0o600 });
      fs.renameSync(file + '.new', file);
      return { ok: true };
    } catch {
      return { error: '密钥保存失败，请检查系统加密服务和目录权限' };
    }
  }
  function forget() {
    fs.rmSync(file, { force: true });
    fs.rmSync(file + '.new', { force: true });
    return { ok: true };
  }
  return { read, save, forget };
}
module.exports = { createStore };
