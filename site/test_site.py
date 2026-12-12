"""Checks for the GitHub Pages site: python3 -m unittest discover -s site -p 'test_*.py'

The site is built once into a temporary folder. The tests check that it holds what the playbook
(site/PLAYBOOK.md) asks of every ry-ops site, and that every word and number on it still comes from
the repository: the README, the Swift sources and scripts/make-visuals.py.
"""

from __future__ import annotations

import base64
import hashlib
import html
import json
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from html.parser import HTMLParser
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path.insert(0, str(HERE))

import art  # noqa: E402
import build  # noqa: E402

PAGES = ["index.html", "reference/index.html", "404.html"]
README = (ROOT / "README.md").read_text()


class Page(HTMLParser):
    """Collects what the tests look at: tags, links, sources, ids, scripts, meta and visible text."""

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.tags: list[tuple[str, dict]] = []
        self.ids: set[str] = set()
        self.scripts: list[tuple[dict, str]] = []
        self.text: list[str] = []
        self._script: dict | None = None
        self._buf: list[str] = []
        self._skip = 0  # inside <svg>, <style> or <script>
        self.h: list[tuple[str, str]] = []
        self._h: str | None = None
        self._hbuf: list[str] = []

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        self.tags.append((tag, a))
        if "id" in a:
            self.ids.add(a["id"])
        if tag == "script":
            self._script, self._buf = a, []
        if tag in ("svg", "style", "script"):
            self._skip += 1
        if tag in ("h1", "h2", "h3"):
            self._h, self._hbuf = tag, []

    def handle_endtag(self, tag):
        if tag == "script" and self._script is not None:
            self.scripts.append((self._script, "".join(self._buf)))
            self._script = None
        if tag in ("svg", "style", "script"):
            self._skip -= 1
        if tag == self._h:
            self.h.append((tag, " ".join("".join(self._hbuf).split())))
            self._h = None

    def handle_data(self, data):
        if self._script is not None:
            self._buf.append(data)
        if not self._skip:
            self.text.append(data)
            if self._h:
                self._hbuf.append(data)

    def visible(self) -> str:
        return " ".join(" ".join(self.text).split())

    def meta(self, key: str) -> str | None:
        for tag, a in self.tags:
            if tag == "meta" and (a.get("name") == key or a.get("property") == key):
                return a.get("content")
        return None


def parse(path: Path) -> Page:
    p = Page()
    p.feed(path.read_text())
    return p


def graph(page: Page) -> list[dict]:
    blobs = [json.loads(body) for a, body in page.scripts if a.get("type") == "application/ld+json"]
    assert len(blobs) == 1, "one JSON-LD block per page"
    return blobs[0]["@graph"]


def node(g: list[dict], kind: str) -> dict:
    found = [n for n in g if n.get("@type") == kind]
    assert found, f"no {kind} node"
    return found[0]


