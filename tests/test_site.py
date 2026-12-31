"""官网：台词和对照表与示例会议一致，页面不向外请求，体积不超预算。"""

import re
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SITE = ROOT / "site"
PAGE = (SITE / "index.html").read_text(encoding="utf-8")
STYLE = (SITE / "style.css").read_text(encoding="utf-8")
SCRIPT = (SITE / "main.js").read_text(encoding="utf-8")


def plain(html):
    return re.sub(r"<[^>]+>", "", html)


class TestSite(unittest.TestCase):
    def test_lines_match_the_sample_meeting(self):
        sample = (ROOT / "windows/review/sample.js").read_text(encoding="utf-8")
        new = sample[: sample.index("id: 'old'")]
        expected = [
            tuple(
                re.search(rf"(?:'{lang}'|\b{lang}): '([^']+)'", block)[1]
                for lang in ("zh", "en", "es", "pt-BR")
            )
            for block in new.split("texts: {")[1:]
        ]
        shown = [
            (plain(zh), en, es, pt)
            for zh, es, pt, en in re.findall(
                r'<li data-at="\d">.*?<p class="zh">(.*?)</p>'
                r'<p class="src" lang="en" data-es="([^"]+)" data-pt-br="([^"]+)">(.*?)</p></li>',
                PAGE,
            )
        ]
        self.assertEqual(len(shown), 7)
        self.assertEqual(shown, expected)

    def test_times_match_the_sample_meeting(self):
        sample = (ROOT / "windows/review/sample.js").read_text(encoding="utf-8")
        seconds = re.findall(r"^\s+s: (\d+),", sample[: sample.index("id: 'old'")], re.M)
        self.assertEqual(
            re.findall(r'<li data-at="\d"><time>([\d:]+)</time>', PAGE),
            [f"{int(s) // 60:02d}:{int(s) % 60:02d}" for s in seconds],
        )

    def test_comparison_quotes_the_sample_meetings(self):
        sample = (ROOT / "windows/review/sample.js").read_text(encoding="utf-8")
        trade = (ROOT / "windows/review/trade.js").read_text(encoding="utf-8")
        cut = sample.index("id: 'old'")
        said = {
            date: {
                (f"00:{int(s):02d}", zh)
                for s, zh in re.findall(r"^\s+s: (\d+),.*?\bzh: '([^']+)'", part, re.M | re.S)
            }
            for date, part in (("06/18", sample[:cut]), ("06/11", sample[cut:]))
        }
        topics = {
            name: re.compile(pattern, re.I)
            for name, pattern in re.findall(
                r"^\s+(\S+):\s*/(.+)/i,$", trade[trade.index("const topics") :], re.M
            )
        }
        table = PAGE[PAGE.index('<table class="versus">') : PAGE.index("</table>")]
        dates = re.findall(r'<th scope="col"><time>([\d/]+)</time>', table)
        self.assertEqual(dates, ["06/11", "06/18"])
        rows = re.findall(r'<th scope="row">(.*?)</th>\s*<td>(.*?)</td>\s*<td>(.*?)</td>', table, re.S)
        self.assertEqual([row[0] for row in rows], list(topics))
        for topic, *cells in rows:
            for date, cell in zip(dates, cells, strict=True):
                quotes = re.findall(r"<time>([\d:]+)</time><span>(.*?)</span>", cell)
                self.assertTrue(quotes)
                for time, text in quotes:
                    with self.subTest(date=date, text=text):
                        self.assertIn((time, plain(text)), said[date])
                        self.assertRegex(plain(text), topics[topic])

    def assets(self):
        found = re.findall(r'\b(?:src|srcset)="([^"]+)"', PAGE) + re.findall(
            r'<link [^>]*href="([^"]+)"', PAGE
        )
        names = re.findall(r"addPicture\('[^']+', '(\w+)'", SCRIPT)
        late = [f"img/{name}{end}.webp" for name in names for end in ("", "-narrow")]
        self.assertEqual(len(late), 4)
        return (
            found
            + late
            + [u for u in re.findall(r'url\("?([^")]+)', STYLE) if not u.startswith("data:")]
        )

    def test_assets_are_local_and_exist(self):
        for asset in self.assets():
            with self.subTest(asset=asset):
                self.assertNotRegex(asset, r"^(?:https?:)?//")
                self.assertTrue((SITE / asset).is_file())
        self.assertNotRegex(STYLE, r"@import")
        self.assertNotRegex(SCRIPT, r"https?://|\bfetch\(")

    def test_weight_stays_in_budget(self):
        def kb(*names):
            return sum((SITE / n).stat().st_size for n in names) / 1000

        self.assertLess(kb("index.html", "style.css", "main.js"), 80)
        self.assertLess(kb(*(f"fonts/{p.name}" for p in (SITE / "fonts").glob("*.woff2"))), 150)
        for name in ("a1", "a2", "a3", "a4", "a5"):
            self.assertLess(kb(f"img/{name}.webp"), 250, name)
        for name in ("a1", "a2", "a3", "a5"):
            self.assertLess(kb(f"img/{name}-narrow.webp"), 100, name)
        self.assertLess(kb(*(f"img/{p.name}" for p in (SITE / "img").iterdir())), 900)

    def test_downloads_match_the_release(self):
        """两个平台并列，都直接指向当前版本的安装包。"""
        build = (ROOT / "build.sh").read_text(encoding="utf-8")
        version = re.search(r"CFBundleShortVersionString</key><string>([^<]+)<", build)[1]
        base = (
            f"https://github.com/inkharbor7665/Hearlate/releases/download/v{version}/Hearlate-{version}-"
        )
        self.assertEqual(
            re.findall(r'href="([^"]+/releases/download/[^"]+)"', PAGE),
            [f"{base}macOS-arm64.dmg", f"{base}Windows-x64.exe"],
        )
        self.assertIn(f"当前版本 {version}。", PAGE)

    def test_images_below_the_first_screen_load_late(self):
        below = PAGE[PAGE.index('id="captions"') :]
        for tag in re.findall(r"<img [^>]+>", below):
            self.assertIn('loading="lazy"', tag)

    def test_online_layout_keeps_old_demo_links(self):
        head = PAGE[: PAGE.index("</head>")]
        self.assertLess(head.index("location.replace('demo/'+location.search"), head.index("stylesheet"))
        self.assertEqual(re.findall(r'href="(demo/[^"]*)"', PAGE), ["demo/?lang=zh"] * 2)
        with tempfile.TemporaryDirectory() as temp:
            subprocess.run(["bash", str(SITE / "stage.sh"), temp], check=True)
            out = Path(temp)
            demo = (out / "demo/index.html").read_text(encoding="utf-8")
            parts = re.findall(r'(?:src|href)="([^"#:]+)"', demo)
            self.assertGreaterEqual(len(parts), 4)
            for name in ["index.html", ".nojekyll", *self.assets(), *(f"demo/{part}" for part in parts)]:
                with self.subTest(name=name):
                    self.assertTrue((out / name).is_file())
            self.assertEqual(list(out.rglob("*.sh")), [])


if __name__ == "__main__":
    unittest.main()
