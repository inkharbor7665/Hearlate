"""给 preview.sh 准备几场虚构的会议，存进临时的 MEETING_HOME。

中文界面是英语会议译成中文，其他界面是西语会议译成英文。
"""

import datetime as dt
import os
import sys
import tempfile
import wave
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from meeting_translate import archive, config, files, i18n, records

ZH = i18n.is_zh()
SOURCE, TARGET = ("en", "zh-Hans") if ZH else ("es", "en")
SECONDS = 141

# 开始、结束、谁说的、西语、英语、中文
LINES = [
    (12, 19, "对方 1", "Buenos días, soy Marina, de compras.", "Good morning, this is Marina from purchasing.", "早上好，我是采购部的 Marina。"),
    (21, 34, "对方 1", "El primer lote es de 12 toneladas y puede llegar el 15 de marzo.", "The first batch is 12 tons and can arrive on March 15.", "第一批 12 吨，3 月 15 日能到。"),
    (36, 52, "对方 1", "El presupuesto aprobado es de 48.500 USD, sin flete. El flete es alrededor del 6%.", "The approved budget is USD 48,500, freight not included. Freight is about 6%.", "批下来的预算是 48,500 美元，不含运费，运费约占 6%。"),
    (55, 64, "我", "Podemos pagar el flete a medias.", "We can split the freight fifty-fifty.", "运费可以各付一半。"),
    (66, 88, "对方 1", "Necesitamos 20 toneladas más antes de fin de abril.", "We need 20 more tons by the end of April.", "4 月底前还要再加 20 吨。"),
    (92, 104, "对方 2", "¿Quién firma el contrato por su parte?", "Who will sign the contract on your side?", "你们这边谁来签合同？"),
    (110, 118, "我", "Lo revisa nuestro equipo legal y lo enviamos antes del próximo miércoles.", "Our legal team will review it, and we'll send it by next Wednesday.", "我们法务看过以后，下周三之前发给你们。"),
    (121, 138, "对方 1", "Perfecto. Nos vemos de nuevo el viernes a las 10.", "Great. Let's meet again on Friday at 10 a.m.", "好，那周五上午 10 点再开一次会。"),
]  # fmt: skip

SUMMARY_EN = """## In one sentence
- 12 tons arrive on March 15, freight is split fifty-fifty, and the contract goes out by next Wednesday. [00:21]
## What was discussed
- The approved budget is USD 48,500, freight not included. Freight is about 6%. [00:36]
- 12 tons in the first batch, and a second batch by the end of April. [01:06]
## Their questions and concerns
- They want to know who signs the contract on our side. [01:32]
## Our answers and commitments
- We can cover half of the freight. [00:55]
- Legal reviews the contract, then we send it by next Wednesday. [01:50]
## Next steps
- Us: send the contract by next Wednesday. [01:50]
- Both: meet again on Friday at 10 a.m. [02:01]
## Worth checking
- Extra quantity: 20 tons in the original, 22 tons in the translation. Go by the recording. [01:06]"""

SUMMARY_ZH = """## 一句话总结
- 第一批 12 吨定在 3 月 15 日交付，运费双方各担一半，合同下周三前发出。 [00:21]
## 讨论了什么
- 批下来的预算是 48,500 美元，不含运费，运费约占 6%。 [00:36]
- 第一批要 12 吨，4 月底前再追加一批。 [01:06]
## 对方提出的问题和关心的事
- 想知道我方由谁签合同。 [01:32]
## 我方的回答和答应的事
- 运费可以分摊一半。 [00:55]
- 合同经法务看过后，下周三之前发出。 [01:50]
## 接下来要做的事
- 我方：下周三前发合同。 [01:50]
- 双方：周五上午 10 点再开一次会。 [02:01]
## 要留意的地方
- 追加的数量，原文是 20 吨，译文写成了 22 吨，以录音为准。 [01:06]"""

# 几天前、几点、多少秒、英文名、中文名、还差什么
OTHERS = [
    (1, 15, 2700, "Roadmap sync", "产品路线沟通", ""),
    (1, 11, 1500, "Product launch call", "新品沟通会", "待补：纪要"),
    (4, 14, 3660, "Design review", "设计评审", ""),
    (22, 10, 900, "Customer check-in", "客户回访", ""),
]


def paragraphs():
    out = []
    for start, end, who, es, en, zh in LINES:
        text, shown = (en, zh) if ZH else (es, en)
        if start == 66:  # 故意译错一个数字，看得到「要核对」
            shown = shown.replace("20", "22")
        out.append({"start": start, "end": end, "speaker": who, "text": text, "zh": shown})
    return out


def save(base, name, started, seconds, paras, summary, note=""):
    meta = {
        "name": name,
        "date_text": started.strftime("%Y-%m-%d %H:%M"),
        "language": SOURCE,
        "target_language": TARGET,
        "note": note,
    }
    folder = base / f"{name}_{started:%Y%m%d-%H%M}"
    folder.mkdir(parents=True)
    records.save(folder, records.build(meta, paras, summary, started, seconds))
    return folder


def main():
    config.atomic_json(
        config.app_dir() / "config.json",
        {"python": sys.executable, "language": SOURCE, "target_language": TARGET},
    )
    base = config.output_dir(config.load_config())
    today = dt.datetime.now().astimezone().replace(hour=10, minute=0, second=0, microsecond=0)
    first = save(
        base,
        "示例供应商周会" if ZH else "Weekly supplier sync",
        today,
        SECONDS,
        paragraphs(),
        SUMMARY_ZH if ZH else SUMMARY_EN,
    )
    with tempfile.TemporaryDirectory() as temp:  # 静音的录音，只为了显示播放条
        with wave.open(os.path.join(temp, "system.wav"), "wb") as w:
            w.setparams((1, 2, archive.SR, 0, "NONE", "NONE"))
            w.writeframes(bytes(2 * archive.SR * SECONDS))
        archive.export_audio(temp, str(files.path(first, files.AUDIO)))
    done = "## 一句话总结\n- 按计划推进。" if ZH else "## In one sentence\n- Everything is on track."
    for days, hour, seconds, en, zh, note in OTHERS:
        started = (today - dt.timedelta(days=days)).replace(hour=hour)
        save(base, zh if ZH else en, started, seconds, paragraphs()[:1], "" if note else done, note)


main()
