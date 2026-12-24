"""由 install.sh 调用。为当前用户准备运行环境和离线模型。"""

import argparse
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT))
from meeting_translate import config  # noqa: E402


def prepare_venv(directory):
    if not directory.exists():
        subprocess.run([sys.executable, "-I", "-m", "venv", str(directory)], check=True)
    if not (directory / "pyvenv.cfg").is_file() or directory.is_symlink():
        raise SystemExit("venv 不是独立虚拟环境，已停止。")
    python = str(directory / "bin/python")
    if shutil.which("uv"):
        install = ["uv", "pip", "install", "--python", python]
    else:
        install = [python, "-I", "-m", "pip", "install", "--disable-pip-version-check"]
    subprocess.run([*install, "-r", str(ROOT / "requirements.txt")], check=True)


def prepare_runtime(offline):
    home = config.app_dir()
    home.mkdir(mode=0o700, parents=True, exist_ok=True)
    cfg = config.load_config()
    for name in ("ffmpeg", "ffprobe"):
        value = os.getenv("MEETING_" + name.upper()) or cfg[name]
        found = shutil.which(config.executable(value))
        if not found:
            raise SystemExit(f"找不到 {name}，请安装 FFmpeg 或配置 {name} 的路径。")
        cfg[name] = str(Path(found).absolute())
    if os.getenv("MEETING_WHISPER_MODEL"):
        cfg["whisper_model"] = os.environ["MEETING_WHISPER_MODEL"]

    python = config.data_path(os.getenv("MEETING_PYTHON") or cfg["python"])
    if python == home / "venv/bin/python" and not offline:
        prepare_venv(home / "venv")
    if not os.access(python, os.X_OK):
        raise SystemExit("找不到可用的 Python，请设置 MEETING_PYTHON 或使用默认安装方式。")
    cfg["python"] = str(python)
    # 切换到目标解释器检查依赖。只在成功后写入配置。
    subprocess.run(
        [str(python), "-IB", __file__, "--check-model", *(["--offline"] if offline else [])],
        input=json.dumps(cfg),
        text=True,
        check=True,
    )
    config.atomic_json(home / "config.json", cfg)
    print(f"运行环境检查通过。配置文件位于 {home / 'config.json'}")


def check_model(offline):
    import mlx_whisper

    from meeting_translate.local import model_path

    if not callable(mlx_whisper.transcribe):
        raise SystemExit("无法加载 Whisper")
    model_path(json.load(sys.stdin), download=not offline)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--offline", action="store_true")
    parser.add_argument("--check-model", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.check_model:
        check_model(args.offline)
    else:
        prepare_runtime(args.offline)
