'use strict';
const $ = (id) => document.getElementById(id),
  api = window.meeting;
let mic,
  desktop,
  ctx,
  node,
  stopAck,
  interval,
  meeting = false,
  active = false,
  started = 0,
  mode = 'normal',
  last = '',
  hasDraft = false,
  heard = false,
  shareHidden = false;
const tracks = () => [...(mic?.getTracks() || []), ...(desktop?.getTracks() || [])];
function note(msg = '') {
  $('message').hidden = !msg;
  $('message').textContent = msg;
}
function show(sel) {
  note();
  $('demo').hidden = sel === 'working';
  $('overlay').hidden = sel !== 'overlay';
  $('home').hidden = sel === 'overlay';
  for (const id of ['setup', 'onboard', 'settings', 'working']) $(id).hidden = id !== sel;
}
function highlight(target, txt) {
  const el = $(target);
  el.replaceChildren();
  for (const part of String(txt).split(
    /((?:R\$|US\$|USD|BRL|￥|\$)?\s*\d+(?:[.,:/-]\d+)*(?:\s*(?:%|％|吨|公斤|千克|毫克|克|万元|美元|雷亚尔|元|年|月|日|kg|mg|g\/t|ppm|FTU))?)/gi,
  )) {
    if (/\d/.test(part)) {
      const tag = document.createElement('mark');
      tag.textContent = part;
      el.append(tag);
    } else el.append(part);
  }
  el.scrollTop = el.scrollHeight;
}
function resetCaption() {
  last = '';
  hasDraft = false;
  heard = false;
  mode = 'normal';
  $('log').replaceChildren();
  $('log').hidden = true;
  $('overlay').classList.remove('slim');
  $('compact').textContent = '精简';
  $('history').textContent = '回看 ↗';
  $('last').textContent = '';
  $('current').textContent = '正在听对方说话…';
  $('source').textContent = '';
  $('language').textContent = $('lang').selectedOptions[0].text + ' → 中文';
  $('state').textContent = '连接中';
  $('clock').textContent = '00:00';
}
function time(s) {
  return [Math.floor(s / 60), s % 60].map((x) => String(x).padStart(2, '0')).join(':');
}
async function home(msg = '') {
  await api.cmd('size', 'home');
  const data = await api.cmd('state');
  active = !!data.active;
  $('review').disabled = !data.list?.some((entry) => entry.done);
  if (active) await loadProfiles();
  $('xKey').value = $('dKey').value = '';
  $('cancel').hidden = !active;
  $('legacyChoice').hidden = !data.legacy;
  $('legacy').checked = !!data.legacy;
  $('route').textContent = data.legacy ? '声音发往 xAI，文字发往 DeepSeek。' : '音频和文字发往 xAI。';
  updateKeys();
  show(active ? 'setup' : 'onboard');
  $('meetings').replaceChildren();
  if (!data.list?.length) $('meetings').textContent = '会议结束后，可在这里查看全文和纪要。';
  for (const entry of data.list || []) {
    const el = document.createElement('div'),
      name = document.createElement('span');
    el.className = 'entry';
    name.textContent = entry.name;
    name.title = entry.name;
    const date = document.createElement('small'),
      id = entry.id;
    date.textContent =
      id.slice(4, 6) + '/' + id.slice(6, 8) + ' ' + id.slice(9, 11) + ':' + id.slice(11, 13);
    el.append(name, date);
    if (!entry.done) {
      const btn = document.createElement('button');
      btn.textContent = '重新整理';
      btn.onclick = () => finish(id);
      el.append(btn);
    }
    const open = document.createElement('button');
    open.textContent = '打开 ↗';
    open.onclick = () => api.cmd('open', id);
    el.append(open);
    $('meetings').append(el);
  }
  note(msg || data.error);
}
function setMode(next) {
  mode = mode === next ? 'normal' : next;
  $('overlay').classList.toggle('slim', mode === 'compact');
  $('log').hidden = mode !== 'history';
  $('history').textContent = mode === 'history' ? '收起' : '回看 ↗';
  $('compact').textContent = mode === 'compact' ? '展开' : '精简';
  api.cmd('size', mode);
  if (mode === 'history') $('log').scrollTop = $('log').scrollHeight;
}
$('compact').onclick = () => setMode('compact');
$('history').onclick = () => setMode('history');
$('hideOverlay').onclick = () => api.cmd('min');
$('shareHide').onclick = async () => {
  shareHidden = !shareHidden;
  await api.cmd('shareHide', shareHidden);
  $('shareHide').textContent = shareHidden ? '已隐藏' : '防共享';
};
$('min').onclick = () => api.cmd('min');
$('close').onclick = () => api.cmd('close');
$('demo').onclick = () => api.cmd('demo');
$('review').onclick = () => api.cmd('review');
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
    new Option('选择客户词库', ''),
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
  if (!$('terms').value.trim()) return note('先填写本场词表。');
  $('profileName').value = $('customer').value;
  $('book').returnValue = 'cancel';
  $('book').showModal();
};
$('book').onclose = () => {
  if ($('book').returnValue !== 'save') return;
  const name = $('profileName').value.trim();
  if (!name) return note('请填写客户名称。');
  loadProfiles({ name, terms: $('terms').value });
};
$('removeTerms').onclick = async () => {
  if (!confirm('删除所选客户词库？')) return;
  await loadProfiles({ name: $('customer').value, remove: true });
  $('terms').value = '';
};
$('folder').onclick = () => api.cmd('open', 'root');
$('manage').onclick = () => show('settings');
$('change').onclick = () => show('onboard');
$('siteX').onclick = () => api.cmd('site', 'x');
$('siteD').onclick = () => api.cmd('site', 'd');
$('cancel').onclick = $('back').onclick = () => home();
$('forget').onclick = async () => {
  if (!confirm('确认从这台电脑移除密钥？再次使用需要重新填写。')) return;
  const result = await api.cmd('forget');
  if (result.error) note(result.error);
  else await home();
};
function updateKeys() {
  const legacy = $('legacy').checked;
  $('secondKey').hidden = !legacy;
  $('intro').textContent = legacy
    ? '原配置使用 xAI 识别、DeepSeek 翻译和写纪要。取消勾选可改为只用 xAI。'
    : '一把 xAI Grok 密钥即可开启实时字幕、翻译和会后纪要。';
  $('destination').textContent = legacy ? '声音发往 xAI，文字发往 DeepSeek。' : '音频和文字发往 xAI。';
  $('saveKeys').textContent = !legacy && !$('xKey').value.trim() ? '粘贴并连接' : '验证并保存';
}
$('legacy').onchange = () => {
  $('dKey').value = '';
  updateKeys();
};
$('xKey').oninput = updateKeys;
for (const id of ['xKey', 'dKey']) {
  $(id).onkeydown = (e) => {
    if (e.key === 'Enter') $('saveKeys').click();
  };
}
$('saveKeys').onclick = async () => {
  const x = $('xKey').value.trim(),
    d = $('dKey').value.trim(),
    legacy = $('legacy').checked;
  if (legacy && (!x || !d)) return note('请填写两项 API 密钥。');
  const controls = ['saveKeys', 'cancel', 'xKey', 'dKey', 'legacy'];
  for (const id of controls) $(id).disabled = true;
  $('saveKeys').textContent = '正在验证语音、翻译和纪要…';
  note();
  try {
    const request = legacy ? { x, d } : x ? { x, provider: 'xai' } : { paste: true };
    const r = await api.cmd('saveKeys', request);
    if (r.ok) await home('实时识别、会后转写、翻译和纪要均已通过测试。 ' + (r.sample || ''));
    else note(r.error);
  } catch {
    note('验证未完成，请重试。');
  } finally {
    for (const id of controls) $(id).disabled = false;
    updateKeys();
  }
};
async function release() {
  clearInterval(interval);
  if (node && ctx?.state === 'running') {
    await new Promise((resolve) => {
      stopAck = resolve;
      node.port.postMessage('flush');
      setTimeout(resolve, 450);
    });
  }
  for (const t of tracks()) t.stop();
  node?.disconnect();
  await ctx?.close().catch(() => {});
  ctx = node = desktop = mic = null;
}
async function start() {
  $('start').disabled = true;
  note('正在连接电脑声音…');
  resetCaption();
  try {
    desktop = await navigator.mediaDevices.getDisplayMedia({
      audio: { echoCancellation: false, noiseSuppression: false, autoGainControl: false },
      video: { frameRate: 1 },
    });
    for (const t of desktop.getVideoTracks()) t.enabled = false;
    if (!desktop.getAudioTracks().length) throw Error('没有获取到电脑声音，请确认播放设备正常。');
    if ($('mic').checked) {
      try {
        mic = await navigator.mediaDevices.getUserMedia({
          audio: { echoCancellation: true, noiseSuppression: true },
        });
      } catch {
        throw Error('无法打开麦克风。请检查权限，或取消勾选后只录电脑声音。');
      }
    }
    ctx = new AudioContext({ sampleRate: 16000 });
    await ctx.audioWorklet.addModule('audio.js');
    node = new AudioWorkletNode(ctx, 'capture', {
      numberOfInputs: 2,
      numberOfOutputs: 1,
      outputChannelCount: [1],
    });
    ctx.createMediaStreamSource(desktop).connect(node, 0, 0);
    if (mic) ctx.createMediaStreamSource(mic).connect(node, 0, 1);
    await ctx.resume();
    if (ctx.sampleRate !== 16000 || ctx.state !== 'running')
      throw Error('无法启动 16 kHz 采集，请检查播放设备。');
    const result = await api.cmd('begin', {
      name: $('name').value.trim(),
      terms: $('terms').value,
      lang: $('lang').value,
      mic: !!mic,
    });
    if (!result.ok) throw Error(result.error);
    meeting = true;
    started = Date.now();
    show('overlay');
    node.port.onmessage = (e) => {
      if (!e.data) {
        stopAck?.();
        return;
      }
      api.send(e.data);
      const pcm = new Int16Array(e.data);
      let level = 0;
      for (let i = 0; i < pcm.length; i += 2) level = Math.max(level, Math.abs(pcm[i]));
      if (level > 85) heard = true;
      Array.from($('signal').children).forEach(
        (el, i) => (el.style.opacity = level > 65 * Math.pow(3, i) ? 1 : 0.3),
      );
    };
    node.connect(ctx.destination);
    desktop.getAudioTracks()[0].onended = () => {
      if (meeting) finish();
    };
    if (mic)
      mic.getAudioTracks()[0].onended = () => {
        $('state').textContent = '麦克风已断开';
      };
    interval = setInterval(() => {
      const sec = Math.floor((Date.now() - started) / 1000);
      $('clock').textContent = time(sec);
      if (sec > 15 && !heard) $('state').textContent = '尚未听到电脑声音';
      else if (heard && $('state').textContent === '尚未听到电脑声音')
        $('state').textContent = '录音中';
    }, 500);
  } catch (e) {
    await release();
    if (meeting) {
      meeting = false;
      await api.cmd('end');
    }
    await home(
      e.name === 'NotAllowedError' ? '未获得系统音频权限，请检查 Windows 权限。' : e.message,
    );
  } finally {
    $('start').disabled = false;
  }
}
async function finish(id) {
  if (!id && !meeting) return;
  meeting = false;
  show('working');
  $('step').textContent = '正在保存录音';
  if (!id) await release();
  await api.cmd('size', 'home');
  const result = await api.cmd(id ? 'retry' : 'end', id);
  await home(result?.error || '整理完成，请在会议记录中打开。');
}
$('start').onclick = start;
$('end').onclick = () => finish();
api.events(async (kind, data) => {
  if (kind === 'progress') {
    $('step').textContent = data;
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
  if (!meeting) return;
  if (kind === 'state') $('state').textContent = data;
  if (kind === 'draft' || kind === 'source') {
    hasDraft = kind === 'draft' && !!data.zh;
    highlight('source', data.text);
    if (data.zh) {
      highlight('last', last);
      highlight('current', data.zh);
    }
  }
  if (kind === 'line') {
    const html = document.createElement('div'),
      small = document.createElement('small');
    small.textContent = time(Math.floor(data.sec)) + '　' + data.text;
    const value = data.zh || '译文暂缺 · ' + data.text;
    html.append(small, value);
    const box = $('log'),
      follow = box.scrollHeight - box.scrollTop - box.clientHeight < 45;
    box.append(html);
    if (follow) box.scrollTop = box.scrollHeight;
    if (!hasDraft) {
      highlight('last', last);
      highlight('current', value);
      highlight('source', data.text);
    }
    last = value;
  }
});
home();
