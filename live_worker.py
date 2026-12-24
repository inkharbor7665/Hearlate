# 开会时边听边认：从标准输入收「对方声音」（16kHz 单声道 float32），
# 按停顿断句，用 whisper 认成文字，往标准输出一行一个 JSON：
#   {"t":"ready"}
#   {"t":"partial","uid":3,"text":"..."}           这句还没说完，先给个草稿
#   {"t":"final","uid":3,"text":"...","start":12.3,"end":15.1}   这句说完了
#   {"t":"drop","uid":3}                           刚才那段不是人话，草稿作废
#   {"t":"refused","status":401}                  云端拒绝了密钥或余额不足，随后退出
# 用法：python -I live_worker.py <语言代码或 auto> [--cloud]

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from meeting_translate.config import use_local_packages

use_local_packages()  # 要在导入 NumPy 之前
from meeting_translate.live import main  # noqa: E402

if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if a != "--cloud"]
    main(args[0] if args else None, use_cloud="--cloud" in sys.argv)
