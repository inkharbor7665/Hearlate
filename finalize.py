"""会后整理入口。用 python -IB finalize.py <录音目录> 运行。"""

import argparse
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from meeting_translate.config import UserError, describe, report, use_local_packages
from meeting_translate.i18n import t

use_local_packages()  # 要在导入 NumPy 之前
from meeting_translate.pipeline import Status, main  # noqa: E402


def cli():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("recording", type=Path)
    directory = parser.parse_args().recording.resolve(strict=True)
    try:
        return main(str(directory))
    except UserError as exc:
        Status(str(directory)).set("failed", str(exc))
        return 1
    except Exception as exc:
        status = Status(str(directory))
        report(f"finalize failed: {describe(exc)}")
        status.set("failed", t("整理程序出错（{0}），请检查配置和录音。", type(exc).__name__))
        return 1


if __name__ == "__main__":
    sys.exit(cli())
