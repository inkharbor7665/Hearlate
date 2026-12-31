'use strict';
const zlib = require('node:zlib');
const { speakerLabel } = require('./i18n.cjs');

// 会议多格式导出（与 meeting_translate/exports.py 对齐）+ 零依赖纯 Node Word(.docx) 生成器。

const CUE_SECONDS = 7.0;
const CUE_CHARS = 90;

function formatClock(seconds, mark = ',') {
  const ms = Math.max(0, Math.round((Number(seconds) || 0) * 1000));
  const h = Math.floor(ms / 3600000);
  const m = Math.floor(ms / 60000) % 60;
  const s = Math.floor(ms / 1000) % 60;
  const rem = ms % 1000;
  return `${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}${mark}${String(rem).padStart(3, '0')}`;
}

function fmtShortTime(seconds) {
  const s = Math.max(0, Math.floor(Number(seconds) || 0));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const r = s % 60;
  return h > 0
    ? `${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}:${String(r).padStart(2, '0')}`
    : `${String(m).padStart(2, '0')}:${String(r).padStart(2, '0')}`;
}

function pickLines(row, mode = 'both', t = (s) => s) {
  const source = String(row.text || '').trim();
  const target = String(row.zh || '').trim();
  if (mode === 'target') return [target || t('〔翻译待补〕')];
  if (mode === 'source' || !target || target === source) return [source];
  return [source, target];
}

function chop(str, count) {
  let s = String(str || '');
  const out = [];
  while (count > 1 && s.length > 1) {
    const aim = Math.max(1, Math.round(s.length / count));
    const lo = Math.max(1, Math.floor(aim / 2));
    const hi = Math.min(s.length - 1, aim + Math.floor(aim / 2));
    let best = aim;
    let bestScore = Infinity;
    for (let i = lo; i <= hi; i++) {
      const prev = s[i - 1];
      const penalty = /[.?!。？！]/.test(prev) ? 0 : /[,;:，；：、 ]/.test(prev) ? 4 : 40;
      const score = Math.abs(i - aim) + penalty;
      if (score < bestScore) {
        bestScore = score;
        best = i;
      }
    }
    out.push(s.slice(0, best).trim());
    s = s.slice(best);
    count -= 1;
  }
  out.push(s.trim());
  while (out.length < count) out.push('');
  return out;
}

function buildCues(rows, mode = 'both', { isZh = true, t = (s) => s } = {}) {
  const raw = [];
  for (const row of rows || []) {
    const lines = pickLines(row, mode, t);
    const start = Number(row.s ?? row.start ?? 0);
    const end = Math.max(start + 0.5, Number(row.end ?? start + 2));
    const dur = Math.max(0.5, end - start);
    const maxLen = Math.max(...lines.map((l) => l.length), 1);
    const count = Math.max(1, Math.round(dur / CUE_SECONDS), Math.ceil(maxLen / CUE_CHARS));
    const pieces = lines.map((line) => chop(line, count));
    for (let i = 0; i < count; i++) {
      const shown = pieces.map((col) => col[i]).filter(Boolean);
      if (shown.length) {
        raw.push([start + (dur * i) / count, start + (dur * (i + 1)) / count, speakerLabel(row.who || '对方', t), shown]);
      }
    }
  }
  const colon = isZh ? '：' : ': ';
  raw.sort((a, b) => a[0] - b[0]);
  const ordered = [];
  for (const [rawStart, rawEnd, who, lines] of raw) {
    const start = Math.max(0, Math.round(rawStart * 1000) / 1000);
    const end = Math.max(start + 0.001, Math.round(rawEnd * 1000) / 1000);
    if (ordered.length) {
      const last = ordered[ordered.length - 1];
      if (last[0] === start) {
        last[1] = Math.max(last[1], end);
        last[3].push(who + colon + lines[0], ...lines.slice(1));
        continue;
      }
      last[1] = Math.min(last[1], start);
    }
    ordered.push([start, end, who, [...lines]]);
  }
  return ordered;
}

function exportSrt(meeting, mode = 'both', opts = {}) {
  const colon = opts.isZh === false ? ': ' : '：';
  return buildCues(meeting.rows, mode, opts)
    .map(
      ([a, b, who, shown], i) =>
        `${i + 1}\n${formatClock(a, ',')} --> ${formatClock(b, ',')}\n${who}${colon}${shown.join('\n')}\n`,
    )
    .join('\n');
}

