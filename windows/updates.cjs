'use strict';

// 与 Updates.swift 对齐的新版检查：只问 GitHub 最新正式版有没有 Windows-x64.exe，不自动下载或发送任何会议数据。

const RELEASE_PAGE = 'https://github.com/inkharbor7665/Hearlate/releases/latest';
const RELEASE_API = 'https://api.github.com/repos/inkharbor7665/Hearlate/releases/latest';

function parseNumbers(version) {
  const parts = String(version || '').split('.');
  if (parts.length < 1 || parts.length > 4) return null;
  if (!parts.every((p) => /^\d+$/.test(p))) return null;
  return parts.map(Number);
}

function isNewer(a, b) {
  const x = parseNumbers(a);
  const y = parseNumbers(b);
  if (!x || !y) return false;
  const len = Math.max(x.length, y.length);
  for (let i = 0; i < len; i++) {
    const xv = x[i] || 0;
    const yv = y[i] || 0;
    if (xv !== yv) return xv > yv;
  }
  return false;
}

function parseLatestWindowsVersion(payload) {
  if (!payload || typeof payload !== 'object' || typeof payload.tag_name !== 'string') {
    throw Error('版本信息无效');
  }
  const tag = payload.tag_name.trim();
  const version = tag.startsWith('v') ? tag.slice(1) : tag;
  if (!parseNumbers(version)) throw Error('版本号无效');
  const assets = Array.isArray(payload.assets) ? payload.assets : [];
  const hasWin = assets.some((a) => typeof a?.name === 'string' && a.name.endsWith('Windows-x64.exe'));
  return hasWin ? version : null;
}

async function checkForUpdate(currentVersion, fetcher = null) {
  const fetchJson =
    fetcher ||
    (async () => {
      const res = await fetch(RELEASE_API, {
        headers: {
          Accept: 'application/vnd.github+json',
          'User-Agent': 'Hearlate',
        },
        redirect: 'error',
        signal: AbortSignal.timeout(20000),
      });
      if (!res.ok) throw Error(`GitHub HTTP ${res.status}`);
      return res.json();
    });

  const payload = await fetchJson();
  const latest = parseLatestWindowsVersion(payload);
  if (latest && isNewer(latest, currentVersion)) {
    return { status: 'available', version: latest, page: RELEASE_PAGE };
  }
  return { status: 'latest', version: currentVersion, page: RELEASE_PAGE };
}

module.exports = {
  RELEASE_PAGE,
  RELEASE_API,
  parseNumbers,
  isNewer,
  parseLatestWindowsVersion,
  checkForUpdate,
};
