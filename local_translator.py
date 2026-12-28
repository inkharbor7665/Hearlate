# 在本机运行 Hy-MT3 翻译。模型载入好后往标准输出写一行 {"port": 端口}，标准输入关掉就退出。
# 访问口令从环境变量 LLAMA_API_KEY 传进来，不出现在进程参数里。
# 用法：python -I local_translator.py

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from meeting_translate.machine import serve  # noqa: E402

if __name__ == "__main__":
    sys.exit(serve())