function exportVtt(meeting, mode = 'both', opts = {}) {
  const safe = (s) => String(s).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
  return (
    'WEBVTT\n\n' +
    buildCues(meeting.rows, mode, opts)
      .map(
        ([a, b, who, shown]) =>
          `${formatClock(a, '.')} --> ${formatClock(b, '.')}\n<v ${safe(who)}>${shown.map(safe).join('\n')}\n`,
      )
      .join('\n')
  );
}

function exportMarkdown(meeting, mode = 'both', { t = (s) => s } = {}) {
  const head = [
    `# ${meeting.name || t('未命名会议')}`,
    '',
    `- ${t('日期')}：${meeting.date || ''}`,
    `- ${t('时长')}：${fmtShortTime(meeting.duration || 0)}`,
  ];
  if (meeting.gaps?.length) {
    head.push(
      `- ${t('录音缺失')}：${meeting.gaps.map((g) => `${t(g.track)} ${fmtShortTime(g.start)}–${fmtShortTime(g.end)}`).join('，')}`,
    );
  }
  const body = [];
  if (mode === 'both' && meeting.summary) {
    body.push('', meeting.summary.trim());
  }
  if (mode === 'both' && meeting.notes?.length) {
    body.push(
      '',
      `## ${t('我的笔记')}`,
      '',
      ...meeting.notes.map((n) => `- [${fmtShortTime(n.sec)}] ${n.mark ? '★ ' : ''}${n.text || t('标记重点')}`),
    );
  }
  body.push('', `## ${t('全文')}`, '');
  for (const row of meeting.rows || []) {
    const lines = pickLines(row, mode, t);
    body.push(`**[${fmtShortTime(row.s)}] ${speakerLabel(row.who, t)}**`);
    if (lines.length === 2) body.push('', `> ${lines[0]}`, '', lines[1], '');
    else body.push('', lines[0], '');
  }
  return [...head, ...body].join('\n').trimEnd() + '\n';
}

function csvEscape(s) {
  const raw = String(s ?? '');
  const safe = /^[=+\-@\t\r]/.test(raw) ? "'" + raw : raw;
  return /[",\r\n]/.test(safe) ? `"${safe.replaceAll('"', '""')}"` : safe;
}

function exportCsv(meeting, mode = 'both', { t = (s) => s } = {}) {
  const colSrc = t('原文');
  const colDst = t('译文');
  const cols = mode === 'both' ? [colSrc, colDst] : mode === 'source' ? [colSrc] : [colDst];
  const lines = [[t('开始'), t('结束'), t('发言人'), ...cols].map(csvEscape).join(',')];
  for (const row of meeting.rows || []) {
    const start = formatClock(row.s ?? 0, '.');
    const end = formatClock(row.end ?? (row.s ?? 0) + 1, '.');
    const values = { [colSrc]: row.text || '', [colDst]: pickLines(row, 'target', t)[0] };
    lines.push([start, end, speakerLabel(row.who, t), ...cols.map((c) => values[c])].map(csvEscape).join(','));
  }
  return '\ufeff' + lines.join('\r\n') + '\r\n';
}

function exportTxt(meeting, mode = 'both', { isZh = true, t = (s) => s } = {}) {
  const title = meeting.name || t('未命名会议');
  const out = [
    isZh
      ? `${title}　${meeting.date || ''}　时长 ${fmtShortTime(meeting.duration || 0)}`
      : `${title} | ${meeting.date || ''} | ${t('时长')} ${fmtShortTime(meeting.duration || 0)}`,
    '',
  ];
  const colon = isZh ? '：' : ': ';
  const indent = isZh ? '　　' : '    ';
  for (const row of meeting.rows || []) {
    const [first, ...rest] = pickLines(row, mode, t);
    out.push(`[${fmtShortTime(row.s)}] ${speakerLabel(row.who, t)}${colon}${first}`);
    for (const line of rest) out.push(indent + line);
  }
  return '\ufeff' + out.join('\n') + '\n';
}

function exportJson(meeting, mode = 'both', { t = (s) => s } = {}) {
  if (mode !== 'both') {
    const key = mode === 'target' ? 'zh' : 'text';
    const paragraphs = (meeting.rows || []).map((row) => ({
      start: row.s ?? 0,
      end: row.end ?? row.s ?? 0,
      speaker: speakerLabel(row.who, t),
      [key]: pickLines(row, mode, t)[0],
    }));
    return JSON.stringify({ paragraphs }, null, 2) + '\n';
  }
  return JSON.stringify(meeting, null, 2) + '\n';
}

// ---------------------------------------------------------------- 零依赖纯 Node ZIP + Word(.docx)

const CRC_TABLE = new Uint32Array(256);
for (let i = 0; i < 256; i++) {
  let c = i;
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  CRC_TABLE[i] = c >>> 0;
}

function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i++) c = CRC_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

