# ruff: noqa: E402
"""本机实测：免费路线的 Apple 翻译在折扣、金额、首付、付款条件上错在哪。句子全是编的。

用法：MEETING_TRANSLATE_TOOL=<HearlateTranslate 的路径> python3 tests/check_translation.py
要 macOS 26 以上，并且已经下载英语、西语、葡语和中文的翻译语言包。
逐句打印原文、译文和应用会给的提醒。对错要人来看。
"""

import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from meeting_translate import apple, quality

SENTENCES = {
    "en": [
        "We can give you a five percent discount if you pay in cash.",
        "The unit price is fifty cents, not fifty dollars.",
        "We need a thirty percent down payment before production starts.",
        "You can pay in three monthly installments, interest-free.",
        "The balance is due thirty days after shipment.",
        "The total comes to twelve thousand five hundred dollars.",
        "That is fifteen percent off the list price for orders over two hundred units.",
        "Payment in full is required before we release the goods.",
    ],
    "es": [
        "Te damos un descuento del cinco por ciento si pagas al contado.",
        "El precio unitario es de cincuenta céntimos de euro.",
        "Necesitamos un anticipo del treinta por ciento antes de empezar la producción.",
        "Puede pagar en tres cuotas mensuales sin intereses.",
        "El saldo se paga treinta días después del envío.",
        "El total son doce mil quinientos dólares.",
        "Hay un quince por ciento de rebaja en pedidos de más de doscientas unidades.",
        "La entrada es de dos mil euros y el resto en seis plazos.",
    ],
    "pt": [
        "Damos um desconto de cinco por cento à vista.",
        "O preço unitário é de cinquenta centavos.",
        "Precisamos de trinta por cento de entrada antes de começar a produção.",
        "Pode pagar em três parcelas sem juros.",
        "O saldo vence trinta dias depois do embarque.",
        "O total fica em doze mil e quinhentos reais.",
        "Para pedidos acima de duzentas unidades tem quinze por cento de desconto.",
        "A entrada é de dois mil reais e o restante em seis vezes.",
    ],
}
# 中文是默认的译文语言；葡语和西语再看一遍译成英语
PAIRS = (("en", "zh-Hans"), ("es", "zh-Hans"), ("pt", "zh-Hans"), ("es", "en"), ("pt", "en"))


def main():
    if not apple.tool():
        sys.exit("需要 macOS 26 以上，并用 MEETING_TRANSLATE_TOOL 指向 HearlateTranslate")
    for source, target in PAIRS:
        texts = SENTENCES[source]
        results = apple.translate(texts, source, target)
        print(f"\n## {source} → {target}\n")
        print("| 原文 | 译文 | 提醒 |\n|---|---|---|")
        for text, item in zip(texts, results, strict=True):
            out = item.get("text", "")
            flags = (
                quality.warnings({"text": text, "zh": out, "mt": "apple"}, source, target) if out else ""
            )
            print(f"| {text} | {out or '（没翻成：' + item.get('error', '') + '）'} | {flags} |")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as home:
        os.environ["MEETING_HOME"] = home
        main()
