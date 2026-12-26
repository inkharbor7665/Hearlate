'use strict';
// 两次虚构的谈判。只在内存里演示，关闭后还原。
const samples = [
  {
    id: 'new',
    name: '青湾 · 确认订单',
    date: '06/18',
    lines: [
      [
        0,
        'Ana',
        'O valor agora é de R$ 48.500,00, sem frete.',
        '这次报价 48,500 雷亚尔，不含运费。',
      ],
      [6, '我', 'O frete de US$ 900 continua separado?', '900 美元运费还是单独计算吗？'],
      [
        11,
        'Ana',
        'Sim. São 5 kg de amostras e 20 toneladas no pedido.',
        '对。样品 5 公斤，订单 20 吨。',
      ],
      [
        18,
        '我',
        'Pagamos 30% de entrada e o restante após a entrega.',
        '我们预付 30%，余款交货后结清。',
      ],
      [24, 'Ana', 'A entrega ficou para o dia 15 de julho.', '交货日期定在 7 月 15 日。'],
      [29, '我', 'Vou enviar o contrato na sexta-feira.', '我会在周五发合同。'],
      [34, 'Ana', 'Eu confirmo o frete amanhã por e-mail.', '我明天会发邮件确认运费。'],
    ],
  },
  {
    id: 'old',
    name: '青湾 · 初轮询价',
    date: '06/11',
    lines: [
      [
        0,
        'Ana',
        'A primeira oferta é de R$ 51.000,00, sem frete.',
        '初步报价 51,000 雷亚尔，不含运费。',
      ],
      [6, '我', 'Podemos começar com 15 toneladas?', '能否先订 15 吨？'],
      [11, 'Ana', 'A previsão de entrega é 10 de julho.', '预计 7 月 10 日交货。'],
      [16, '我', 'Precisamos de uma condição de pagamento melhor.', '我们希望改善付款条件。'],
      [21, 'Ana', 'Vou revisar o preço e o prazo amanhã.', '我明天会复核价格和交期。'],
    ],
  },
].map(({ id, name, date, lines }) => {
  const rows = lines.map(([s, who, text, zh]) => ({ s, who, text, zh }));
  // 示例用原句摘录复现整理流程，不请求真实模型。询问和意向不能算作承诺。
  const summary = [],
    todos = [];
  for (const row of rows) {
    const time = '[00:' + String(row.s).padStart(2, '0') + ']';
    if (/[?？]/.test(row.zh) || row.zh.includes('希望')) continue;
    if (/^我(?:明天)?会/.test(row.zh)) {
      todos.push({ id: String(row.s), time: row.s, text: row.who + ' · ' + row.zh, done: false });
    } else if (Object.values(Trade.topics).some((pattern) => pattern.test(row.zh))) {
      summary.push('- ' + row.who + ' · ' + row.zh + ' ' + time);
    }
  }
  return { id, name, date, rows, summary: summary.join('\n'), todos };
});