function buildZip(entries) {
  const localParts = [];
  const centralParts = [];
  let offset = 0;
  for (const { name, data } of entries) {
    const nameBuf = Buffer.from(name, 'utf8');
    const rawBuf = Buffer.isBuffer(data) ? data : Buffer.from(String(data), 'utf8');
    const compBuf = zlib.deflateRawSync(rawBuf);
    const crc = crc32(rawBuf);

    const local = Buffer.alloc(30 + nameBuf.length);
    local.writeUInt32LE(0x04034b50, 0);
    local.writeUInt16LE(20, 4);
    local.writeUInt16LE(0x0800, 6);
    local.writeUInt16LE(8, 8);
    local.writeUInt16LE(0, 10);
    local.writeUInt16LE(0, 12);
    local.writeUInt32LE(crc, 14);
    local.writeUInt32LE(compBuf.length, 18);
    local.writeUInt32LE(rawBuf.length, 22);
    local.writeUInt16LE(nameBuf.length, 26);
    local.writeUInt16LE(0, 28);
    nameBuf.copy(local, 30);
    localParts.push(local, compBuf);

    const central = Buffer.alloc(46 + nameBuf.length);
    central.writeUInt32LE(0x02014b50, 0);
    central.writeUInt16LE(20, 4);
    central.writeUInt16LE(20, 6);
    central.writeUInt16LE(0x0800, 8);
    central.writeUInt16LE(8, 10);
    central.writeUInt16LE(0, 12);
    central.writeUInt16LE(0, 14);
    central.writeUInt32LE(crc, 16);
    central.writeUInt32LE(compBuf.length, 20);
    central.writeUInt32LE(rawBuf.length, 24);
    central.writeUInt16LE(nameBuf.length, 28);
    central.writeUInt16LE(0, 30);
    central.writeUInt16LE(0, 32);
    central.writeUInt16LE(0, 34);
    central.writeUInt16LE(0, 36);
    central.writeUInt32LE(0, 38);
    central.writeUInt32LE(offset, 42);
    nameBuf.copy(central, 46);
    centralParts.push(central);

    offset += local.length + compBuf.length;
  }
  const centralBuf = Buffer.concat(centralParts);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(0, 4);
  eocd.writeUInt16LE(0, 6);
  eocd.writeUInt16LE(entries.length, 8);
  eocd.writeUInt16LE(entries.length, 10);
  eocd.writeUInt32LE(centralBuf.length, 12);
  eocd.writeUInt32LE(offset, 16);
  eocd.writeUInt16LE(0, 20);
  return Buffer.concat([...localParts, centralBuf, eocd]);
}

function xmlEsc(s) {
  return String(s ?? '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;')
    .replace(/[\x00-\x08\x0b\x0c\x0e-\x1f]/g, '');
}

function docxParagraph(text, { bold = false, size = 22, color = null, spaceAfter = 120 } = {}) {
  const rPr = [
    bold ? '<w:b/>' : '',
    `<w:sz w:val="${size}"/>`,
    color ? `<w:color w:val="${color}"/>` : '',
  ]
    .filter(Boolean)
    .join('');
  return `<w:p><w:pPr><w:spacing w:after="${spaceAfter}"/></w:pPr><w:r><w:rPr>${rPr}</w:rPr><w:t xml:space="preserve">${xmlEsc(text)}</w:t></w:r></w:p>`;
}

