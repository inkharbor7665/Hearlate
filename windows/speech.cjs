'use strict';
const WS = require('ws');
const { getSpeechEndpoint, resolveKeyFromSource, fetchJson, describeStatusError } = require('./providers.cjs');

const SR = 16000;

function wavHeader(bytes, channels = 1) {
  const h = Buffer.alloc(44);
  h.write('RIFF');
  h.writeUInt32LE(36 + bytes, 4);
  h.write('WAVEfmt ', 8);
  h.writeUInt32LE(16, 16);
  h.writeUInt16LE(1, 20);
  h.writeUInt16LE(channels, 22);
  h.writeUInt32LE(SR, 24);
  h.writeUInt32LE(SR * 2 * channels, 28);
  h.writeUInt16LE(2 * channels, 32);
  h.writeUInt16LE(16, 34);
  h.write('data', 36);
  h.writeUInt32LE(bytes, 40);
  return h;
}

function pcmToWav(pcmMono) {
  return Buffer.concat([wavHeader(pcmMono.length, 1), pcmMono]);
}

function cleanTerms(terms) {
  if (Array.isArray(terms)) {
    return terms.map((t) => String(t || '').trim().slice(0, 50)).filter(Boolean).slice(0, 100);
  }
  return String(terms || '')
    .split(/[,，;；\n]/)
    .map((t) => t.trim().slice(0, 50))
    .filter(Boolean)
    .slice(0, 100);
}

// ---------------------------------------------------------------- 工具：时间戳校验与分句

function validateTimed(items, text, { key = 'text', who = null } = {}) {
  const out = [];
  for (const item of items || []) {
    if (!item || typeof item !== 'object' || typeof item[key] !== 'string') {
      throw Error('转写服务返回无效词条');
    }
    const value = item[key];
    if (!value.trim()) continue;
    const start = Number(item.start);
    const end = Number(item.end);
    if (!Number.isFinite(start) || !Number.isFinite(end) || start < 0 || end < start) {
      throw Error('转写服务缺少有效逐词时间');
    }
    const word = { text: value, start, end };
    if (who && item[who] != null) word.who = String(item[who]);
    out.push(word);
  }
  if (!out.length && (typeof text !== 'string' || text.trim())) {
    throw Error('转写服务返回内容不完整');
  }
  return out;
}

