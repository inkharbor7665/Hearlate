'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { loadCatalog } = require('./config.cjs');

const EXTRA_STRINGS = {
  en: {
    '快速连接': 'Quick Connect',
    '一把 xAI Grok 密钥即可开启实时字幕、翻译和会后纪要。':
      'One xAI Grok API key powers live captions, translation, and meeting minutes.',
    '自定义服务组合（OpenAI / Gemini / Ollama 等）':
      'Custom services (OpenAI / Gemini / Ollama, etc.)',
    '体验示例会议': 'Try Sample Meeting',
    '新会议': 'New Meeting',
    '设置': 'Settings',
    '管理密钥': 'Manage Keys',
    '会议名称': 'Meeting name',
    '会议语言': 'Meeting language',
    '译文语言': 'Target language',
    '会议方式': 'Meeting mode',
    '线上会议（电脑声音）': 'Online (system audio)',
    '线下会议（仅麦克风）': 'In-person (microphone)',
    '本场词表': 'Glossary',
    '选择客户词库': 'Select customer glossary',
    '另存词库': 'Save glossary',
    '删除词库': 'Delete glossary',
    '同时录制麦克风，用于会后整理': 'Also record microphone for post-meeting transcript',
    '开始会议': 'Start Meeting',
    '会议记录': 'Meetings',
    '商务核对': 'Business Review',
    '打开文件夹': 'Open Folder',
    '导出': 'Export',
    '重新整理': 'Retry',
    '打开': 'Open',
    '防共享': 'Hide Share',
    '已隐藏': 'Hidden',
    '精简': 'Compact',
    '展开': 'Expand',
    '回看': 'Panel',
    '收起': 'Hide',
    '标重点': 'Mark',
    '结束': 'End',
    '字幕': 'Captions',
    '实时纪要': 'Live Minutes',
    '笔记': 'Notes',
    '帮手': 'Assist',
    '刚才说了什么': 'What was just said?',
    '帮我想接话': 'Suggest replies',
    '翻成对方语言': 'Translate what I want to say',
    '自动更新': 'Auto update',
    '立即更新': 'Refresh',
    '复制纪要': 'Copy Minutes',
    '保存笔记': 'Add Note',
    '正在听对方说话…': 'Listening…',
    '服务': 'Services',
    '词库与纠错': 'Glossary & Fixes',
    '通用': 'General',
    '语音识别': 'Speech Recognition',
    '翻译与纪要': 'Translation & Minutes',
    '备用翻译服务': 'Fallback Provider',
    '测试连接': 'Test Connection',
    '保存密钥': 'Save Key',
    '移除密钥': 'Remove Key',
    '遮住号码（发给翻译前隐藏手机号、邮箱、证件号和银行卡号）':
      'Mask numbers (hide phone, email, ID, and card numbers before translation)',
    '会后区分对方发言人（支持 Deepgram / ElevenLabs / AssemblyAI / Soniox / Gemini）':
      'Speaker diarization after meeting (Deepgram / ElevenLabs / AssemblyAI / Soniox / Gemini)',
    '实时滚动纪要（开会时自动生成摘要、议题、结论和待办）':
      'Live rolling minutes (auto-generate summary, topics, decisions, and tasks)',
    '字幕二次校准（后台结合上下文优化字幕，保护数字和日期）':
      'Caption calibration (refine finalized captions with context; numbers & dates protected)',
    'AI 专有名词纠错（按词库自动修正人名和术语）':
      'AI term correction (auto-fix misheard names and glossary terms)',
    '显示原文': 'Show original text',
    '高亮数字、金额和日期': 'Highlight numbers, prices, and dates',
    '屏幕共享时隐藏窗口': 'Hide window during screen sharing',
    '字号': 'Font size',
    '透明度': 'Opacity',
    '自动导出格式': 'Auto-export formats',
    '全局快捷键': 'Global hotkeys',
    '开始/结束录音': 'Start / stop recording',
    '标记重点': 'Mark highlight',
    '界面语言': 'Interface language',
    '会议背景说明': 'Meeting background context',
    '自动改错词': 'Auto word replacements',
    '认错的写法': 'Misheard text',
    '正确写法': 'Correct text',
    '添加': 'Add',
    '返回': 'Back',
    '保存': 'Save',
    '取消': 'Cancel',
    '关闭': 'Close',
    '验证并保存': 'Verify & Save',
    '粘贴并连接': 'Paste & Connect',
    '获取密钥': 'Get Key',
    '无': 'None',
    '同步到两阶段': 'Use same for live & post-meeting',
    '导出成功': 'Exported',
    '已标记重点': 'Highlight marked',
    '已复制': 'Copied',
  },
  es: {
    '快速连接': 'Conexión rápida',
    '一把 xAI Grok 密钥即可开启实时字幕、翻译和会后纪要。':
      'Una clave de xAI Grok habilita subtítulos en vivo, traducción y actas.',
    '自定义服务组合（OpenAI / Gemini / Ollama 等）':
      'Servicios personalizados (OpenAI / Gemini / Ollama, etc.)',
    '体验示例会议': 'Probar reunión de ejemplo',
    '新会议': 'Nueva reunión',
    '设置': 'Configuración',
    '管理密钥': 'Gestionar claves',
    '会议名称': 'Nombre de la reunión',
    '会议语言': 'Idioma de la reunión',
    '译文语言': 'Idioma de destino',
    '会议方式': 'Modo de reunión',
    '线上会议（电脑声音）': 'En línea (audio del sistema)',
    '线下会议（仅麦克风）': 'Presencial (solo micrófono)',
    '本场词表': 'Glosario',
    '选择客户词库': 'Elegir glosario de cliente',
    '另存词库': 'Guardar glosario',
    '删除词库': 'Eliminar glosario',
    '同时录制麦克风，用于会后整理': 'Grabar también el micrófono para el acta',
    '开始会议': 'Iniciar reunión',
    '会议记录': 'Reuniones',
    '商务核对': 'Revisión comercial',
    '打开文件夹': 'Abrir carpeta',
    '导出': 'Exportar',
    '重新整理': 'Reintentar',
    '打开': 'Abrir',
    '防共享': 'Ocultar',
    '已隐藏': 'Oculto',
    '精简': 'Compacto',
    '展开': 'Expandir',
    '回看': 'Panel',
    '收起': 'Ocultar',
    '标重点': 'Marcar',
    '结束': 'Terminar',
    '字幕': 'Subtítulos',
    '实时纪要': 'Acta en vivo',
    '笔记': 'Notas',
    '帮手': 'Asistente',
    '刚才说了什么': '¿Qué se acaba de decir?',
    '帮我想接话': 'Sugerir respuestas',
    '翻成对方语言': 'Traducir lo que quiero decir',
    '自动更新': 'Autoactualizar',
    '立即更新': 'Actualizar',
    '复制纪要': 'Copiar acta',
    '保存笔记': 'Añadir nota',
    '正在听对方说话…': 'Escuchando…',
    '服务': 'Servicios',
    '词库与纠错': 'Glosario y correcciones',
    '通用': 'General',
    '语音识别': 'Reconocimiento de voz',
    '翻译与纪要': 'Traducción y actas',
    '备用翻译服务': 'Servicio de respaldo',
    '测试连接': 'Probar conexión',
    '保存密钥': 'Guardar clave',
    '移除密钥': 'Eliminar clave',
    '显示原文': 'Mostrar texto original',
    '高亮数字、金额和日期': 'Resaltar cifras, precios y fechas',
    '屏幕共享时隐藏窗口': 'Ocultar ventana al compartir pantalla',
    '字号': 'Tamaño',
    '透明度': 'Opacidad',
    '自动导出格式': 'Formatos de exportación automática',
    '全局快捷键': 'Atajos globales',
    '界面语言': 'Idioma de la interfaz',
    '返回': 'Volver',
    '保存': 'Guardar',
    '取消': 'Cancelar',
    '关闭': 'Cerrar',
    '验证并保存': 'Verificar y guardar',
    '粘贴并连接': 'Pegar y conectar',
    '获取密钥': 'Obtener clave',
    '无': 'Ninguno',
  },
  'pt-BR': {
    '快速连接': 'Conexão rápida',
    '一把 xAI Grok 密钥即可开启实时字幕、翻译和会后纪要。':
      'Uma chave xAI Grok ativa legendas ao vivo, tradução e atas.',
    '自定义服务组合（OpenAI / Gemini / Ollama 等）':
      'Serviços personalizados (OpenAI / Gemini / Ollama, etc.)',
    '体验示例会议': 'Testar reunião de exemplo',
    '新会议': 'Nova reunião',
    '设置': 'Configurações',
    '管理密钥': 'Gerenciar chaves',
    '会议名称': 'Nome da reunião',
    '会议语言': 'Idioma da reunião',
    '译文语言': 'Idioma de tradução',
    '会议方式': 'Modo de reunião',
    '线上会议（电脑声音）': 'Online (áudio do sistema)',
    '线下会议（仅麦克风）': 'Presencial (microfone)',
    '本场词表': 'Glossário',
    '选择客户词库': 'Selecionar glossário',
    '另存词库': 'Salvar glossário',
    '删除词库': 'Excluir glossário',
    '同时录制麦克风，用于会后整理': 'Gravar também o microfone para a ata',
    '开始会议': 'Iniciar reunião',
    '会议记录': 'Reuniões',
    '商务核对': 'Revisão comercial',
    '打开文件夹': 'Abrir pasta',
    '导出': 'Exportar',
    '重新整理': 'Tentar novamente',
    '打开': 'Abrir',
    '防共享': 'Ocultar',
    '已隐藏': 'Oculto',
    '精简': 'Compacto',
    '展开': 'Expandir',
    '回看': 'Painel',
    '收起': 'Ocultar',
    '标重点': 'Destacar',
    '结束': 'Encerrar',
    '字幕': 'Legendas',
    '实时纪要': 'Ata ao vivo',
    '笔记': 'Notas',
    '帮手': 'Assistente',
    '刚才说了什么': 'O que acabou de ser dito?',
    '帮我想接话': 'Sugerir respostas',
    '翻成对方语言': 'Traduzir o que quero dizer',
    '自动更新': 'Atualizar automaticamente',
    '立即更新': 'Atualizar',
    '复制纪要': 'Copiar ata',
    '保存笔记': 'Adicionar nota',
    '正在听对方说话…': 'Ouvindo…',
    '服务': 'Serviços',
    '词库与纠错': 'Glossário e correções',
    '通用': 'Geral',
    '语音识别': 'Reconhecimento de voz',
    '翻译与纪要': 'Tradução e atas',
    '备用翻译服务': 'Serviço reserva',
    '测试连接': 'Testar conexão',
    '保存密钥': 'Salvar chave',
    '移除密钥': 'Remover chave',
    '显示原文': 'Mostrar texto original',
    '高亮数字、金额和日期': 'Destacar números, preços e datas',
    '屏幕共享时隐藏窗口': 'Ocultar janela ao compartilhar tela',
    '字号': 'Tamanho',
    '透明度': 'Opacidade',
    '自动导出格式': 'Formatos de exportação automática',
    '全局快捷键': 'Atalhos globais',
    '界面语言': 'Idioma da interface',
    '返回': 'Voltar',
    '保存': 'Salvar',
    '取消': 'Cancelar',
    '关闭': 'Fechar',
    '验证并保存': 'Verificar e salvar',
    '粘贴并连接': 'Colar e conectar',
    '获取密钥': 'Obter chave',
    '无': 'Nenhum',
  },
};