function exportDocx(meeting, mode = 'both', { t = (s) => s } = {}) {
  const paras = [];
  paras.push(docxParagraph(meeting.name || t('未命名会议'), { bold: true, size: 34, color: '057361', spaceAfter: 160 }));
  paras.push(
    docxParagraph(`${t('日期')}：${meeting.date || ''}   ${t('时长')}：${fmtShortTime(meeting.duration || 0)}`, {
      size: 20,
      color: '526763',
      spaceAfter: 200,
    }),
  );
  if (meeting.gaps?.length) {
    paras.push(
      docxParagraph(
        `${t('录音缺失')}：` +
          meeting.gaps.map((g) => `${t(g.track)} ${fmtShortTime(g.start)}–${fmtShortTime(g.end)}`).join('，'),
        { size: 20, color: '934905', spaceAfter: 160 },
      ),
    );
  }
  if (mode === 'both' && meeting.summary) {
    for (const raw of meeting.summary.split(/\r?\n/)) {
      const line = raw.trim();
      if (!line) continue;
      if (line.startsWith('## ')) {
        paras.push(docxParagraph(line.slice(3), { bold: true, size: 26, color: '192B2A', spaceAfter: 100 }));
      } else {
        paras.push(docxParagraph(line, { size: 22, spaceAfter: 90 }));
      }
    }
  }
  if (mode === 'both' && meeting.notes?.length) {
    paras.push(docxParagraph(t('我的笔记'), { bold: true, size: 26, color: '192B2A', spaceAfter: 100 }));
    for (const n of meeting.notes) {
      paras.push(
        docxParagraph(`[${fmtShortTime(n.sec)}] ${n.mark ? '★ ' : ''}${n.text || t('标记重点')}`, {
          size: 21,
          spaceAfter: 80,
        }),
      );
    }
  }
  paras.push(docxParagraph(t('全文'), { bold: true, size: 26, color: '192B2A', spaceAfter: 120 }));
  for (const row of meeting.rows || []) {
    const lines = pickLines(row, mode, t);
    paras.push(
      docxParagraph(`[${fmtShortTime(row.s)}] ${speakerLabel(row.who, t)}`, {
        bold: true,
        size: 20,
        color: '057361',
        spaceAfter: 40,
      }),
    );
    if (lines.length === 2) {
      paras.push(docxParagraph(lines[0], { size: 20, color: '526763', spaceAfter: 40 }));
      paras.push(docxParagraph(lines[1], { size: 22, spaceAfter: 140 }));
    } else {
      paras.push(docxParagraph(lines[0], { size: 22, spaceAfter: 140 }));
    }
  }

  const documentXml =
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
    '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">' +
    `<w:body>${paras.join('')}<w:sectPr/></w:body></w:document>`;
  const contentTypes =
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
    '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">' +
    '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>' +
    '<Default Extension="xml" ContentType="application/xml"/>' +
    '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>' +
    '</Types>';
  const rels =
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' +
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
    '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>' +
    '</Relationships>';

  return buildZip([
    { name: '[Content_Types].xml', data: contentTypes },
    { name: '_rels/.rels', data: rels },
    { name: 'word/document.xml', data: documentXml },
  ]);
}

const FORMAT_FILES = {
  zh: {
    srt: '字幕.srt',
    vtt: '字幕.vtt',
    md: '会议记录.md',
    csv: '全文.csv',
    json: '会议记录.json',
    txt: '双语全文.txt',
    docx: '会议纪要.docx',
  },
  en: {
    srt: 'Subtitles.srt',
    vtt: 'Subtitles.vtt',
    md: 'Meeting.md',
    csv: 'Transcript.csv',
    json: 'Meeting.json',
    txt: 'Transcript.txt',
    docx: 'Minutes.docx',
  },
};

function exportFileName(kind, isZh = true) {
  return (isZh ? FORMAT_FILES.zh : FORMAT_FILES.en)[kind] || `export.${kind}`;
}

function renderExport(meeting, kind, mode = 'both', opts = {}) {
  switch (kind) {
    case 'srt':
      return exportSrt(meeting, mode, opts);
    case 'vtt':
      return exportVtt(meeting, mode, opts);
    case 'md':
      return exportMarkdown(meeting, mode, opts);
    case 'csv':
      return exportCsv(meeting, mode, opts);
    case 'txt':
      return exportTxt(meeting, mode, opts);
    case 'json':
      return exportJson(meeting, mode, opts);
    case 'docx':
      return exportDocx(meeting, mode, opts);
    default:
      throw Error(`不支持的导出格式：${kind}`);
  }
}

module.exports = {
  formatClock,
  fmtShortTime,
  buildCues,
  exportSrt,
  exportVtt,
  exportMarkdown,
  exportCsv,
  exportTxt,
  exportJson,
  exportDocx,
  exportFileName,
  renderExport,
};