const SENTENCE_RE = /.+?(?:[.?!]+["')\]]*(?=\s|$)|[。？！]+[”’」』）]*|$)/gs;

function spreadSentences(text, seconds) {
  if (typeof text !== 'string') throw Error('转写服务返回内容不完整');
  const trimmed = text.trim();
  if (!trimmed) return [];
  const sentences = [...trimmed.matchAll(SENTENCE_RE)]
    .map((m) => m[0].trim())
    .filter(Boolean);
  const total = sentences.reduce((a, s) => a + s.length, 0) || 1;
  let pos = 0;
  return sentences.map((sentence) => {
    const len = (seconds * sentence.length) / total;
    const item = { text: sentence, start: pos, end: pos + len };
    pos += len;
    return item;
  });
}

function startsAlone(ch) {
  if (!ch) return false;
  const cp = ch.codePointAt(0);
  return (
    (cp >= 0x4e00 && cp <= 0x9fff) ||
    (cp >= 0x3040 && cp <= 0x30ff) ||
    (cp >= 0xac00 && cp <= 0xd7af)
  );
}

function glueSonioxTokens(tokens) {
  const out = [];
  for (const token of tokens || []) {
    const piece = String(token.text || '');
    if (!piece.trim()) {
      if (out.length) out[out.length - 1].text += ' ';
      continue;
    }
    const last = out.at(-1);
    const same = last && last.speaker === token.speaker;
    const first = piece[0];
    if (
      same &&
      !/\s/.test(first) &&
      !/\s/.test(last.text.slice(-1)) &&
      !startsAlone(first)
    ) {
      last.text += piece;
      last.end = Number(token.end_ms || 0) / 1000;
    } else {
      const entry = {
        text: piece,
        start: Number(token.start_ms || 0) / 1000,
        end: Number(token.end_ms || 0) / 1000,
      };
      if (token.speaker !== undefined) entry.speaker = token.speaker;
      out.push(entry);
    }
  }
  return out.map((w) => ({ ...w, text: w.text.trim() })).filter((w) => w.text);
}

function splitWordsToRows(words, base, defaultWho) {
  const rows = [];
  for (const w of words || []) {
    const text = String(w.text || '').trim();
    const s = base + Number(w.start);
    const end = base + Number(w.end);
    if (!text || !Number.isFinite(s) || !Number.isFinite(end)) continue;
    const speaker = w.who != null && defaultWho !== '我' ? `对方 ${w.who}` : defaultWho;
    const line = rows.at(-1);
    if (
      !line ||
      line.who !== speaker ||
      s - line.end > 1.1 ||
      end - line.s > 18 ||
      /[.!?。！？]$/.test(line.text)
    ) {
      rows.push({ s, end, who: speaker, text });
    } else {
      line.end = end;
      line.text += (/^[,.;:!?，。？！]/.test(text) ? '' : ' ') + text;
    }
  }
  return rows;
}

// ---------------------------------------------------------------- 会后云端识别（全部 12 家）

const GEMINI_LANGS = {
  zh: 'cmn-Hans-CN',
  en: 'en-US',
  ja: 'ja-JP',
  ko: 'ko-KR',
  pt: 'pt-BR',
  es: 'es-419',
  fr: 'fr-FR',
  de: 'de-DE',
  it: 'it-IT',
  nl: 'nl-NL',
  ru: 'ru-RU',
  pl: 'pl-PL',
  tr: 'tr-TR',
  ar: 'ar-EG',
  hi: 'hi-IN',
  th: 'th-TH',
  vi: 'vi-VN',
  id: 'id-ID',
};

async function pollJob(url, headers, initialReply, seconds, timeout) {
  let reply = initialReply;
  const deadline = Date.now() + Math.max(timeout, seconds * 1000);
  while (reply?.status === 'queued' || reply?.status === 'processing') {
    if (Date.now() > deadline) throw Error('转写服务等待结果超时');
    await new Promise((r) => setTimeout(r, 2000));
    reply = await fetchJson(url, { method: 'GET', headers, timeout, kind: '转写服务' });
  }
  return reply;
}

function parseGeminiOffset(mark, side = 'start') {
  const val = side === 'end' ? mark.end_offset : mark.start_offset || '0s';
  return Number(String(val).replace(/s$/, ''));
}

function parseGeminiContent(content) {
  const raw = Buffer.from(String(content?.text || ''), 'utf8');
  const marks = (content?.annotations || []).filter((m) => m && m.type === 'word_info');
  const out = marks.map((m) => ({
    text: String(m.text || ''),
    start: parseGeminiOffset(m, 'start'),
    end: parseGeminiOffset(m, 'end'),
    who: m.speaker ?? null,
  }));
  const spans = marks.map((m) => [m.start_index, m.end_index]);
  if (!spans.length || !spans.every(([a, b]) => Number.isInteger(a) && Number.isInteger(b))) {
    return out;
  }
  const ends = [...spans.slice(1).map(([a]) => a), raw.length];
  let before = raw.subarray(0, spans[0][0]).toString('utf8').trim();
  for (let i = 0; i < out.length; i++) {
    const [start, end] = spans[i];
    const after = ends[i];
    const gap = raw.subarray(end, after).toString('utf8');
    const tail = gap && !/\s/.test(gap[0]) ? gap.split(/\s/, 1)[0] : '';
    out[i].text = before + raw.subarray(start, end).toString('utf8') + tail;
    before = gap.slice(tail.length).trim();
  }
  return out;
}

// Mistral 的 2 代识别模型，热词只收不带空格的单个词。3 代按原样带空格写
const VOXTRAL_2 = ['voxtral-mini-latest', 'voxtral-mini-2602', 'voxtral-mini-transcribe-26-02'];

async function transcribeCloud(endpoint, key, pcmMono, { lang = 'auto', terms = [], diarize = false, timeout = 90000 } = {}) {
  if (!endpoint?.baseUrl || !endpoint?.model) {
    throw Object.assign(Error(`请先填写 ${endpoint?.name || ''} 的服务地址和模型`), { status: 400 });
  }
  if (!endpoint.keyOptional && !key) {
    throw Object.assign(Error(`请先配置 ${endpoint.name} 的密钥`), { status: 401 });
  }
  const wav = pcmToWav(pcmMono);
  const seconds = pcmMono.length / (SR * 2);
  const wordTerms = cleanTerms(terms);
  const wantDiarize = !!(diarize && endpoint.diarize);

  switch (endpoint.api) {
    case 'xai': {
      const form = new FormData();
      form.append('model', endpoint.model);
      if (lang !== 'auto') form.append('language', lang);
      for (const word of wordTerms) form.append('keyterm', word);
      form.append('file', new Blob([wav], { type: 'audio/wav' }), 'speech.wav');
      const reply = await fetchJson(endpoint.baseUrl + '/stt', {
        method: 'POST',
        headers: { Authorization: 'Bearer ' + key },
        body: form,
        timeout,
        kind: '转写服务',
      });
      return validateTimed(reply.words, reply.text);
    }

    case 'openai': {
      const form = new FormData();
      form.append('model', endpoint.model);
      const safeTerms = wordTerms.map((t) => t.replace(/[<>\r\n]/g, ' ').trim()).filter(Boolean);
      if (endpoint.hints === 'keywords') {
        if (lang !== 'auto') form.append('languages[]', lang);
        for (const t of safeTerms) form.append('keywords[]', t);
      } else {
        if (lang !== 'auto' && endpoint.hints !== 'context_bias') form.append('language', lang);
        if (endpoint.hints === 'context_bias') {
          const gap = VOXTRAL_2.includes(endpoint.model) ? '_' : ' ';
          for (const t of safeTerms) form.append('context_bias', t.replace(/[\s,]+/g, gap));
        } else if (endpoint.hints === 'prompt' && safeTerms.length) {
          form.append('prompt', safeTerms.join(', ').slice(0, 400));
        }
      }
      if (endpoint.timing === 'words') {
        form.append('response_format', 'verbose_json');
        form.append('timestamp_granularities[]', 'word');
        form.append('timestamp_granularities[]', 'segment');
      } else if (endpoint.timing === 'segments') {
        form.append('timestamp_granularities', 'segment');
      }
      form.append('file', new Blob([wav], { type: 'audio/wav' }), 'speech.wav');
      const headers = key ? { Authorization: 'Bearer ' + key } : {};
      const reply = await fetchJson(endpoint.baseUrl + '/audio/transcriptions', {
        method: 'POST',
        headers,
        body: form,
        timeout,
        kind: '转写服务',
      });
      if (Array.isArray(reply.segments) && reply.segments.length) {
        return validateTimed(reply.segments, reply.text);
      }
      if (Array.isArray(reply.words) && reply.words.length) {
        const keyField = 'word' in reply.words[0] ? 'word' : 'text';
        return validateTimed(reply.words, reply.text, { key: keyField });
      }
      return spreadSentences(reply.text ?? '', seconds);
    }

    case 'deepgram': {
      const qs = new URLSearchParams({
        model: endpoint.model,
        smart_format: 'true',
        punctuate: 'true',
        language: lang === 'auto' ? 'multi' : lang,
      });
      for (const t of wordTerms) qs.append('keyterm', t);
      if (wantDiarize) qs.append('diarize_model', 'latest');
      const reply = await fetchJson(`${endpoint.baseUrl}/listen?${qs.toString()}`, {
        method: 'POST',
        headers: { Authorization: 'Token ' + key, 'Content-Type': 'audio/wav' },
        body: wav,
        timeout,
        kind: '转写服务',
      });
      const best = reply?.results?.channels?.[0]?.alternatives?.[0] || {};
      const words = (best.words || []).map((w) =>
        w && typeof w === 'object' ? { ...w, text: w.punctuated_word || w.word } : w,
      );
      return validateTimed(words, best.transcript ?? '', { who: wantDiarize ? 'speaker' : null });
    }

    case 'elevenlabs': {
      const form = new FormData();
      form.append('model_id', endpoint.model);
      form.append('timestamps_granularity', 'word');
      form.append('tag_audio_events', 'false');
      form.append('diarize', wantDiarize ? 'true' : 'false');
      if (lang !== 'auto') form.append('language_code', lang);
      for (const t of wordTerms) form.append('keyterms', t);
      form.append('file', new Blob([wav], { type: 'audio/wav' }), 'speech.wav');
      const reply = await fetchJson(endpoint.baseUrl + '/speech-to-text', {
        method: 'POST',
        headers: { 'xi-api-key': key },
        body: form,
        timeout,
        kind: '转写服务',
      });
      const words = (reply.words || []).filter((w) => !w || typeof w !== 'object' || w.type === 'word');
      return validateTimed(words, reply.text ?? '', { who: wantDiarize ? 'speaker_id' : null });
    }

    case 'assemblyai': {
      const uploaded = await fetchJson(endpoint.baseUrl + '/upload', {
        method: 'POST',
        headers: { Authorization: key, 'Content-Type': 'application/octet-stream' },
        body: wav,
        timeout,
        kind: '转写服务',
      });
      const models = [...new Set([endpoint.model, 'universal-2'])];
      const job = {
        audio_url: uploaded.upload_url,
        speech_models: models,
        speaker_labels: wantDiarize,
        ...(lang === 'auto' ? { language_detection: true } : { language_code: lang }),
        ...(wordTerms.length ? { keyterms_prompt: wordTerms } : {}),
      };
      const jsonHeaders = { Authorization: key, 'Content-Type': 'application/json' };
      const created = await fetchJson(endpoint.baseUrl + '/transcript', {
        method: 'POST',
        headers: jsonHeaders,
        body: JSON.stringify(job),
        timeout,
        kind: '转写服务',
      });
      const done = await pollJob(
        `${endpoint.baseUrl}/transcript/${created.id}`,
        jsonHeaders,
        created,
        seconds,
        timeout,
      );
      if (done.status !== 'completed') {
        if (String(done.error || '').includes('no spoken audio')) return [];
        throw Error('转写服务没有完成识别');
      }
      const words = (done.words || []).map((w) => ({
        ...w,
        start: Number(w.start) / 1000,
        end: Number(w.end) / 1000,
      }));
      return validateTimed(words, done.text || '', { who: wantDiarize ? 'speaker' : null });
    }

    case 'qwen': {
      const dataUrl = `data:audio/wav;base64,${wav.toString('base64')}`;
      const messages = [{ role: 'user', content: [{ type: 'input_audio', input_audio: { data: dataUrl } }] }];
      if (wordTerms.length) {
        messages.unshift({ role: 'system', content: [{ type: 'text', text: wordTerms.join('，') }] });
      }
      const body = {
        model: endpoint.model,
        messages,
        asr_options: { enable_itn: true, ...(lang === 'auto' ? {} : { language: lang }) },
      };
      const reply = await fetchJson(endpoint.baseUrl + '/chat/completions', {
        method: 'POST',
        headers: { Authorization: 'Bearer ' + key, 'Content-Type': 'application/json' },
        body: JSON.stringify(body),
        timeout,
        kind: '转写服务',
      });
      const content = reply?.choices?.[0]?.message?.content ?? '';
      return spreadSentences(content, seconds);
    }

    case 'soniox': {
      const auth = { Authorization: 'Bearer ' + key };
      const form = new FormData();
      form.append('file', new Blob([wav], { type: 'audio/wav' }), 'speech.wav');
      const uploaded = await fetchJson(endpoint.baseUrl + '/files', {
        method: 'POST',
        headers: auth,
        body: form,
        timeout,
        kind: '转写服务',
      });
      const fileUrl = `${endpoint.baseUrl}/files/${encodeURIComponent(uploaded.id)}`;
      const leftovers = [fileUrl];
      try {
        const job = {
          model: endpoint.model,
          file_id: uploaded.id,
          enable_speaker_diarization: wantDiarize,
          ...(lang === 'auto' ? {} : { language_hints: [lang] }),
          ...(wordTerms.length ? { context: { terms: wordTerms } } : {}),
        };
        const created = await fetchJson(endpoint.baseUrl + '/transcriptions', {
          method: 'POST',
          headers: { ...auth, 'Content-Type': 'application/json' },
          body: JSON.stringify(job),
          timeout,
          kind: '转写服务',
        });
        const jobUrl = `${endpoint.baseUrl}/transcriptions/${encodeURIComponent(created.id)}`;
        leftovers.unshift(jobUrl);
        const done = await pollJob(jobUrl, auth, created, seconds, timeout);
        if (done.status !== 'completed') throw Error('转写服务没有完成识别');
        const transcript = await fetchJson(jobUrl + '/transcript', {
          method: 'GET',
          headers: auth,
          timeout,
          kind: '转写服务',
        });
        return validateTimed(glueSonioxTokens(transcript.tokens), transcript.text ?? '', {
          who: wantDiarize ? 'speaker' : null,
        });
      } finally {
        for (const item of leftovers) {
          fetch(item, { method: 'DELETE', headers: auth, signal: AbortSignal.timeout(10000) }).catch(() => {});
        }
      }
    }

    case 'gemini': {
      const mode = { type: 'verbatim', timestamp_granularities: ['word'] };
      if (wantDiarize) mode.diarization_mode = 'speaker';
      const config = {
        mode,
        language_codes: GEMINI_LANGS[lang] ? [GEMINI_LANGS[lang]] : [],
        ...(wordTerms.length ? { custom_vocabulary: wordTerms } : {}),
      };
      const body = {
        model: endpoint.model,
        input: [{ type: 'audio', data: wav.toString('base64'), mime_type: 'audio/wav' }],
        generation_config: { transcription_config: config },
        store: false,
      };
      const reply = await fetchJson(endpoint.baseUrl + '/interactions', {
        method: 'POST',
        headers: { 'x-goog-api-key': key, 'Content-Type': 'application/json' },
        body: JSON.stringify(body),
        timeout,
        kind: '转写服务',
      });
      if (reply.status !== 'completed') throw Error('转写服务没有完成识别');
      const parts = [];
      for (const step of reply.steps || []) {
        if (step?.type !== 'model_output') continue;
        for (const part of step.content || []) {
          if (part?.type === 'text') parts.push(part);
        }
      }
      const whole = parts.map((p) => p.text || '').join(' ');
      const words = parts.flatMap((p) => parseGeminiContent(p));
      return words.length
        ? validateTimed(words, whole, { who: wantDiarize ? 'who' : null })
        : spreadSentences(whole, seconds);
    }

    default:
      throw Error(`不支持的语音识别协议：${endpoint.api}`);
  }
}

// ---------------------------------------------------------------- 流式方言（6 家）+ 按句上传（其余 6 家）

function wsUrl(baseUrl, pathSuffix, queryEntries = []) {
  const u = new URL(baseUrl + pathSuffix);
  u.protocol = u.protocol === 'http:' ? 'ws:' : 'wss:';
  for (const [k, v] of queryEntries) u.searchParams.append(k, v);
  return u.href;
}

// 16kHz -> 24kHz 线性插值，给 OpenAI Realtime 转写用
class Upsampler16to24 {
  constructor() {
    this.last = 0;
    this.odd = null;
  }
  convert(pcm16) {
    const count = Math.floor(pcm16.length / 2);
    const input = new Int16Array(count + (this.odd !== null ? 1 : 0));
    let offset = 0;
    if (this.odd !== null) {
      input[0] = this.odd;
      offset = 1;
      this.odd = null;
    }
    for (let i = 0; i < count; i++) input[offset + i] = pcm16.readInt16LE(i * 2);
    if (input.length % 2 === 1) this.odd = input[input.length - 1];
    const pairs = Math.floor(input.length / 2);
    const out = Buffer.alloc(pairs * 3 * 2);
    let pos = 0;
    for (let i = 0; i < pairs * 2; i += 2) {
      const a = input[i];
      const b = input[i + 1];
      out.writeInt16LE(Math.round(this.last), pos);
      out.writeInt16LE(Math.round(this.last + ((a - this.last) * 2) / 3), pos + 2);
      out.writeInt16LE(Math.round(a + (b - a) / 3), pos + 4);
      this.last = b;
      pos += 6;
    }
    return out;
  }
}

// 简易自适应能量 VAD，用于 OpenAI Realtime 和非流式按句上传
class EnergyPauseDetector {
  constructor({ maxSeconds = 8, silenceSeconds = 0.7, minSeconds = 0.35 } = {}) {
    this.maxSamples = Math.round(maxSeconds * SR);
    this.silenceSamples = Math.round(silenceSeconds * SR);
    this.minSamples = Math.round(minSeconds * SR);
    this.prePadSamples = Math.round(0.3 * SR);
    this.totalSamples = 0;
    this.inSpeech = false;
    this.speechStart = 0;
    this.lastVoice = 0;
    this.prePad = [];
    this.prePadLen = 0;
    this.currentChunks = [];
    this.currentLen = 0;
    this.noiseFloor = 120;
  }

  rms(pcm16) {
    let sum = 0;
    const n = pcm16.length / 2;
    if (!n) return 0;
    for (let i = 0; i < pcm16.length; i += 2) {
      const s = pcm16.readInt16LE(i);
      sum += s * s;
    }
    return Math.sqrt(sum / n);
  }

  feed(pcm16) {
    const events = [];
    const samples = pcm16.length / 2;
    const level = this.rms(pcm16);
    const threshold = Math.max(220, this.noiseFloor * 2.5);
    const voiced = level > threshold;
    if (!voiced) {
      this.noiseFloor = this.noiseFloor * 0.95 + Math.min(level, 600) * 0.05;
    }

    if (voiced) {
      if (!this.inSpeech) {
        this.inSpeech = true;
        this.speechStart = Math.max(0, this.totalSamples - this.prePadLen);
        this.currentChunks = [...this.prePad];
        this.currentLen = this.prePadLen;
        this.prePad = [];
        this.prePadLen = 0;
        for (const c of this.currentChunks) events.push({ type: 'speech', pcm: c });
      }
      this.lastVoice = this.totalSamples + samples;
      this.currentChunks.push(pcm16);
      this.currentLen += samples;
      events.push({ type: 'speech', pcm: pcm16 });
    } else if (this.inSpeech) {
      this.currentChunks.push(pcm16);
      this.currentLen += samples;
      events.push({ type: 'speech', pcm: pcm16 });
      const silentFor = this.totalSamples + samples - this.lastVoice;
      if (silentFor >= this.silenceSamples || this.currentLen >= this.maxSamples) {
        const start = this.speechStart / SR;
        const end = (this.totalSamples + samples) / SR;
        if (this.currentLen >= this.minSamples) {
          events.push({ type: 'pause', start, end, pcm: Buffer.concat(this.currentChunks) });
        }
        this.inSpeech = false;
        this.currentChunks = [];
        this.currentLen = 0;
      }
    } else {
      this.prePad.push(pcm16);
      this.prePadLen += samples;
      while (this.prePadLen > this.prePadSamples && this.prePad.length > 1) {
        const dropped = this.prePad.shift();
        this.prePadLen -= dropped.length / 2;
      }
    }

    if (this.inSpeech && this.currentLen >= this.maxSamples) {
      const start = this.speechStart / SR;
      const end = (this.totalSamples + samples) / SR;
      events.push({ type: 'pause', start, end, pcm: Buffer.concat(this.currentChunks) });
      this.inSpeech = false;
      this.currentChunks = [];
      this.currentLen = 0;
    }

    this.totalSamples += samples;
    return events;
  }

  flush() {
    if (!this.inSpeech || this.currentLen < this.minSamples) {
      this.inSpeech = false;
      this.currentChunks = [];
      this.currentLen = 0;
      return [];
    }
    const ev = {
      type: 'pause',
      start: this.speechStart / SR,
      end: this.totalSamples / SR,
      pcm: Buffer.concat(this.currentChunks),
    };
    this.inSpeech = false;
    this.currentChunks = [];
    this.currentLen = 0;
    return [ev];
  }
}

function createDialect(endpoint, key, lang, terms) {
  const wordTerms = cleanTerms(terms);
  switch (endpoint.stream) {
    case 'xai': {
      const q = [
        ['model', endpoint.model],
        ['sample_rate', '16000'],
        ['encoding', 'pcm'],
        ['interim_results', 'true'],
      ];
      if (lang !== 'auto') q.push(['language', lang]);
      for (const t of wordTerms) q.push(['keyterm', t]);
      let haveChunks = false;
      return {
        url: wsUrl(endpoint.baseUrl, '/stt', q),
        headers: { Authorization: 'Bearer ' + key },
        readyWhenOpen: false,
        opening: () => [],
        audio: (pcm) => [pcm],
        closing: () => [JSON.stringify({ type: 'audio.done' })],
        keepAlive: null,
        read(j) {
          if (j.type === 'transcript.created') return [{ type: 'ready' }];
          if (j.type === 'transcript.done') return [{ type: 'finished' }];
          if (j.type === 'error') return [{ type: 'failed', code: String(j.code || j.error?.code || '') }];
          if (j.type !== 'transcript.partial') return [];
          const text = String(j.text || '').trim();
          if (j.speech_final && haveChunks) {
            haveChunks = false;
            return [];
          }
          if (!text) return [];
          if (!j.is_final && !j.speech_final) return [{ type: 'partial', text }];
          haveChunks = !j.speech_final;
          const sec = Number(j.start ?? j.words?.[0]?.start ?? 0);
          return [{ type: 'final', text, sec }];
        },
      };
    }

    case 'deepgram': {
      const q = [
        ['model', endpoint.model],
        ['encoding', 'linear16'],
        ['sample_rate', '16000'],
        ['channels', '1'],
        ['interim_results', 'true'],
        ['smart_format', 'true'],
        ['punctuate', 'true'],
        ['endpointing', '400'],
        ['language', lang === 'auto' ? 'multi' : lang],
      ];
      for (const t of wordTerms) q.push(['keyterm', t]);
      return {
        url: wsUrl(endpoint.baseUrl, '/listen', q),
        headers: { Authorization: 'Token ' + key },
        readyWhenOpen: true,
        opening: () => [],
        audio: (pcm) => [pcm],
        closing: () => [JSON.stringify({ type: 'CloseStream' })],
        keepAlive: JSON.stringify({ type: 'KeepAlive' }),
        read(j) {
          if (j.type === 'Metadata') return [{ type: 'finished' }];
          if (j.type === 'Error') return [{ type: 'failed', code: String(j.code || j.err_code || '') }];
          if (j.type !== 'Results') return [];
          const best = j.channel?.alternatives?.[0] || {};
          const text = String(best.transcript || '').trim();
          if (!text) return [];
          if (!j.is_final) return [{ type: 'partial', text }];
          const sec = Number(best.words?.[0]?.start ?? j.start ?? 0);
          return [{ type: 'final', text, sec }];
        },
      };
    }

    case 'elevenlabs': {
      const q = [
        ['model_id', endpoint.model],
        ['audio_format', 'pcm_16000'],
        ['commit_strategy', 'vad'],
        ['vad_silence_threshold_secs', '0.6'],
        ['include_timestamps', 'true'],
      ];
      if (lang !== 'auto') q.push(['language_code', lang]);
      for (const t of wordTerms) q.push(['keyterms', t]);
      let closed = false;
      let sent = 0;
      const chunk = (pcm, commit) =>
        JSON.stringify({
          message_type: 'input_audio_chunk',
          audio_base_64: pcm.toString('base64'),
          commit,
          sample_rate: 16000,
        });
      return {
        url: wsUrl(endpoint.baseUrl, '/speech-to-text/realtime', q),
        headers: { 'xi-api-key': key },
        readyWhenOpen: false,
        opening: () => [],
        audio(pcm) {
          sent += pcm.length / 2;
          return [chunk(pcm, false)];
        },
        closing() {
          closed = true;
          return [chunk(Buffer.alloc(3200), true)];
        },
        keepAlive: null,
        read(j) {
          const mt = String(j.message_type || '');
          if (mt === 'session_started') return [{ type: 'ready' }];
          if (mt === 'partial_transcript') {
            const text = String(j.text || '').trim();
            return text ? [{ type: 'partial', text }] : [];
          }
          if (mt === 'committed_transcript_with_timestamps') {
            const text = String(j.text || '').trim();
            const words = (j.words || []).filter((w) => w && w.type !== 'spacing');
            const sec = Number(words[0]?.start ?? sent / SR);
            const out = text ? [{ type: 'final', text, sec }] : [];
            if (closed) out.push({ type: 'finished' });
            return out;
          }
          if (mt === 'commit_throttled') return closed ? [{ type: 'finished' }] : [];
          if (mt === 'error' || mt.endsWith('_error') || j.error) {
            return [{ type: 'failed', code: mt || 'error' }];
          }
          return [];
        },
      };
    }

    case 'assemblyai': {
      const supported = new Set([
        'zh', 'en', 'ja', 'ko', 'pt', 'es', 'fr', 'de', 'it', 'nl', 'ru', 'tr', 'ar', 'hi', 'vi',
      ]);
      const base = endpoint.baseUrl.replace('https://api.', 'https://streaming.').replace('/v2', '');
      const q = [
        ['speech_model', endpoint.model],
        ['sample_rate', '16000'],
        ['encoding', 'pcm_s16le'],
      ];
      if (supported.has(lang)) q.push(['language_codes', JSON.stringify([lang])]);
      if (wordTerms.length) q.push(['keyterms_prompt', JSON.stringify(wordTerms)]);
      return {
        url: wsUrl(base, '/v3/ws', q),
        headers: { Authorization: key },
        readyWhenOpen: false,
        opening: () => [],
        audio: (pcm) => [pcm],
        closing: () => [JSON.stringify({ type: 'Terminate' })],
        keepAlive: null,
        read(j) {
          if (j.type === 'Begin') return [{ type: 'ready' }];
          if (j.type === 'Termination') return [{ type: 'finished' }];
          if (j.type === 'Error') return [{ type: 'failed', code: String(j.error_code || '') }];
          if (j.type !== 'Turn') return [];
          const words = j.words || [];
          const text = words.map((w) => w.text || '').join(' ').trim() || String(j.transcript || '').trim();
          if (!text) return [];
          if (!j.end_of_turn) return [{ type: 'partial', text }];
          const sec = Number(words[0]?.start ?? 0) / 1000;
          return [{ type: 'final', text, sec }];
        },
      };
    }

    case 'soniox': {
      const base = endpoint.baseUrl.replace('https://api.', 'https://stt-rt.').replace('/v1', '');
      const setup = {
        model: endpoint.model,
        audio_format: 'pcm_s16le',
        num_channels: 1,
        sample_rate: 16000,
        enable_endpoint_detection: true,
        max_endpoint_delay_ms: 1000,
        ...(lang === 'auto' ? {} : { language_hints: [lang] }),
        ...(wordTerms.length ? { context: { terms: wordTerms } } : {}),
      };
      let held = [];
      return {
        url: wsUrl(base, '/transcribe-websocket'),
        headers: { Authorization: 'Bearer ' + key },
        readyWhenOpen: false,
        opening: () => [JSON.stringify(setup), JSON.stringify({ type: 'ping', id: 1 })],
        audio: (pcm) => [pcm],
        closing: () => [''],
        keepAlive: JSON.stringify({ type: 'keepalive' }),
        read(j) {
          if (j.error_code) return [{ type: 'failed', code: String(j.error_code) }];
          if (j.type === 'pong') return [{ type: 'ready' }];
          const out = [];
          const draft = [];
          for (const tok of j.tokens || []) {
            const text = String(tok.text || '');
            if (text === '<end>') {
              const glued = glueSonioxTokens(held);
              if (glued.length) {
                out.push({
                  type: 'final',
                  text: glued.map((w) => w.text).join(' '),
                  sec: glued[0].start,
                });
              }
              held = [];
              continue;
            }
            if (tok.is_final) held.push(tok);
            else draft.push(tok);
          }
          if (j.finished) {
            const glued = glueSonioxTokens(held);
            if (glued.length) {
              out.push({
                type: 'final',
                text: glued.map((w) => w.text).join(' '),
                sec: glued[0].start,
              });
            }
            held = [];
            out.push({ type: 'finished' });
          } else {
            const partial = glueSonioxTokens([...held, ...draft])
              .map((w) => w.text)
              .join(' ')
              .trim();
            if (partial) out.push({ type: 'partial', text: partial });
          }
          return out;
        },
      };
    }

    case 'openai': {
      const safeTerms = wordTerms.map((t) => t.replace(/[<>\r\n]/g, ' ').trim()).filter(Boolean);
      const transcription = {
        model: endpoint.model,
        delay: 'low',
        ...(lang === 'auto' ? {} : { languages: [lang] }),
        ...(safeTerms.length ? { keywords: safeTerms } : {}),
      };
      const setup = {
        type: 'session.update',
        session: {
          type: 'transcription',
          audio: {
            input: {
              format: { type: 'audio/pcm', rate: 24000 },
              transcription,
              turn_detection: null,
            },
          },
        },
      };
      const detector = new EnergyPauseDetector({ maxSeconds: 10, silenceSeconds: 0.7 });
      const upsampler = new Upsampler16to24();
      const turns = [];
      const drafts = [];
      const done = new Map();
      let closed = false;

      const emitFrames = (events) => {
        const frames = [];
        for (const ev of events) {
          if (ev.type === 'speech') {
            const pcm24 = upsampler.convert(ev.pcm);
            if (pcm24.length) {
              frames.push(
                JSON.stringify({
                  type: 'input_audio_buffer.append',
                  audio: pcm24.toString('base64'),
                }),
              );
            }
          } else if (ev.type === 'pause') {
            turns.push({ start: ev.start, end: ev.end, id: null });
            frames.push(JSON.stringify({ type: 'input_audio_buffer.commit' }));
          }
        }
        return frames;
      };

      const settle = () => {
        const out = [];
        while (turns.length && turns[0].id && done.has(turns[0].id)) {
          const turn = turns.shift();
          const text = String(done.get(turn.id) || '').trim();
          done.delete(turn.id);
          const idx = drafts.findIndex((d) => d.id === turn.id);
          if (idx >= 0) drafts.splice(idx, 1);
          if (text) out.push({ type: 'final', text, sec: turn.start });
        }
        if (drafts.length) {
          out.push({ type: 'partial', text: drafts.map((d) => d.text).join(' ').trim() });
        }
        if (closed && !turns.length) out.push({ type: 'finished' });
        return out;
      };

      return {
        url: wsUrl(endpoint.baseUrl, '/realtime', [['intent', 'transcription']]),
        headers: { Authorization: 'Bearer ' + key },
        readyWhenOpen: false,
        opening: () => [JSON.stringify(setup)],
        audio: (pcm) => emitFrames(detector.feed(pcm)),
        closing() {
          closed = true;
          return emitFrames(detector.flush());
        },
        keepAlive: null,
        read(j) {
          const id = String(j.item_id || '');
          if (j.type === 'session.updated' || j.type === 'transcription_session.updated') {
            return [{ type: 'ready' }];
          }
          if (j.type === 'input_audio_buffer.committed') {
            const pending = turns.find((t) => !t.id);
            if (pending) pending.id = id;
            return settle();
          }
          if (j.type === 'conversation.item.input_audio_transcription.delta') {
            const piece = String(j.delta || '');
            const existing = drafts.find((d) => d.id === id);
            if (existing) existing.text += piece;
            else drafts.push({ id, text: piece });
            return [{ type: 'partial', text: drafts.map((d) => d.text).join(' ').trim() }];
          }
          if (j.type === 'conversation.item.input_audio_transcription.completed') {
            done.set(id, j.transcript || '');
            return settle();
          }
          if (j.type === 'conversation.item.input_audio_transcription.failed') {
            done.set(id, '');
            return settle();
          }
          if (j.type === 'error') {
            return [{ type: 'failed', code: String(j.error?.code || j.error?.type || '') }];
          }
          return [];
        },
      };
    }

    default:
      return null;
  }
}

// 统一流式/按句上传实时识别器
// offsetSec：这个识别器从录音的第几秒开始听
function createLiveRecognizer(endpoint, key, { lang = 'auto', terms = [], offsetSec = 0 } = {}, emit, WebSocket = WS) {
  // 非流式服务（Gemini / Qwen / Groq / Mistral / SiliconFlow / Custom）：按停顿切句上传
  if (!endpoint.stream) {
    const detector = new EnergyPauseDetector({ maxSeconds: 8, silenceSeconds: 0.7, minSeconds: 0.35 });
    let closed = false;
    let chain = Promise.resolve();
    queueMicrotask(() => {
      if (!closed) emit('ready', endpoint.name);
    });

    const uploadSegment = (ev) => {
      chain = chain
        .then(async () => {
          if (closed) return;
          const words = await transcribeCloud(endpoint, key, ev.pcm, {
            lang,
            terms,
            diarize: false,
            timeout: 15000,
          });
          if (closed) return;
          const text = words.map((w) => w.text).join(' ').trim();
          if (text) emit('final', { text, sec: offsetSec + ev.start });
        })
        .catch(() => {
          if (!closed) emit('state', '按句识别重试中 · 录音继续');
        });
    };

    return {
      push(pcmMono) {
        if (closed) return;
        for (const ev of detector.feed(pcmMono)) {
          if (ev.type === 'pause') uploadSegment(ev);
        }
      },
      close() {
        closed = true;
      },
    };
  }

  // 流式 WebSocket 服务
  let ws = null;
  let dialect = null;
  let closed = false;
  let ready = false;
  let attempt = 0;
  let retryTimer = null;
  let guardTimer = null;
  let pingTimer = null;
  let waitPongs = 0;
  let totalBytes = 0;
  let baseSec = 0;
  let cache = [];

  function handleMessage(j) {
    for (const ev of dialect.read(j)) {
      if (ev.type === 'ready') {
        clearTimeout(guardTimer);
        ready = true;
        attempt = 0;
        waitPongs = 0;
        baseSec = offsetSec + (totalBytes - cache.reduce((a, b) => a + b.length, 0)) / (SR * 2);
        for (const buf of cache) {
          for (const frame of dialect.audio(buf)) ws.send(frame);
        }
        cache = [];
        emit('ready', endpoint.name);
        pingTimer = setInterval(() => {
          if (++waitPongs > 2) {
            ws.terminate();
          } else if (dialect.keepAlive && ws.readyState === 1) {
            ws.send(dialect.keepAlive);
            waitPongs = 0;
          } else if (typeof ws.ping === 'function') {
            ws.ping();
          }
        }, 10000);
      } else if (ev.type === 'partial') {
        emit('partial', { text: ev.text });
      } else if (ev.type === 'final') {
        // 每次重连，各家的时间都从 0 重新数
        emit('final', { text: ev.text, sec: baseSec + (ev.sec || 0) });
      } else if (ev.type === 'failed') {
        if (ws) ws.terminate();
      }
    }
  }

  function connect() {
    if (closed) return;
    dialect = createDialect(endpoint, key, lang, terms);
    const sock = new WebSocket(dialect.url, {
      headers: dialect.headers,
      handshakeTimeout: 8000,
      perMessageDeflate: false,
    });
    ws = sock;
    guardTimer = setTimeout(() => {
      if (!ready && ws === sock) sock.terminate();
    }, 10000);
    sock.on('open', () => {
      if (closed || ws !== sock) return;
      for (const frame of dialect.opening()) sock.send(frame);
      if (dialect.readyWhenOpen) handleMessage({ type: '__open_ready__' });
    });
    // 如果方言是 readyWhenOpen，直接触发 ready
    if (dialect.readyWhenOpen) {
      const origRead = dialect.read.bind(dialect);
      dialect.read = (j) => (j.type === '__open_ready__' ? [{ type: 'ready' }] : origRead(j));
    }
    sock.on('pong', () => (waitPongs = 0));
    sock.on('message', (raw) => {
      if (closed || ws !== sock) return;
      try {
        handleMessage(JSON.parse(raw));
      } catch {
        sock.terminate();
      }
    });
    sock.on('error', () => {});
    sock.on('close', () => {
      clearTimeout(guardTimer);
      clearInterval(pingTimer);
      ready = false;
      if (!closed) {
        emit('state', '转写重连中 · 录音继续');
        retryTimer = setTimeout(connect, Math.min(30000, 1500 * 2 ** Math.min(attempt++, 5)));
      }
    });
  }

  connect();

  return {
    push(pcmMono) {
      if (closed) return;
      totalBytes += pcmMono.length;
      if (ready && ws && ws.readyState === 1 && ws.bufferedAmount < 320000) {
        for (const frame of dialect.audio(pcmMono)) ws.send(frame);
      } else {
        if (ready && ws) ws.terminate();
        cache.push(pcmMono);
        if (cache.length > 150) cache.shift();
      }
    },
    close() {
      closed = true;
      clearTimeout(retryTimer);
      clearTimeout(guardTimer);
      clearInterval(pingTimer);
      if (ws && ws.readyState === 1 && dialect) {
        try {
          for (const frame of dialect.closing() || []) ws.send(frame);
          ws.close();
        } catch {
          ws.terminate();
        }
      } else if (ws) {
        ws.terminate();
      }
    },
  };
}

function checkStreamConnection(endpoint, key, WebSocket = WS) {
  if (!endpoint.stream) return Promise.resolve();
  return new Promise((resolve, reject) => {
    const dialect = createDialect(endpoint, key, 'auto', []);
    const sock = new WebSocket(dialect.url, {
      headers: dialect.headers,
      handshakeTimeout: 8000,
      perMessageDeflate: false,
    });
    let ended = false;
    const finish = (ok, err) => {
      if (ended) return;
      ended = true;
      clearTimeout(timer);
      try {
        sock.close();
      } catch {}
      if (ok) resolve();
      else reject(err || Error('stream'));
    };
    const timer = setTimeout(() => finish(false, Error('实时连接超时')), 10000);
    sock.on('open', () => {
      for (const frame of dialect.opening()) sock.send(frame);
      if (dialect.readyWhenOpen) finish(true);
    });
    sock.on('close', () => finish(false, Error('实时连接被关闭')));
    sock.on('error', () => finish(false, Error('实时连接失败')));
    sock.on('message', (raw) => {
      try {
        const events = dialect.read(JSON.parse(raw));
        if (events.some((e) => e.type === 'ready')) finish(true);
        else if (events.some((e) => e.type === 'failed')) finish(false, Error('实时识别拒绝连接'));
      } catch {
        finish(false, Error('实时连接响应无效'));
      }
    });
  });
}

async function testSpeechProvider(cfg, keyOverride = null, WebSocket = WS) {
  const finalEndpoint = getSpeechEndpoint(cfg, 'final');
  const liveEndpoint = getSpeechEndpoint(cfg, 'live');
  if (!finalEndpoint || !liveEndpoint) return { error: '未选择语音识别服务' };
  const key = keyOverride != null ? keyOverride : '';
  try {
    await transcribeCloud(finalEndpoint, key, Buffer.alloc(32000), {
      lang: 'en',
      terms: [],
      diarize: false,
      timeout: 15000,
    });
  } catch (e) {
    return { error: describeStatusError('会后转写', e) };
  }
  if (liveEndpoint.stream && liveEndpoint.id === finalEndpoint.id) {
    try {
      await checkStreamConnection(liveEndpoint, key, WebSocket);
    } catch (e) {
      return { error: describeStatusError('实时识别', e) };
    }
  }
  return { ok: true };
}

module.exports = {
  SR,
  wavHeader,
  pcmToWav,
  cleanTerms,
  validateTimed,
  spreadSentences,
  glueSonioxTokens,
  splitWordsToRows,
  transcribeCloud,
  Upsampler16to24,
  EnergyPauseDetector,
  createDialect,
  createLiveRecognizer,
  checkStreamConnection,
  testSpeechProvider,
};
