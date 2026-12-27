'use strict';
// Fictional two-meeting negotiation sample. Runs in memory and resets on close.
const SAMPLE_LANGS = ['en', 'es', 'pt-BR', 'zh'];
const isQuestionOrWish = (text) =>
  /[?？]/.test(text) || /\b(?:we need|necesitamos|precisamos)\b|希望/i.test(text);
const isCommitment = (text) => /^(?:I will\b|Voy a\b|Vou\b|我(?:明天)?会)/i.test(text);
const SPEAKERS = {
  elena: { en: 'Elena', es: 'Elena', 'pt-BR': 'Elena', zh: 'Elena' },
  me: { en: 'Me', es: 'Yo', 'pt-BR': 'Eu', zh: '我' },
};
const samples = [
  {
    id: 'new',
    names: {
      en: 'Northport · Order Confirmation',
      es: 'Northport · Confirmación de pedido',
      'pt-BR': 'Northport · Confirmação de pedido',
      zh: '北港 · 确认订单',
    },
    date: '06/18',
    lines: [
      {
        s: 0,
        speaker: 'elena',
        texts: {
          en: 'The updated quote is USD 48,500.00, excluding freight.',
          es: 'La cotización actualizada es de USD 48.500,00, sin flete.',
          'pt-BR': 'A cotação atualizada é de USD 48.500,00, sem frete.',
          zh: '最新报价是 48,500 美元，不含运费。',
        },
      },
      {
        s: 6,
        speaker: 'me',
        texts: {
          en: 'Is the USD 900 freight still billed separately?',
          es: '¿El flete de USD 900 sigue cobrándose por separado?',
          'pt-BR': 'O frete de USD 900 continua cobrado à parte?',
          zh: '900 美元运费还是单独计算吗？',
        },
      },
      {
        s: 11,
        speaker: 'elena',
        texts: {
          en: 'Yes. 5 kg for samples, and 20 tons for the order.',
          es: 'Sí. Son 5 kg de muestras, y 20 toneladas para el pedido.',
          'pt-BR': 'Sim. São 5 kg de amostras, e 20 toneladas para o pedido.',
          zh: '对。样品 5 公斤，订单 20 吨。',
        },
      },
      {
        s: 18,
        speaker: 'me',
        texts: {
          en: 'We pay a 30% deposit upfront and the balance after delivery.',
          es: 'Pagamos un 30% de anticipo y el saldo tras la entrega.',
          'pt-BR': 'Pagamos 30% de entrada e o restante após a entrega.',
          zh: '我们预付 30%，余款交货后结清。',
        },
      },
      {
        s: 24,
        speaker: 'elena',
        texts: {
          en: 'Delivery is scheduled for July 15.',
          es: 'La entrega queda programada para el 15 de julio.',
          'pt-BR': 'A entrega ficou marcada para 15 de julho.',
          zh: '交货日期定在 7 月 15 日。',
        },
      },
      {
        s: 29,
        speaker: 'me',
        texts: {
          en: 'I will send the contract on Friday.',
          es: 'Voy a enviar el contrato el viernes.',
          'pt-BR': 'Vou enviar o contrato na sexta-feira.',
          zh: '我会在周五发合同。',
        },
      },
      {
        s: 34,
        speaker: 'elena',
        texts: {
          en: 'I will confirm the freight by email tomorrow.',
          es: 'Voy a confirmar el flete por correo mañana.',
          'pt-BR': 'Vou confirmar o frete por e-mail amanhã.',
          zh: '我明天会发邮件确认运费。',
        },
      },
    ],
  },
  {
    id: 'old',
    names: {
      en: 'Northport · Initial Quote',
      es: 'Northport · Cotización inicial',
      'pt-BR': 'Northport · Cotação inicial',
      zh: '北港 · 初轮询价',
    },
    date: '06/11',
    lines: [
      {
        s: 0,
        speaker: 'elena',
        texts: {
          en: 'The initial offer is USD 51,000.00, excluding freight.',
          es: 'La primera oferta es de USD 51.000,00, sin flete.',
          'pt-BR': 'A primeira oferta é de USD 51.000,00, sem frete.',
          zh: '初步报价是 51,000 美元，不含运费。',
        },
      },
      {
        s: 6,
        speaker: 'me',
        texts: {
          en: 'Can we start with 15 tons?',
          es: '¿Podemos empezar con 15 toneladas?',
          'pt-BR': 'Podemos começar com 15 toneladas?',
          zh: '能否先订 15 吨？',
        },
      },
      {
        s: 11,
        speaker: 'elena',
        texts: {
          en: 'Estimated delivery is July 10.',
          es: 'La fecha estimada de entrega es el 10 de julio.',
          'pt-BR': 'A previsão de entrega é 10 de julho.',
          zh: '预计 7 月 10 日交货。',
        },
      },
      {
        s: 16,
        speaker: 'me',
        texts: {
          en: 'We need better payment terms.',
          es: 'Necesitamos mejores condiciones de pago.',
          'pt-BR': 'Precisamos de melhores condições de pagamento.',
          zh: '我们希望改善付款条件。',
        },
      },
      {
        s: 21,
        speaker: 'elena',
        texts: {
          en: 'I will review the price and lead time tomorrow.',
          es: 'Voy a revisar el precio y el plazo mañana.',
          'pt-BR': 'Vou revisar o preço e o prazo amanhã.',
          zh: '我明天会复核价格和交期。',
        },
      },
    ],
  },
].map(({ id, names, date, lines }) => {
  const rows = lines.map(({ s, speaker, texts }) => ({
    s,
    who: SPEAKERS[speaker].zh,
    whoByLang: SPEAKERS[speaker],
    texts,
    text: texts.en,
    zh: texts.zh,
  }));
  // Extract minutes and action items per language with deterministic local rules.
  const summaries = Object.fromEntries(SAMPLE_LANGS.map((lang) => [lang, []]));
  const todoMap = new Map();
  for (const row of rows) {
    const time = '[00:' + String(row.s).padStart(2, '0') + ']';
    for (const lang of SAMPLE_LANGS) {
      const line = row.texts[lang];
      const speaker = row.whoByLang[lang];
      if (isQuestionOrWish(line)) continue;
      if (isCommitment(line)) {
        if (!todoMap.has(row.s))
          todoMap.set(row.s, {
            id: String(row.s),
            time: row.s,
            text: '',
            textByLang: {},
            done: false,
          });
        const item = todoMap.get(row.s);
        item.textByLang[lang] = speaker + ' · ' + line;
        if (lang === 'zh') item.text = item.textByLang[lang];
      } else if (Object.values(Trade.topics).some((pattern) => pattern.test(line))) {
        summaries[lang].push('- ' + speaker + ' · ' + line + ' ' + time);
      }
    }
  }
  const summaryByLang = Object.fromEntries(
    SAMPLE_LANGS.map((lang) => [lang, summaries[lang].join('\n')]),
  );
  return {
    id,
    name: names.zh,
    names,
    date,
    language: 'en',
    target_language: 'zh-Hans',
    rows,
    summary: summaryByLang.zh,
    summaryByLang,
    todos: [...todoMap.values()],
  };
});