const tables = {};

function resolveUiLanguage(pref, systemLocale = '') {
  if (pref && pref !== 'auto') return pref;
  const loc = String(systemLocale || Intl.DateTimeFormat().resolvedOptions().locale || '').toLowerCase();
  if (loc.startsWith('zh')) return 'zh-Hans';
  if (loc.startsWith('es')) return 'es';
  if (loc.startsWith('pt')) return 'pt-BR';
  return 'en';
}

function loadTable(lang) {
  if (lang === 'zh-Hans') return {};
  if (tables[lang]) return tables[lang];
  const { dir } = loadCatalog();
  const file = path.join(dir, `strings.${lang}.json`);
  const base = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, 'utf8')) : {};
  tables[lang] = { ...base, ...(EXTRA_STRINGS[lang] || {}) };
  return tables[lang];
}

function createI18n(lang = 'zh-Hans') {
  const active = lang === 'auto' ? resolveUiLanguage('auto') : lang;
  const table = loadTable(active);
  const { languages } = loadCatalog();
  const isZh = active === 'zh-Hans';

  function t(key, ...args) {
    let text = table[key] ?? key;
    for (let i = 0; i < args.length; i++) {
      text = text.replaceAll(`{${i}}`, String(args[i] ?? ''));
    }
    return text;
  }

  function languageName(code) {
    if (code === 'auto') return t('自动识别');
    if (code === 'zh-Hans') return t('简体中文');
    if (code === 'zh-Hant') return t('繁体中文');
    const found = languages.find((l) => l.code === code);
    if (!found) return code;
    if (isZh) return found.name;
    if (active === 'en') return found.english;
    try {
      const display = new Intl.DisplayNames([active], { type: 'language' }).of(code);
      if (display) return display.charAt(0).toUpperCase() + display.slice(1);
    } catch {}
    return found.english;
  }

  function targetNameEnglish(code) {
    if (code === 'zh-Hans') return 'Simplified Chinese';
    if (code === 'zh-Hant') return 'Traditional Chinese';
    const found = languages.find((l) => l.code === code);
    return found ? found.english : code;
  }

  function exportStrings() {
    return { lang: active, table, isZh };
  }

  return { lang: active, isZh, t, languageName, targetNameEnglish, exportStrings };
}

module.exports = { resolveUiLanguage, loadTable, createI18n };
