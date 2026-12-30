#!/usr/bin/env bash
# 重新生成标题字体：只留页面标题用到的字。改了 index.html 里的 h1、h2 或品牌名之后运行。
# 会从 Google Fonts 下载，页面本身不向外请求字体。两款字体都是 OFL 授权，见 fonts/OFL.txt。
set -euo pipefail
cd "$(dirname "$0")"
UA='Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36'
grab() { # 字体名 文字 输出文件
  local css
  css="$(curl -fsS -A "$UA" -G 'https://fonts.googleapis.com/css2' --data-urlencode "family=$1" --data-urlencode "text=$2")"
  curl -fsS -A "$UA" -o "fonts/$3" "$(grep -o 'https://[^)]*' <<<"$css" | head -1)"
}
HEADS="$(python3 - <<'PY'
import re
page = open("index.html", encoding="utf-8").read()
text = "".join(re.sub(r"<[^>]+>|\s", "", h) for h in re.findall(r"<h[12][^>]*>(.*?)</h[12]>", page, re.S))
print("".join(sorted(set(text))))
PY
)"
LATIN="$(python3 -c 'print("".join(map(chr, range(32, 127))) + "¿¡áéíóúñüãõâêôàç·“”‘’–—…→ÁÉÍÓÚÑÃÕÇ")')"
grab 'Noto Sans SC:wght@900' "$HEADS" heading.woff2
grab 'Hanken Grotesk:wght@400..800' "$LATIN" latin.woff2
ls -l fonts