class Site(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.tmp = Path(tempfile.mkdtemp())
        cls.out = cls.tmp / "site"
        build.build(cls.out)
        cls.pages = {p: parse(cls.out / p) for p in PAGES}

    @classmethod
    def tearDownClass(cls) -> None:
        shutil.rmtree(cls.tmp)

    # --- files -----------------------------------------------------------------------------------

    def test_files_exist(self):
        for name in [*PAGES, "site.js", "og.png", "ry-ops.png", "favicon.svg", "llms.txt", "llms-full.txt", "reference.json",
                     "sitemap.xml", "robots.txt", "site.webmanifest", ".nojekyll"]:  # fmt: skip
            self.assertTrue((self.out / name).exists(), name)
        for font in (HERE / "fonts").glob("*.woff2"):
            self.assertTrue((self.out / "fonts" / font.name).exists(), font.name)

    def test_og_png(self):
        data = (self.out / "og.png").read_bytes()
        self.assertEqual(data[:8], b"\x89PNG\r\n\x1a\n")
        w, h = int.from_bytes(data[16:20], "big"), int.from_bytes(data[20:24], "big")
        self.assertEqual((w, h), (1200, 630))

    def test_og_stamp_is_current(self):
        stamp = json.loads((HERE / "og.json").read_text())
        self.assertEqual(stamp, build.og_stamp(), "the counts on og.png changed: run python3 site/build.py --og")

    def test_official_logo(self):
        # The official mark from fabric-forge/blog (public/logo-black.svg and logo.png), unchanged.
        self.assertTrue(hashlib.md5((HERE / "ry-ops.svg").read_bytes()).hexdigest().startswith("786be7da"))
        self.assertTrue(hashlib.md5((HERE / "ry-ops.png").read_bytes()).hexdigest().startswith("a91d77a7"))
        self.assertEqual((self.out / "favicon.svg").read_bytes(), (HERE / "ry-ops.svg").read_bytes())
        self.assertIn(art.RYOPS_PATH, (self.out / "index.html").read_text(), "the header shows the ry-ops mark")

    def test_reproducible(self):
        again = self.tmp / "again"
        build.build(again)
        for f in sorted(p for p in self.out.rglob("*") if p.is_file()):
            self.assertEqual(f.read_bytes(), (again / f.relative_to(self.out)).read_bytes(), str(f.relative_to(self.out)))

    # --- head, SEO and security ------------------------------------------------------------------

    def test_head(self):
        for name, page in self.pages.items():
            with self.subTest(name):
                desc = page.meta("description")
                self.assertTrue(desc and 50 <= len(desc) <= 160, f"description length {len(desc or '')}")
                for key in ("og:title", "og:description", "og:image", "og:url", "og:image:alt", "twitter:card", "twitter:image"):
                    self.assertTrue(page.meta(key), key)
                self.assertEqual(page.meta("og:image"), build.SITE + "og.png")
                links = {a.get("rel"): a.get("href") for t, a in page.tags if t == "link"}
                self.assertIn("canonical", links)
                self.assertIn("manifest", links)
                self.assertIn("icon", links)
                self.assertEqual(links.get("author"), "https://ry-ops.dev")
                self.assertEqual((self.out / name).read_text().split("</head>")[0].count("<title>"), 1)
                self.assertEqual(sum(1 for t, _ in page.h if t == "h1"), 1, "one h1")
        self.assertEqual(self.pages["404.html"].meta("robots"), "noindex")

    def test_csp(self):
        js_hash = "sha256-" + base64.b64encode(hashlib.sha256(build.THEME_JS.encode()).digest()).decode()
        for name, page in self.pages.items():
            with self.subTest(name):
                csp = page.meta("Content-Security-Policy") or next(
                    a["content"] for t, a in page.tags if t == "meta" and a.get("http-equiv") == "Content-Security-Policy"
                )
                self.assertIn(f"'{js_hash}'", csp)
                self.assertIn("connect-src https://api.github.com", csp)
                self.assertIn("object-src 'none'", csp)
                inline = [body for a, body in page.scripts if "src" not in a and a.get("type") != "application/ld+json"]
                self.assertEqual(inline, [build.THEME_JS], "exactly one inline script, the one the CSP hash allows")

    def test_no_third_party_requests(self):
        for name, page in self.pages.items():
            for tag, a in page.tags:
                src = a.get("src") or (a.get("href") if tag == "link" and a.get("rel") in ("stylesheet", "preload", "icon", "manifest") else None)
                if src:
                    self.assertFalse(src.startswith(("http://", "https://", "//")), f"{name}: {tag} loads {src}")
        js = (HERE / "site.js").read_text()
        self.assertEqual(set(re.findall(r"https://[\w.-]+", js)), {"https://api.github.com"})

    def test_links_resolve(self):
        for name, page in self.pages.items():
            base = (self.out / name).parent
            for tag, a in page.tags:
                href = a.get("href") if tag == "a" else None
                if not href or href.startswith(("http://", "https://", "mailto:")):
                    continue
                path, _, frag = href.partition("#")
                if name == "404.html":
                    self.assertTrue(path.startswith("/afm-studio/") or not path, f"404 links must be absolute: {href}")
                    continue
                target = (base / path).resolve() if path else (self.out / name)
                if target.is_dir():
                    target = target / "index.html"
                self.assertTrue(target.exists(), f"{name}: {href}")
                if frag:
                    ids = parse(target).ids if target != self.out / name else page.ids
                    self.assertIn(frag, ids, f"{name}: {href}")

    def test_page_weight(self):
        self.assertLess((self.out / "index.html").stat().st_size, 400_000)
        self.assertLess((self.out / "reference/index.html").stat().st_size, 250_000)
        self.assertLess((self.out / "404.html").stat().st_size, 80_000)
        self.assertLess(sum(f.stat().st_size for f in (self.out / "fonts").glob("*.woff2")), 200_000)

    def test_crawler_files(self):
        robots = (self.out / "robots.txt").read_text()
        self.assertIn(f"Sitemap: {build.SITE}sitemap.xml", robots)
        sitemap = (self.out / "sitemap.xml").read_text()
        for url in (build.SITE, build.SITE + "reference/"):
            self.assertIn(f"<loc>{url}</loc>", sitemap)
        self.assertIn(f"<lastmod>{build.last_commit()}</lastmod>", sitemap)
        manifest = json.loads((self.out / "site.webmanifest").read_text())
        self.assertEqual(manifest["name"], "AFM Studio")
        llms = (self.out / "llms.txt").read_text()
        self.assertTrue(llms.startswith("# AFM Studio\n\n> "))
        self.assertIn("https://ry-ops.dev", llms)
        full = (self.out / "llms-full.txt").read_text()
        for r in build.RECIPES:
            self.assertIn(f"- {r['id']}: ", full)
        ref = json.loads((self.out / "reference.json").read_text())
        self.assertEqual(ref["version"], build.version())

    # --- structured data -------------------------------------------------------------------------

    def test_landing_structured_data(self):
        g = graph(self.pages["index.html"])
        org = node(g, "Organization")
        self.assertEqual(org["url"], "https://ry-ops.dev")
        app = node(g, "SoftwareApplication")
        self.assertEqual(app["operatingSystem"], "macOS 27.1 or later")
        self.assertEqual(app["softwareVersion"], build.version())
        self.assertEqual(app["offers"]["price"], "0")
        self.assertEqual(app["publisher"], {"@id": org["@id"]})
        self.assertNotIn("App Store", json.dumps(app), "AFM Studio isn't on the App Store")
        page = node(g, "WebPage")
        self.assertEqual(page["dateModified"], build.last_commit())
        for sel in page["speakable"]["cssSelector"]:
            self.assertTrue(sel.startswith(("#", ".")))
        self.assertTrue(page["mentions"])
        src = node(g, "SoftwareSourceCode")
        self.assertEqual(src["codeRepository"], build.REPO)

    def test_faq_matches_page_and_readme(self):
        g = graph(self.pages["index.html"])
        faq = node(g, "FAQPage")["mainEntity"]
        self.assertEqual(len(faq), len(build.FAQ))
        h3 = [h for t, h in self.pages["index.html"].h if t == "h3"]
        flat = build.plain(README)
        for (q, parts), item in zip(build.FAQ, faq):
            self.assertIn(build.plain(q), h3, "each FAQ question is an h3 on the page")
            self.assertEqual(item["name"], build.plain(q))
            for part in parts:
                p = build.plain(part)
                self.assertTrue(p in flat or (p[0].lower() + p[1:]) in flat, f"not the README's words: {p!r}")

    def test_howto(self):
        g = graph(self.pages["index.html"])
        how = node(g, "HowTo")
        ids = self.pages["index.html"].ids
        self.assertEqual(len(how["step"]), 4)
        for i, step in enumerate(how["step"], 1):
            self.assertEqual(step["position"], i)
            self.assertEqual(step["url"], f"{build.SITE}#step-{i}")
            self.assertIn(f"step-{i}", ids)

    def test_reference_structured_data(self):
        g = graph(self.pages["reference/index.html"])
        page = node(g, "CollectionPage")
        items = page["mainEntity"]["itemListElement"]
        rows = build.ref_rows(README)
        self.assertEqual(len(items), len(rows))
        ids = self.pages["reference/index.html"].ids
        for item in items:
            self.assertIn(item["url"].split("#")[1], ids)

    # --- the words come from the repository ------------------------------------------------------

    def test_counts_match_sources(self):
        src = (ROOT / "Sources/AFMKit/BuiltinRecipes.swift").read_text()
        self.assertEqual(len(build.RECIPES), src.count("Recipe(id: "))
        tools = (ROOT / "Sources/AFMServer/MCPTools.swift").read_text()
        self.assertEqual(len(build.MCP), len(set(re.findall(r'def\("(afm_\w+)"', tools))))
        inside = dict((build.plain(a), build.plain(b)) for a, b in build.table(build.section(README, "What's inside"))[1:])
        self.assertIn(f"{len(build.RECIPES)} recipes", " ".join(inside.values()), "the README counts the recipes too")
        self.assertIn(f"{len(build.MCP)} tools", " ".join(inside.values()), "the README counts the MCP tools too")
        mcp_table = " ".join(" ".join(r) for r in build.table(build.section(README, "Claude integration"))[1:])
        for t in build.MCP:
            self.assertIn(t["name"], mcp_table, "every MCP tool is in the README's table")
        visible = self.pages["index.html"].visible()
        for r in build.RECIPES:
            self.assertIn(f"afm run {r['id']}", visible)

    def test_numbers_come_from_runs(self):
        ttft, speed = art.bench_numbers()
        self.assertAlmostEqual(ttft, 0.49, places=2)
        self.assertGreater(speed, 30)
        visible = self.pages["index.html"].visible()
        self.assertIn(f"{speed:.1f}", visible)
        self.assertIn(art.PROSE_STATS, visible)
        model = dict(build.bullets(build.section(README, "Know the model")))
        self.assertIn("4,096 tokens", model["Context"])
        self.assertIn("roughly 40 tokens a second on an M1", model["Speed"])

    def test_cli_and_api_from_sources(self):
        main = (ROOT / "Sources/afm/main.swift").read_text()
        for c in build.CLI:
            self.assertIn(c["command"], main)
        server = (ROOT / "Sources/AFMServer/OpenAIServer.swift").read_text()
        for m in build.MODELS:
            self.assertIn(f"`{m}`", README, "the README names every model the server offers")
        self.assertEqual(len(build.MODELS), 3)
        for r in build.ROUTES:
            path = r["path"].replace("{id}", "")
            self.assertIn(path.rstrip("/") or "/", server)

    def test_switchboard_matches_readme(self):
        rows = build.table(build.section(README, "Security and privacy"))[1:]
        html_ = (self.out / "index.html").read_text()
        buttons = re.findall(r'<button type="button" aria-pressed="false" data-f="(\d+)" data-h="(\d+)" data-host="([^"]+)">', html_)
        self.assertEqual(len(buttons), len(rows))
        for (f, h, host), row in zip(buttons, rows):
            self.assertTrue(build.plain(row[1]).startswith(host.replace("&#x27;", "'")), (host, row[1]))
            self.assertIn(f'data-f="{f}"', html_.split('class="art wide switchboard"')[1])
            self.assertIn(f'data-h="{h}"', html_.split('class="art wide switchboard"')[1])

    def test_no_model_name(self):
        """The site describes the on-device model only; it doesn't repeat which Claude model the README defaults to."""
        for f in sorted(p for p in self.out.rglob("*") if p.suffix in (".html", ".txt", ".json")):
            self.assertNotRegex(f.read_text(), r"(?i)claude-opus|claude-sonnet|\bOpus \d", str(f))

    # --- copy ------------------------------------------------------------------------------------

    def test_first_person(self):
        """ry-ops writes as "I", never "we" or "our"."""
        for name, page in self.pages.items():
            for m in re.finditer(r"\b(we|our|ours|us)\b", page.visible(), re.I):
                self.fail(f"{name}: {page.visible()[max(0, m.start() - 40):m.end() + 40]!r}")
        for f in ("llms.txt", "llms-full.txt"):
            self.assertNotRegex((self.out / f).read_text(), r"\b[Ww]e\b|\b[Oo]ur\b")

    def test_no_placeholders(self):
        for f in sorted(p for p in self.out.rglob("*") if p.suffix in (".html", ".txt", ".json")):
            text = f.read_text()
            self.assertNotRegex(text, r"TODO|FIXME|lorem|ipsum|\*\*\w", str(f))
            if f.suffix == ".html":
                self.assertNotIn("](", parse(f).visible(), f"{f}: unrendered Markdown link")

    def test_markdown_rendered(self):
        visible = self.pages["index.html"].visible()
        self.assertNotIn("`", visible.replace("⌃`", "").replace("⌃⇧`", ""))
        self.assertNotIn("**", visible)

    # --- ry-ops standing items -------------------------------------------------------------------

    def test_stars_and_share(self):
        for name in ("index.html", "reference/index.html"):
            html_ = (self.out / name).read_text()
            self.assertIn(f'data-stars="{build.SLUG}"', html_)
            self.assertIn('href="https://github.com/ry-ops/afm-studio"', html_)
            for host in ("x.com/intent", "linkedin.com/sharing", "bsky.app/intent", "news.ycombinator.com/submitlink", "reddit.com/submit"):
                self.assertIn(host, html_, f"{name}: share link {host}")
            self.assertIn('class="copylink"', html_)
            self.assertIn('class="native"', html_)
            self.assertIn('href="https://ry-ops.dev"', html_)
        js = (HERE / "site.js").read_text()
        self.assertIn("api.github.com/repos/", js)
        self.assertIn("stargazers_count", js)

    def test_accessibility(self):
        for name, page in self.pages.items():
            html_ = (self.out / name).read_text()
            self.assertIn('<html lang="en">', html_)
            self.assertIn('class="skip"', html_) if name != "404.html" else None
            for tag, a in page.tags:
                if tag == "img":
                    self.assertIn("alt", a)
                if tag == "button":
                    self.assertEqual(a.get("type"), "button", f"{name}: {a}")
        svgs = re.findall(r'<svg class="art (?:wide|narrow)[^>]*>', (self.out / "index.html").read_text())
        self.assertTrue(svgs)
        for svg in svgs:
            self.assertIn('role="img"', svg)
            self.assertIn("aria-labelledby", svg)

    # --- the art ---------------------------------------------------------------------------------

    def test_art_classes_are_styled(self):
        css = (HERE / "style.css").read_text()
        styled = set(re.findall(r"\.([a-z][\w-]*)", css))
        used = set()
        for name in ("index.html",):
            for svg in re.findall(r"<svg.*?</svg>", (self.out / name).read_text(), re.S):
                for cls in re.findall(r'class="([^"]+)"', svg):
                    used.update(cls.split())
        used = {c for c in used if not re.match(r"^[a-z]{2}\d+$", c)}  # timeline classes (su3, pj12) are generated
        self.assertEqual(sorted(used - styled - {"wide", "narrow", "switchboard", "art"}), [])

    def test_motion_is_optional(self):
        keyframes = art.css()
        self.assertTrue(keyframes.startswith("@media (prefers-reduced-motion:no-preference)"))
        css = (HERE / "style.css").read_text()
        self.assertIn("prefers-reduced-motion", css)
        self.assertIn("html.still", css)
        self.assertIn('class="motion"', (self.out / "index.html").read_text())

    def test_every_band_has_phone_art(self):
        html_ = (self.out / "index.html").read_text()
        wide = len(re.findall(r'<svg class="art wide', html_))
        narrow = len(re.findall(r'<svg class="art narrow', html_))
        self.assertEqual(wide, narrow)
        self.assertGreaterEqual(wide, 8)

    def test_still_render_vars(self):
        """The still renders (og.png, previews) need every colour the diagrams use."""
        block = (HERE / "style.css").read_text().split("/* art:start */")[1].split("/* art:end */")[0]
        for var in set(re.findall(r"var\(--([\w-]+)\)", block)):
            self.assertIn("--" + var, art.LIGHT, var)


    def test_footer_about_is_plain(self):
        """The footer's about text names Ryan and reads for people who don't write code."""
        about = (self.out / "index.html").read_text().split('<div class="me">', 1)[1].split("</div>", 1)[0]
        text = html.unescape(re.sub(r"<[^>]+>", "", about))
        self.assertIn("Hi, I'm Ryan", text)
        self.assertIn("ry-ops.dev", text)
        self.assertIn("free for anyone to use under the MIT license", text)
        for word in ("push", "main", "drift", "repository", "repo", "README", "firmware", "commit", "deploy", "in the open", "registry", "fork"):
            self.assertNotRegex(text, rf"\b{re.escape(word)}\b", f"footer about uses jargon: {word!r}")

class Workflow(unittest.TestCase):
    def test_pages_workflow(self):
        wf = (ROOT / ".github/workflows/pages.yml").read_text()
        self.assertIn("python3 -m unittest discover -s site -p 'test_*.py'", wf)
        self.assertIn("python3 site/build.py _site", wf)
        self.assertIn("actions/deploy-pages@", wf)
        for uses in re.findall(r"uses: (\S+)", wf):
            self.assertRegex(uses, r"@[0-9a-f]{40}$", f"pin {uses} to a commit")
        self.assertIn("github.event_name == 'push'", wf)


if __name__ == "__main__":
    unittest.main()
