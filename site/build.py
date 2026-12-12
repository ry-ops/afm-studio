"""Build the GitHub Pages site: python3 site/build.py [OUTDIR] (default: _site).

Two pages and the files search and answer engines read:

- index.html: the landing page. Its words come from README.md, its counts from the Swift sources
  (the built-in recipes, the MCP tool list, the CLI's help text, the API's routes) and its numbers
  from scripts/make-visuals.py, which holds what real afm runs printed. The site can't drift from
  the repository: a renamed README section or a changed number fails the build or the tests.
- reference/index.html: every recipe, MCP tool, integration tool, CLI command, API route and
  environment variable, searchable, generated from the same sources.
- JSON-LD (one @graph per page), llms.txt, llms-full.txt, reference.json, sitemap.xml, robots.txt,
  site.webmanifest, 404.html, the ry-ops mark as favicon and the social card (site/og.png).

python3 site/build.py --og redraws site/og.png from site/art.py and stamps site/og.json with the
counts on it; site/test_site.py fails when the stamp is out of date. It uses rsvg-convert when it is
installed and the librsvg library through ctypes when it isn't. python3 site/build.py --previews DIR
writes a still PNG of every diagram, for reviewing the art without a browser.
The .github/workflows/pages.yml workflow runs the tests and the build and deploys the result.
site/PLAYBOOK.md says how the site is put together and what each new ry-ops site must match.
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
from pathlib import Path
from urllib.parse import quote

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path.insert(0, str(HERE))

import art  # noqa: E402

SITE = "https://ry-ops.github.io/afm-studio/"
REPO = "https://github.com/ry-ops/afm-studio"
BLOB = REPO + "/blob/main/"
RAW = "https://raw.githubusercontent.com/ry-ops/afm-studio/main/"
NAME = "AFM Studio"
SLUG = "ry-ops/afm-studio"
BRAND = "ry-ops"
BRAND_URL = "https://ry-ops.dev"
TITLE = "AFM Studio: Apple's on-device model in an app, a CLI, Claude and a local API"
SIBLINGS = [
    ("proxmox-mcp-server", "https://ry-ops.github.io/proxmox-mcp-server/"),
    ("k3s-mcp-server", "https://ry-ops.github.io/k3s-mcp-server/"),
    ("unifi-mcp-server", "https://ry-ops.github.io/unifi-mcp-server/"),
    ("fortigate-mcp-server", "https://ry-ops.github.io/fortigate-mcp-server/"),
]
STAR = (
    '<svg viewBox="0 0 24 24" aria-hidden="true" focusable="false">'
    '<path d="M12 3.5l2.6 5.3 5.9.9-4.3 4.1 1 5.8L12 16.9l-5.2 2.7 1-5.8L3.5 9.7l5.9-.9z"/></svg>'
)

# README anchors that have a home on this page; any other #anchor links to the README.
ANCHORS = {
    "security-and-privacy": "privacy", "the-terminal": "app", "faq": "faq", "install": "install",
    "requirements": "install", "the-cli": "cli", "openai-compatible-api": "api", "know-the-model": "model",
    "integrations": "integrations", "mcp-server": "claude", "claude-integration": "claude",
}  # fmt: skip


def version() -> str:
    m = re.search(r'string = "([^"]+)"', (ROOT / "Sources/AFMKit/Version.swift").read_text())
    assert m, "Version.swift lost its version string"
    return m.group(1)


def last_commit() -> str:
    """The date of the last commit, so a rebuild of the same commit gives the same bytes."""
    try:
        out = subprocess.run(
            ["git", "-C", str(ROOT), "log", "-1", "--format=%cs"], capture_output=True, text=True, check=True
        ).stdout.strip()
        if re.fullmatch(r"\d{4}-\d\d-\d\d", out):
            return out
    except (OSError, subprocess.CalledProcessError):
        pass
    return "2026-12-08"


# --- README sections ---------------------------------------------------------------------------


def section(readme: str, heading: str) -> str:
    """The body of the ## section whose heading contains heading, up to the next ## heading."""
    m = re.search(rf"^## [^\n]*{re.escape(heading)}[^\n]*\n(.*?)(?=^## |\Z)", readme, re.M | re.S)
    assert m, f"README has no section {heading!r}"
    return m.group(1)


def subsection(readme: str, heading: str, level: str = "###") -> str:
    """The body of the ### (or ####) section whose heading contains heading, up to the next heading."""
    m = re.search(rf"^{level} [^\n]*{re.escape(heading)}[^\n]*\n(.*?)(?=^#{{2,4}} |\Z)", readme, re.M | re.S)
    assert m, f"README has no subsection {heading!r}"
    return m.group(1)


def table(md: str) -> list[list[str]]:
    """The rows of the first Markdown table in md, header row first, separator dropped."""
    rows: list[list[str]] = []
    for line in md.splitlines():
        if not line.startswith("|"):
            if rows:
                break
            continue
        cells = [c.strip() for c in re.split(r"(?<!\\)\|", line.strip())[1:-1]]
        if not all(re.fullmatch(r":?-+:?", c) for c in cells):
            rows.append([c.replace("\\|", "|") for c in cells])
    assert len(rows) > 1, "no table found"
    return rows


PUNCT: dict[str, str] = {}  # each bullet title's own punctuation in the README, "." or ":"


def bullets(md: str) -> list[tuple[str, str]]:
    """Top-level '- **Title.** text' or '- **Title:** text' bullets, as (title, text)."""
    out = []
    for m in re.finditer(r"^- \*\*(.+?)([.:])\*\*\s*(.+)$", md, re.M):
        PUNCT[m.group(1)] = m.group(2)
        out.append((m.group(1), m.group(3)))
    assert out, "no bullets found"
    return out


def note(title: str, text: str, depth: int = 0) -> str:
    """A bullet as the README writes it: the bold title with its own punctuation, then the text."""
    return f"<strong>{inline(title, depth)}{PUNCT.get(title, '.')}</strong> {inline(text, depth)}"


def cap(s: str) -> str:
    return s[:1].upper() + s[1:]


def items(md: str) -> list[str]:
    out = re.findall(r"^- (.+)$", md, re.M)
    assert out, "no list found"
    return out


def fences(md: str) -> list[str]:
    return re.findall(r"^```[a-z]*\n(.*?)^```", md, re.M | re.S)


def para(md: str, start: str) -> str:
    """The paragraph of md that starts with start."""
    m = re.search(rf"^{re.escape(start)}.*$", md, re.M)
    assert m, f"README lost the paragraph starting {start!r}"
    return m.group(0)


def sentences(md: str, first: str, last: str) -> str:
    """The run of text in md from first up to and including last."""
    i = md.index(first)
    j = md.index(last, i) + len(last)
    return md[i:j]


def opener(readme: str) -> tuple[str, str]:
    """The README's bold opening sentence and the rest of its paragraph."""
    m = re.search(r"^\*\*(.+?)\*\* (.+)$", readme, re.M)
    assert m, "README lost its opening sentence"
    return m.group(1), m.group(2)


# --- Markdown: the parts the README uses ---------------------------------------------------------

ITALIC = r"(?<![*\w])\*(?![\s*])(.+?)(?<![\s*])\*(?![*\w])"


def _link(url: str, depth: int = 0) -> str:
    if url.startswith(("http://", "https://")):
        return url
    if url.startswith("#"):
        home = ANCHORS.get(url[1:])
        return "../" * depth + "#" + home if home else REPO + url
    if url.endswith("/") or "." not in url.rsplit("/", 1)[-1]:
        return REPO + "/tree/main/" + url.rstrip("/")
    return BLOB + url


def inline(md: str, depth: int = 0) -> str:
    """Inline Markdown to HTML: code spans, bold, italics and links. Everything else is escaped."""
    codes: list[str] = []

    def stash(m: re.Match) -> str:
        codes.append(f"<code>{html.escape(m.group(1))}</code>")
        return f"\x00{len(codes) - 1}\x00"

    s = re.sub(r"`([^`]+)`", stash, md)
    s = html.escape(s, quote=False)
    s = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", s)
    s = re.sub(ITALIC, r"<em>\1</em>", s)
    s = re.sub(
        r"\[([^\]]+)\]\(([^)\s]+)\)",
        lambda m: f'<a href="{html.escape(_link(html.unescape(m.group(2)), depth))}">{m.group(1)}</a>',
        s,
    )
    return re.sub(r"\x00(\d+)\x00", lambda m: codes[int(m.group(1))], s)


def plain(md: str) -> str:
    """Markdown to plain text, for JSON-LD, llms.txt and meta tags."""
    s = re.sub(r"!\[[^\]]*\]\([^)]+\)", "", md)
    s = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", s)
    s = s.replace("**", "").replace("`", "")
    s = re.sub(ITALIC, r"\1", s)
    return re.sub(r"\s+", " ", s).strip()


def pre(code: str, lang: str = "bash") -> str:
    return f'<pre><code class="language-{lang}">{html.escape(code.rstrip())}</code></pre>'


# --- Data from the Swift sources -----------------------------------------------------------------

STR = r'"((?:[^"\\]|\\.)*)"'


def _unq(s: str) -> str:
    return s.replace('\\"', '"').replace("\\n", "\n").replace("\\\\", "\\")


def recipes() -> list[dict]:
    """The built-in recipes, as Sources/AFMKit/BuiltinRecipes.swift defines them."""
    src = (ROOT / "Sources/AFMKit/BuiltinRecipes.swift").read_text()
    out = []
    for chunk in src.split("Recipe(id: ")[1:]:
        get = lambda key: _unq(re.search(rf"\b{key}: {STR}", chunk).group(1))  # noqa: E731
        rid = _unq(re.match(STR, chunk).group(1))
        params = []
        for p in re.finditer(rf"RecipeParam\(key: {STR}, label: {STR}, defaultValue: {STR}(?:,\s*choices: \[(.*?)\])?", chunk, re.S):
            choices = [_unq(c) for c in re.findall(STR, p.group(4) or "")]
            params.append({"key": _unq(p.group(1)), "label": _unq(p.group(2)), "default": _unq(p.group(3)), "choices": choices})
        long = re.search(r"\blong: \.(\w+)", chunk)
        out.append(
            {
                "id": rid,
                "title": get("title"),
                "summary": get("summary"),
                "category": get("category"),
                "params": params,
                "long_input": long.group(1) if long else "",
                "json": "schema:" in chunk,
            }
        )
    assert len({r["id"] for r in out}) == len(out), "duplicate recipe ids"
    return out


LONG = {
    "reduce": "runs each part, then combines the results",
    "concatenate": "runs each part and joins them in order",
    "merge": "runs each part and merges the JSON",
    "reject": "refuses input longer than the context",
    "tail": "reads the end, where errors usually are",
}


def mcp_tools() -> list[dict]:
    """The afm MCP server's own tools, as Sources/AFMServer/MCPTools.swift defines them."""
    src = (ROOT / "Sources/AFMServer/MCPTools.swift").read_text()
    body = src[src.index("return [", src.index("def(\"afm_status\"") - 400) :]
    parts = re.split(r'(?=\bdef\("afm_)', body)[1:]
    out = []
    for chunk in parts:
        m = re.match(rf'def\({STR}, {STR}, {STR}', chunk)
        req = re.search(r"required: \[([^\]]*)\]", chunk)
        out.append(
            {
                "name": m.group(1),
                "title": _unq(m.group(2)),
                "description": _unq(m.group(3)),
                "required": re.findall(STR, req.group(1)) if req else [],
                "text_or_path": "withText: true" in chunk,
            }
        )
    return out


def cli_commands() -> list[dict]:
    """The commands in afm --help (Sources/afm/main.swift)."""
    src = (ROOT / "Sources/afm/main.swift").read_text()
    usage = src.split('bold("USAGE"))')[1].split("\n\n")[0]
    out = []
    for line in usage.strip("\n").splitlines():
        m = re.match(r"^  (afm.*?)(?:\s{2,}(\S.*))?$", line)
        if not m:
            continue
        cmd, desc = m.group(1).strip(), (m.group(2) or "").strip()
        if not desc and "] " in cmd and not cmd.endswith("]"):
            # The help text pads one long command with a single space.
            cmd, desc = cmd.split("] ", 1)
            cmd += "]"
        out.append({"command": cmd, "description": desc or CLI_EXTRA[cmd]})
    return out


# The one usage line in afm --help that carries no description of its own.
CLI_EXTRA = {"afm sessions [show|rm|export ID]": "Saved chats: list them, or show, remove or export one"}


def api_routes() -> list[dict]:
    """The routes afm serve answers (Sources/AFMServer/OpenAIServer.swift)."""
    src = (ROOT / "Sources/AFMServer/OpenAIServer.swift").read_text()
    found = re.findall(r'\("(GET|POST)", "(/[^"]*)"\)', src)
    if 'hasPrefix("/afm/recipes/")' in src:
        found.append(("POST", "/afm/recipes/{id}"))
    out = []
    for method, path in found:
        out.append({"method": method, "path": path, "description": API_TEXT[path]})
    return out


API_TEXT = {
    "/": "Model status: whether it's available, its context size and the AFM Studio version",
    "/health": "The same status. It never needs the --token secret",
    "/v1/models": "The three models",
    "/v1/chat/completions": "Chat completions, with stream, temperature, top_p, seed, max_tokens and response_format",
    "/v1/tokens": "Count tokens in text with the on-device tokenizer",
    "/afm/tokens": "The same token count",
    "/afm/recipes": "Every recipe, built-in and your own",
    "/afm/recipes/{id}": "Run a recipe on input, with params",
}


def api_models() -> list[str]:
    src = (ROOT / "Sources/AFMServer/OpenAIServer.swift").read_text()
    m = re.search(r"static let models = \[(.*?)\]", src)
    return re.findall(STR, m.group(1))


RECIPES = recipes()
MCP = mcp_tools()
CLI = cli_commands()
ROUTES = api_routes()
MODELS = api_models()
CATS = list(dict.fromkeys(r["category"] for r in RECIPES))
TTFT, SPEED = art.bench_numbers()


def integration_tools(readme: str) -> list[dict]:
    """Tools for Claude from the integrations, from the README's GitHub table and Jev section."""
    out = []
    for feat, cli, tool in table(subsection(readme, "GitHub"))[1:]:
        out.append({"name": tool.strip("`"), "integration": "GitHub", "description": feat, "cli": cli.strip("`")})
    jev = subsection(readme, "Jev")
    m = re.search(r"\*\*Claude\*\* gets one tool, `(afm_jev_decide)`", jev)
    assert m, "README lost the Jev tool for Claude"
    out.append({"name": m.group(1), "integration": "Jev", "description": "Yes/no, multiple-choice and scale decisions with probabilities", "cli": "afm jev ask"})
    return out


def gh_recipes(readme: str) -> list[dict]:
    rows = table(subsection(readme, "GitHub recipes", "####"))[1:]
    return [{"id": a.strip("`"), "reads": b, "example": c.strip("`")} for a, b, c in rows]


def env_vars(readme: str) -> list[dict]:
    return [{"name": a, "description": b} for a, b in table(section(readme, "Environment variables"))[1:]]


# --- Shared page parts --------------------------------------------------------------------------

FONT = "fonts/schibsted-grotesk-latin-wght-normal.woff2"
ORG_ID = SITE + "#ry-ops"
ORG = {
    "@type": "Organization", "@id": ORG_ID, "name": BRAND, "url": BRAND_URL,
    "logo": {"@type": "ImageObject", "url": SITE + "ry-ops.png", "width": 512, "height": 512},
    "sameAs": ["https://github.com/ry-ops"],
}  # fmt: skip

# The one inline script: it applies a saved theme and motion choice before the first paint. The
# Content-Security-Policy allows exactly this script by its hash and nothing else inline.
THEME_JS = (
    'try{var t=localStorage.getItem("theme");if(t)document.documentElement.dataset.theme=t;'
    'if(localStorage.getItem("motion")==="off")document.documentElement.classList.add("still")}catch(e){}'
    'document.documentElement.classList.add("js")'
)


def csp() -> str:
    digest = base64.b64encode(hashlib.sha256(THEME_JS.encode()).digest()).decode()
    return (
        f"default-src 'self'; script-src 'self' 'sha256-{digest}'; style-src 'self' 'unsafe-inline'; "
        "img-src 'self' data:; font-src 'self'; connect-src https://api.github.com; object-src 'none'; "
        "base-uri 'self'; form-action 'none'"
    )


def page_css() -> str:
    """style.css plus the diagrams' keyframes. Call after the art is drawn."""
    return (HERE / "style.css").read_text() + art.css()


def ld_script(graph: list[dict]) -> str:
    blob = json.dumps({"@context": "https://schema.org", "@graph": graph}, ensure_ascii=False)
    return '<script type="application/ld+json">' + blob.replace("</", "<\\/") + "</script>"


def head(*, title: str, desc: str, url: str, depth: int, graph: list[dict], og_alt: str, css: str, robots: str = "") -> str:
    up = "../" * depth
    css = css.replace("url(fonts/", f"url({up}fonts/")
    robots = robots or "index, follow, max-image-preview:large, max-snippet:-1"
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="{csp()}">
<meta name="referrer" content="strict-origin-when-cross-origin">
<title>{html.escape(title)}</title>
<meta name="description" content="{html.escape(desc)}">
<link rel="canonical" href="{url}">
<meta name="robots" content="{robots}">
<meta name="author" content="{BRAND}">
<meta name="color-scheme" content="light dark">
<meta name="theme-color" media="(prefers-color-scheme: light)" content="#f2f0e9">
<meta name="theme-color" media="(prefers-color-scheme: dark)" content="#181715">
<meta property="og:type" content="website">
<meta property="og:site_name" content="{NAME} by {BRAND}">
<meta property="og:locale" content="en_US">
<meta property="og:title" content="{html.escape(title)}">
<meta property="og:description" content="{html.escape(desc)}">
<meta property="og:url" content="{url}">
<meta property="og:image" content="{SITE}og.png">
<meta property="og:image:type" content="image/png">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta property="og:image:alt" content="{html.escape(og_alt)}">
<meta property="og:logo" content="{SITE}ry-ops.png">
<meta property="article:author" content="{BRAND_URL}">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="{html.escape(title)}">
<meta name="twitter:description" content="{html.escape(desc)}">
<meta name="twitter:image" content="{SITE}og.png">
<meta name="twitter:image:alt" content="{html.escape(og_alt)}">
<link rel="icon" href="{up}favicon.svg" type="image/svg+xml">
<link rel="apple-touch-icon" href="{up}ry-ops.png">
<link rel="manifest" href="{up}site.webmanifest">
<link rel="author" href="{BRAND_URL}">
<link rel="alternate" type="text/plain" title="llms.txt" href="{up}llms.txt">
<link rel="alternate" type="application/json" title="Every recipe, tool, command and route, as JSON" href="{up}reference.json">
<link rel="preload" href="{up}{FONT}" as="font" type="font/woff2" crossorigin>
<script>{THEME_JS}</script>
{ld_script(graph)}
<style>{css}</style>
<script src="{up}site.js" defer></script>
</head>"""


def header(depth: int) -> str:
    links = [
        ("#inside", "What's inside", True),
        ("#claude", "Claude", False),
        ("#model", "The model", True),
        ("#api", "Local API", True),
        ("#privacy", "Privacy", False),
        ("reference/", "Reference", False),
        ("#install", "Install", False),
        ("#faq", "FAQ", True),
    ]
    out = []
    for href, label, opt in links:
        cur = ""
        if depth:
            href, cur = ("./", ' aria-current="page"') if href == "reference/" else ("../" + href, "")
        out.append(f'<li{" class=opt" if opt else ""}><a href="{href}"{cur}>{label}</a></li>')
    home = "../" if depth else "./"
    return f"""<body>
<a class="skip" href="#main">Skip to content</a>
<header class="top">
<div class="wrap">
<a class="by" href="{BRAND_URL}" title="ry-ops.dev">{art.ryops("mark", "ry-ops")}</a>
<span class="sep" aria-hidden="true">/</span>
<a class="brand" href="{home}">{NAME}</a>
<nav aria-label="Main"><ul>
{chr(10).join(out)}
</ul></nav>
<a class="star" href="{REPO}" title="Star {NAME} on GitHub">{STAR}<span class="w">Star</span><span class="n" data-stars="{SLUG}"></span></a>
<button class="toggle" type="button" aria-label="Dark theme" aria-pressed="false">{art.SUN}{art.MOON}</button>
</div>
</header>"""


def share(url: str, text: str) -> str:
    """Plain share-intent links: no third-party scripts, nothing loads until someone clicks."""
    u, t = quote(url, safe=""), quote(text, safe="")
    links = [
        ("X", f"https://x.com/intent/tweet?text={t}&url={u}"),
        ("LinkedIn", f"https://www.linkedin.com/sharing/share-offsite/?url={u}"),
        ("Bluesky", f"https://bsky.app/intent/compose?text={t}%20{u}"),
        ("Hacker News", f"https://news.ycombinator.com/submitlink?u={u}&t={t}"),
        ("Reddit", f"https://www.reddit.com/submit?url={u}&title={t}"),
    ]
    a = "".join(
        f'<a href="{html.escape(h)}" target="_blank" rel="noopener noreferrer">{n}<span class="sr"> (opens in a new tab)</span></a>'
        for n, h in links
    )
    return (
        f'<aside class="share" aria-label="Share this page"><span class="lbl">Share</span>{a}'
        f'<button class="copylink" type="button" data-url="{url}">Copy link</button>'
        f'<button class="native" type="button" data-url="{url}">Share…</button>'
        f'<a class="star" href="{REPO}">{STAR}Star on GitHub<span class="n" data-stars="{SLUG}"></span></a></aside>'
    )


def footer(ver: str, depth: int, url: str = SITE, text: str = TITLE) -> str:
    up = "../" * depth
    docs = [
        ("Install", up + "#install"),
        ("Claude and MCP", up + "#claude"),
        ("Local API", up + "#api"),
        ("Security and privacy", up + "#privacy"),
        ("Troubleshooting", up + "#troubleshooting"),
        ("README", REPO + "#readme"),
    ]
    project = [
        ("Releases", REPO + "/releases"),
        ("Roadmap", BLOB + "ROADMAP.md"),
        ("Security policy", BLOB + "SECURITY.md"),
        ("License", BLOB + "LICENSE"),
        *SIBLINGS[:2],
    ]
    machine = [
        ("Reference", up + "reference/" if depth == 0 else "./"),
        ("llms.txt", up + "llms.txt"),
        ("llms-full.txt", up + "llms-full.txt"),
        ("reference.json", up + "reference.json"),
        ("sitemap.xml", up + "sitemap.xml"),
    ]

    def col(title: str, links: list[tuple[str, str]]) -> str:
        lis = "".join(f'<li><a href="{h}">{t}</a></li>' for t, h in links)
        return f"<div><h2>{title}</h2><ul>{lis}</ul></div>"

    return f"""<footer>
<div class="wrap">
{share(url, text)}
<div class="cols">
<div class="me">
<a class="by big" href="{BRAND_URL}">{art.ryops("mark")}<span>ry-ops</span></a>
<p>Hi, I'm Ryan, and ry-ops is the name I make things under. I build small tools for the computers and gadgets I use and share them openly, so anyone can see how they work. {NAME} lets you use the AI model that Apple builds into the Mac, in its own app, in the Terminal or from Claude, and the model itself runs right on your Mac. Apple makes the model, but it doesn't make {NAME}. You'll find more of my work at <a href="{BRAND_URL}">ry-ops.dev</a>.</p>
<p>This page rebuilds itself from {NAME}'s own instructions and code every time I make a change, so it always matches the latest version. You're looking at version {ver}. It's free for anyone to use under the MIT license.</p>
</div>
{col("Docs", docs)}
{col("Project", project)}
{col("For machines", machine)}
</div>
<p class="legal"><a href="{BRAND_URL}">ry-ops.dev</a> · <a href="{REPO}">Source on GitHub</a> · Apple, Apple Intelligence, macOS, Xcode and Keychain are trademarks of Apple Inc. Claude is a trademark of Anthropic, PBC. This project is independent and not affiliated with or endorsed by Apple or Anthropic.</p>
</div>
</footer>
</body>
</html>
"""


def site_nodes(desc: str) -> list[dict]:
    return [
        {"@type": "WebSite", "@id": SITE + "#website", "url": SITE, "name": NAME, "description": desc, "inLanguage": "en", "publisher": {"@id": ORG_ID}},
        ORG,
    ]  # fmt: skip


def fig(wide: str, narrow: str, cap: str = "", cls: str = "fig") -> str:
    c = f"<figcaption>{cap}</figcaption>" if cap else ""
    return f'<figure class="{cls}">{wide}{narrow}{c}</figure>'


def stack_table(rows: list[list[str]], caption: str = "", cls: str = "tbl stack", depth: int = 0) -> str:
    head_, body = rows[0], rows[1:]
    th = "".join(f'<th scope="col">{inline(h, depth)}</th>' for h in head_)
    trs = "".join(
        "<tr>" + "".join((f'<th scope="row">{inline(c, depth)}</th>' if i == 0 else f"<td>{inline(c, depth)}</td>") for i, c in enumerate(r)) + "</tr>"
        for r in body
    )
    cap = f"<caption>{html.escape(caption)}</caption>" if caption else ""
    return f'<table class="{cls}">{cap}<thead><tr>{th}</tr></thead><tbody>{trs}</tbody></table>'


# --- Landing page ----------------------------------------------------------------------------

INSIDE_ICONS = {
    "AFM Studio app": "app", "afm CLI": "cli", "MCP server": "mcp",
    "OpenAI-compatible API": "api", "Claude section": "claude", "Integrations": "plug",
}  # fmt: skip

# Questions I wrote; every answer is the README's own words, joined (site/test_site.py checks).
FAQ = [
    ("What model does AFM Studio use?", [
        "The model is the roughly 3-billion-parameter model behind Apple Intelligence.",
        "It runs on the Mac itself.",
    ]),
    ("Does anything leave my Mac?", [
        "It's free and works offline, and what you send the model stays on your Mac.",
        "A few features use the network on purpose, and each one is off until you turn it on.",
    ]),
    ("What do I need to run it?", [
        "AFM Studio requires macOS 27.1 or later and builds with the macOS 27 SDK.",
        "You don't need the Xcode app.",
        "The Command Line Tools alone build, install and test everything.",
    ]),
    ("How does Claude hand work to the on-device model?", [
        "Most tools accept `path` instead of `text`.",
        "With `path`, Claude can have a 50-page file summarized without reading it into its own context.",
    ]),
    ("Can Claude read my keys or credentials through it?", [
        "File access is limited to your home folder.",
        "Key and credential files are always refused, wherever they are.",
    ]),
    ("How long a document can it handle?", [
        "The model has 4,096 tokens in total.",
        "AFM Studio works around this with chunking and chat compaction.",
        "Expect about a minute and a half for 10,000 tokens.",
    ]),
    ("How fast is it?", [
        "About half a second to the first token, then roughly 40 tokens a second on an M1.",
        "Run `afm bench` to measure your Mac.",
    ]),
    ("What is the model good at, and what not?", [
        "Good at: summaries, extraction, classification, tagging, rewriting, short drafts, and translation in 15 languages (24 locales).",
        "Not good at: world knowledge, multi-step math, long reasoning and writing code.",
        "Treat its output as a draft.",
    ]),
    ("Can a web page use the local API?", [
        "The server listens only on `127.0.0.1`.",
        "It refuses requests from web pages served by any other site, and it sends no CORS headers.",
        "Any program running as you on this Mac can still call the server.",
    ]),
    ("Does the GitHub integration post anything?", [
        "The on-device model does the reading and writing; AFM Studio never posts, labels or commits.",
        "Drafts come with links that open GitHub pre-filled so you can review and submit them yourself.",
    ]),
    ("Does `afm` clash with Apple's own `fm` command?", [
        "macOS 27 adds a command-line tool named `fm`.",
        "AFM Studio's command stays `afm`, so the two don't collide.",
    ]),
    ("Can I write my own recipes?", ["You can write your own recipes in the app or as JSON files."]),
]  # fmt: skip


def faq_answer(parts: list[str]) -> str:
    return " ".join(parts)


def install_steps(readme: str) -> list[tuple[str, str, str, str]]:
    """The install as (id, title, html, plain), each step from the README's own commands and words."""
    req = section(readme, "Requirements")
    inst = section(readme, "Install")
    sdk = fences(req)[0]
    clone = fences(inst)[0]
    status = para(req, "Run `afm status`")
    hook = fences(section(readme, "Claude integration"))[0]
    s = [
        ("Check the SDK", pre(sdk) + f"<p>{inline(para(req, 'If it prints 26.x'))}</p>" + pre(fences(req)[1]),
         "Check which SDK you have: xcrun --show-sdk-version needs 27.0 or later."),
        ("Build and install", pre(clone) + f"<p>{inline(para(inst, 'That builds the app'))}</p>",
         plain(para(inst, "That builds the app"))),
        ("Check the model", pre("afm status") + f"<p>{inline(status)}</p>", plain(status)),
        ("Connect Claude", f"<p>{inline(sentences(inst, 'On launch, a copy installed', 'registers the MCP server with Claude.'))}</p>"
         + "<p>To manage the registration yourself:</p>" + pre(hook),
         plain(sentences(inst, "On launch, a copy installed", "registers the MCP server with Claude."))),
    ]  # fmt: skip
    return [(f"step-{i}", t, h, p) for i, (t, h, p) in enumerate(s, 1)]


def switchboard(readme: str) -> tuple[str, list[list[str]]]:
    sec = section(readme, "Security and privacy")
    rows = table(sec)
    feats = [(plain(f), plain(h), plain(how)) for f, h, how in rows[1:]]
    hosts, idx = art.switch_rows([(f, re.sub(r" \(.*\)$", "", h), w) for f, h, w in feats])
    btns = "".join(
        f'<li><button type="button" aria-pressed="false" data-f="{i}" data-h="{j}" data-host="{html.escape(hosts[j])}">'
        f'<span class="sw" aria-hidden="true"></span><b>{html.escape(f)}</b><small>{html.escape(how)}</small></button></li>'
        for i, ((f, _h, how), (_, j)) in enumerate(zip(feats, idx))
    )
    rows2 = [(f, re.sub(r" \(.*\)$", "", h), w) for f, h, w in feats]
    figure = fig(art.switch_wide(rows2), art.switch_narrow(rows2), cls="fig board-fig")
    return (
        f'<div class="board"><div><ul class="switches" aria-label="Turn on a feature to see where it talks">{btns}</ul>'
        f'<p class="boardstatus" aria-live="polite">Nothing leaves your Mac.</p></div>{figure}</div>',
        rows,
    )


def landing(readme: str, ver: str, today: str) -> str:
    bold, rest = opener(readme)
    model_par = para(readme, "The model is the roughly")
    desc = (
        "Apple's on-device model on your Mac: a SwiftUI app, the afm CLI, an MCP server for Claude and a local "
        "OpenAI-compatible API. Free, private, offline."
    )
    inside = table(section(readme, "What's inside"))[1:]
    cards = []
    for i, (surface, what) in enumerate(inside, 1):
        key = plain(surface)
        key = re.sub(r" \(.*\)$", "", key)
        assert key in INSIDE_ICONS, f"no icon for {key!r}"
        cards.append(f'<li><span class="n">0{i}</span>{art.icon(INSIDE_ICONS[key])}<h3>{inline(surface.replace("**", ""))}</h3><p>{inline(what)}</p></li>')

    claude = section(readme, "Claude integration")
    mcp_intro = para(claude, "AFM Studio registers `afm` with Claude Code")
    path_par = para(claude, "Most tools accept `path`")
    chat_par = para(claude, "`afm_chat` keeps its own conversations")
    mcp_table = table(claude)

    app = section(readme, "The app")
    app_bul = bullets(app)
    app_map = dict(app_bul)
    structured = app_map["Structured output"]
    chat = app_map["Chat"]
    long_txt = sentences(chat, "A message too long for the context", "Expect about a minute and a half for 10,000 tokens.")
    recipes_txt = app_map["Recipes"]
    more_app = [(t, d) for t, d in app_bul if t not in ("Chat", "Recipes", "Structured output")]
    term = section(readme, "The terminal")
    term_intro = para(term, "Press **⌃`**")
    shortcuts = table(term)

    model = bullets(section(readme, "Know the model"))
    cli = section(readme, "The CLI")
    cli_code = fences(cli)[0]
    cli_par = para(cli, "Streaming is on by default")
    api = section(readme, "OpenAI-compatible API")
    api_code = fences(api)
    api_models_par = para(api, "The server offers three models.")
    api_supports = para(api, "It supports `stream`")
    api_guard_intro = para(api, "The server listens only on")
    api_guards = bullets(api)
    api_callers_par = para(api, "Any program running as you")

    integ = section(readme, "Integrations")
    integ_intro = para(integ, "Integrations connect AFM Studio")
    switches = bullets(integ)[:3]
    gh = subsection(readme, "GitHub")
    gh_intro = para(gh, "Read-only, drafts only.")
    gh_rows = table(gh)
    honest = para(readme, "**Honest limits.**")
    jev = subsection(readme, "Jev")
    jev_intro = para(jev, "[Jev](https://typesafe.ai)")
    jev_rows = table(jev)

    board, sec_rows = switchboard(readme)
    sec = section(readme, "Security and privacy")
    refused = bullets(sec)
    fetch_par = para(sec, "**Web fetches stay on the public internet.**")
    combo_par = para(sec, "**Tool combinations.**")
    local_par = para(sec, "**Local data.**")
    files_par = para(sec, "**Files the model and Claude can't read.**")

    m27 = section(readme, "macOS 27 and AFM 3")
    m27_intro = para(m27, "In 2026 Apple announced")
    m27_items = bullets(m27)
    reqs = items(section(readme, "Requirements"))
    steps = install_steps(readme)
    trouble = bullets(section(readme, "Troubleshooting"))

    app_id, page_id = SITE + "#app", SITE + "#webpage"
    graph = [
        *site_nodes(desc),
        {
            "@type": "WebPage", "@id": page_id, "url": SITE, "name": TITLE, "description": desc, "inLanguage": "en",
            "isPartOf": {"@id": SITE + "#website"}, "about": {"@id": app_id}, "mainEntity": {"@id": app_id},
            "author": {"@id": ORG_ID}, "publisher": {"@id": ORG_ID},
            "primaryImageOfPage": {"@type": "ImageObject", "url": SITE + "og.png", "width": 1200, "height": 630},
            "dateModified": today,
            "speakable": {"@type": "SpeakableSpecification", "cssSelector": ["#top-h", ".hero .lede", ".what"]},
            "mentions": [
                {"@type": "Thing", "name": "Apple Intelligence", "sameAs": "https://en.wikipedia.org/wiki/Apple_Intelligence"},
                {"@type": "Thing", "name": "Model Context Protocol", "sameAs": "https://modelcontextprotocol.io"},
                {"@type": "Thing", "name": "Claude", "sameAs": "https://en.wikipedia.org/wiki/Claude_(language_model)"},
                {"@type": "SoftwareSourceCode", "name": "SwiftTerm", "codeRepository": "https://github.com/migueldeicaza/SwiftTerm"},
                *[{"@type": "SoftwareApplication", "name": n, "url": u} for n, u in SIBLINGS],
            ],
            "breadcrumb": {"@type": "BreadcrumbList", "itemListElement": [{"@type": "ListItem", "position": 1, "name": NAME, "item": SITE}]},
        },
        {
            "@type": "SoftwareApplication", "@id": app_id, "name": NAME, "alternateName": ["afm", "AFM Studio for Mac"],
            "description": plain(f"{bold} {rest}"), "url": SITE,
            "applicationCategory": "DeveloperApplication", "applicationSubCategory": "On-device AI tools",
            "operatingSystem": "macOS 27.1 or later", "processorRequirements": "Apple silicon",
            "softwareRequirements": "Apple Intelligence turned on; Command Line Tools for Xcode 27.0 or later to build",
            "softwareVersion": ver, "license": "https://opensource.org/licenses/MIT", "isAccessibleForFree": True,
            "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"},
            "downloadUrl": REPO + "/releases/latest", "installUrl": SITE + "#install",
            "softwareHelp": {"@type": "CreativeWork", "url": REPO + "#readme"},
            "image": SITE + "og.png", "screenshot": SITE + "og.png", "sameAs": [REPO],
            "author": {"@id": ORG_ID}, "publisher": {"@id": ORG_ID},
            "featureList": [
                f"{len(RECIPES)} built-in recipes", f"{len(MCP)} MCP tools for Claude",
                "OpenAI-compatible API on 127.0.0.1", *[f"{plain(a)}: {plain(b)}" for a, b in inside],
            ],
            "keywords": "Apple Intelligence, on-device AI, foundation model, macOS, Mac, Swift, SwiftUI, MCP, "
            "Model Context Protocol, Claude, OpenAI-compatible API, CLI, privacy, offline",
        },
        {
            "@type": "SoftwareSourceCode", "@id": SITE + "#source", "name": NAME, "codeRepository": REPO,
            "programmingLanguage": {"@type": "ComputerLanguage", "name": "Swift"}, "runtimePlatform": "macOS 27.1 or later",
            "license": "https://opensource.org/licenses/MIT", "targetProduct": {"@id": app_id},
            "author": {"@id": ORG_ID}, "version": ver,
        },
        {
            "@type": "FAQPage", "@id": SITE + "#faq", "isPartOf": {"@id": page_id},
            "mainEntity": [
                {"@type": "Question", "name": plain(q), "acceptedAnswer": {"@type": "Answer", "text": plain(faq_answer(a))}}
                for q, a in FAQ
            ],
        },
        {
            "@type": "HowTo", "@id": SITE + "#howto", "name": "Install AFM Studio on a Mac",
            "description": "Build and install AFM Studio and the afm command from source with the Command Line Tools.",
            "supply": [{"@type": "HowToSupply", "name": plain(r)} for r in reqs],
            "tool": [{"@type": "HowToTool", "name": "Command Line Tools for Xcode 27.0 or later"}],
            "step": [
                {"@type": "HowToStep", "position": i, "name": t, "text": p, "url": SITE + "#" + sid}
                for i, (sid, t, _, p) in enumerate(steps, 1)
            ],
        },
    ]  # fmt: skip

    css = page_css()  # after the art above it (the switchboard), but the rest of the art is drawn below
    hero_art = fig(art.surfaces_wide(), art.surfaces_narrow(), cls="heroart")
    hand_art = fig(art.handoff_wide(), art.handoff_narrow(),
                   "Claude names a file; the MCP server reads it on your Mac, the on-device model summarizes it part by part, and only the summary goes back. Key files are refused before anything is read.")
    prose_art = fig(art.prose_wide(), art.prose_narrow(),
                    f"A real <code>afm extract</code> run on an Apple M1: {html.escape(art.PROSE_STATS)}. Each field lights up the words it came from.")
    long_art = fig(art.long_wide(), art.long_narrow(),
                   "The 4,096-token bracket is drawn to scale against a 10,000-token transcript.")
    bench_art = fig(art.bench_wide(), art.bench_narrow(),
                    f"<code>afm bench --rounds 3</code> on an Apple M1 with macOS 27.0.1, drawn at the speed it ran: median first token {TTFT:.2f} s, {SPEED:.1f} tokens a second.")
    term_art = fig(art.term_wide(), art.term_narrow(), "Three real runs, replayed: the calculator tool, the sentiment recipe and JSON extraction.")
    guard_art = fig(art.guards_wide(), art.guards_narrow(),
                    "Each request is stopped by the guard that exists for it. Long responses and streams aren't cut off.")
    css = page_css()

    recipe_lis = []
    for r in RECIPES:
        cat = r["category"]
        opts = ", ".join(p["key"] for p in r["params"])
        extra = f"<code>-p {html.escape(opts)}</code>" if opts else ""
        out = ' · <span class="k extract">JSON</span>' if r["json"] else ""
        recipe_lis.append(
            f'<li data-c="{html.escape(cat)}"><span class="k {cat.lower()}">{html.escape(cat)}</span>{out}'
            f'<h3>{html.escape(r["title"])}</h3><p>{html.escape(r["summary"])}</p>'
            f'<p><code>afm run {html.escape(r["id"])}</code> {extra}</p></li>'
        )
    cat_chips = '<button class="chip" type="button" data-cat="" aria-pressed="true">All</button>' + "".join(
        f'<button class="chip" type="button" data-cat="{c}" aria-pressed="false">{c} · {sum(r["category"] == c for r in RECIPES)}</button>'
        for c in CATS
    )
    model_notes = "".join(f"<li>{note(t, d)}</li>" for t, d in model)
    guard_notes = "".join(f"<li>{note(t, d)}</li>" for t, d in api_guards)
    m27_notes = "".join(f"<li>{note(t, d)}</li>" for t, d in m27_items)
    app_notes = "".join(f"<li>{note(t, d)}</li>" for t, d in more_app)
    switch_cards = "".join(
        f'<li><span class="n">0{i}</span><h3>{html.escape(t)}</h3><p>{inline(cap(d))}</p></li>' for i, (t, d) in enumerate(switches, 1)
    )
    refused_html = "".join(f"<li>{note(t, d)}</li>" for t, d in refused if t in ("Folders", "Files anywhere", "Extensions"))
    step_html = "".join(f'<li id="{sid}"><div><h3>{html.escape(t)}</h3>{h}</div></li>' for sid, t, h, _ in steps)
    faq_html = "".join(f"<div><h3>{inline(q)}</h3><p>{inline(faq_answer(a))}</p></div>" for q, a in FAQ)
    trouble_html = "".join(
        f'<details class="opt"><summary>{inline(t)}</summary><div><p>{inline(d)}</p></div></details>' for t, d in trouble
    )
    facts = [
        (len(RECIPES), 0, "built-in recipes"),
        (len(MCP), 0, "MCP tools for Claude"),
        (4096, 0, "tokens of context"),
        (SPEED, 1, "tokens a second on an M1"),
        (TTFT, 2, "seconds to the first token"),
        (0, 0, "prompts that leave your Mac"),
    ]
    facts_html = "".join(
        f'<li><b data-count="{v:g}" data-dec="{dec}">{v:,.{dec}f}</b><span>{lab}</span></li>' for v, dec, lab in facts
    )
    og_alt = f"AFM Studio by ry-ops: Apple's on-device model in an app, the afm CLI, Claude over MCP and a local API. {len(RECIPES)} recipes, {len(MCP)} MCP tools."

    return f"""{head(title=TITLE, desc=desc, url=SITE, depth=0, graph=graph, og_alt=og_alt, css=css)}
{header(0)}
<main id="main">
<section class="hero" aria-labelledby="top-h">
<div class="wrap">
<span class="run"><b>000</b> / <a href="{BRAND_URL}">ry-ops</a> / {NAME} / v{ver}</span>
<h1 id="top-h">Apple's on-device model, <span class="glow">everywhere you work</span> on a Mac.</h1>
<p class="lede">{inline(rest)}</p>
<ul class="cta">
<li><a class="btn on" href="#install">Install</a></li>
<li><a class="btn" href="{REPO}">{STAR}Star on GitHub<span class="n" data-stars="{SLUG}"></span></a></li>
<li><a class="btn" href="reference/">Every recipe and tool</a></li>
</ul>
{hero_art.replace('</figure>', '<button class="motion" type="button" aria-pressed="false">Pause motion</button></figure>')}
<p class="what">{inline(model_par)}</p>
<ul class="facts">{facts_html}</ul>
</div>
</section>

<section class="band alt" id="inside" aria-labelledby="inside-h">
<div class="wrap">
<span class="run"><b>001</b> / What's inside</span>
<h2 id="inside-h">One Swift package, six ways in.</h2>
<p class="intro">Every surface runs the same model on the same Mac. Pick the one that fits where you already work.</p>
<ul class="cards three">{"".join(cards)}</ul>
</div>
</section>

<section class="band" id="claude" aria-labelledby="claude-h">
<div class="wrap">
<span class="run"><b>002</b> / Claude, over MCP</span>
<h2 id="claude-h">Claude hands the reading to your Mac.</h2>
<p class="intro">{inline(path_par)}</p>
{hand_art}
<div class="split even">
<div><p>{inline(mcp_intro)}</p>{pre(fences(claude)[0])}<p>{inline(chat_par)}</p></div>
<div>{stack_table(mcp_table, f"The {len(MCP)} tools")}</div>
</div>
</div>
</section>

<section class="band alt" id="structured" aria-labelledby="structured-h">
<div class="wrap">
<span class="run"><b>003</b> / Structured output</span>
<h2 id="structured-h">Prose in, typed JSON out.</h2>
<p class="intro">{inline(cap(structured))}</p>
{prose_art}
{pre('afm extract --fields "vendor:string, total:number, items:[string]" < receipt.txt')}
</div>
</section>

<section class="band" id="long" aria-labelledby="long-h">
<div class="wrap">
<span class="run"><b>004</b> / Longer than the context</span>
<h2 id="long-h">A transcript twice the model's memory still gets read.</h2>
<p class="intro">{inline(long_txt)}</p>
{long_art}
</div>
</section>

<section class="band alt" id="model" aria-labelledby="model-h">
<div class="wrap">
<span class="run"><b>005</b> / Know the model</span>
<h2 id="model-h">Fast, small, honest about it.</h2>
<ol class="notes">{model_notes}</ol>
{bench_art}
</div>
</section>

<section class="band" id="cli" aria-labelledby="cli-h">
<div class="wrap">
<span class="run"><b>006</b> / The afm CLI</span>
<h2 id="cli-h">Pipe anything into it.</h2>
<p class="intro">{inline(cli_par)}</p>
{term_art}
{pre(cli_code)}
</div>
</section>

<section class="band alt" id="api" aria-labelledby="api-h">
<div class="wrap">
<span class="run"><b>007</b> / OpenAI-compatible API</span>
<h2 id="api-h">Point any OpenAI client at your own Mac.</h2>
<div class="split even">
<div>{pre(api_code[0])}{pre(api_code[1], "python")}</div>
<div><p>{inline(api_models_par)}</p><p>{inline(api_supports)}</p></div>
</div>
<h3 class="sub">{inline(api_guard_intro.rstrip(":") + ".")}</h3>
{guard_art}
<ol class="notes">{guard_notes}</ol>
<p class="what">{inline(api_callers_par)}</p>
{pre(api_code[2])}
</div>
</section>

<section class="band" id="recipes" aria-labelledby="recipes-h">
<div class="wrap">
<span class="run"><b>008</b> / Recipes</span>
<h2 id="recipes-h">{len(RECIPES)} recipes, one command each.</h2>
<p class="intro">{inline(cap(recipes_txt))}</p>
<div class="toolbar" role="group" aria-label="Recipe category"><span class="lbl">Show</span>{cat_chips}</div>
<ul class="recipes">{"".join(recipe_lis)}</ul>
<blockquote class="note"><p>{len(gh_recipes(readme))} more recipes read GitHub themselves when the GitHub integration is on. The <a href="reference/#gh-recipes">reference</a> lists them.</p></blockquote>
</div>
</section>

<section class="band alt" id="app" aria-labelledby="app-h">
<div class="wrap">
<span class="run"><b>009</b> / The app and its terminal</span>
<h2 id="app-h">A workbench, with a real shell under every pane.</h2>
<ol class="notes">{app_notes}</ol>
<div class="split even">
<div><p>{inline(term_intro)}</p></div>
<div>{stack_table(shortcuts, "Terminal shortcuts")}</div>
</div>
</div>
</section>

<section class="band" id="integrations" aria-labelledby="integrations-h">
<div class="wrap">
<span class="run"><b>010</b> / Integrations</span>
<h2 id="integrations-h">Outside services, each off until you say so.</h2>
<p class="intro">{inline(integ_intro)}</p>
<ul class="cards three">{switch_cards}</ul>
<h3 class="sub">GitHub</h3>
<p class="intro">{inline(gh_intro)}</p>
{stack_table(gh_rows)}
<p class="what">{inline(honest)}</p>
<h3 class="sub">Jev</h3>
<p class="intro">{inline(jev_intro)}</p>
{stack_table(jev_rows)}
</div>
</section>

<section class="band alt" id="privacy" aria-labelledby="privacy-h">
<div class="wrap">
<span class="run"><b>011</b> / Security and privacy</span>
<h2 id="privacy-h">What leaves your Mac: nothing, until you flip a switch.</h2>
<p class="intro">Prompts to the on-device model never leave. Six features use the network, and each one starts off. Try the switches.</p>
{board}
<details class="opt"><summary>The same list as a table</summary><div>{stack_table(sec_rows)}</div></details>
<h3 class="sub">Files the model and Claude can't read</h3>
<p class="intro">{inline(files_par.replace("**Files the model and Claude can't read.** ", ""))}</p>
<ul class="ul">{refused_html}</ul>
<ol class="notes">
<li>{inline(fetch_par)}</li>
<li>{inline(combo_par)}</li>
<li>{inline(local_par)}</li>
</ol>
</div>
</section>

<section class="band" id="macos27" aria-labelledby="macos27-h">
<div class="wrap">
<span class="run"><b>012</b> / macOS 27 and AFM 3</span>
<h2 id="macos27-h">Built for Apple's third-generation model.</h2>
<p class="intro">{inline(m27_intro)}</p>
<ol class="notes">{m27_notes}</ol>
</div>
</section>

<section class="band alt" id="install" aria-labelledby="install-h">
<div class="wrap">
<span class="run"><b>013</b> / Install</span>
<h2 id="install-h">From source, with the Command Line Tools alone.</h2>
<ul class="ul">{"".join(f"<li>{inline(r)}</li>" for r in reqs)}</ul>
<ol class="steps">{step_html}</ol>
</div>
</section>

<section class="band" id="faq" aria-labelledby="faq-h">
<div class="wrap">
<span class="run"><b>014</b> / FAQ</span>
<h2 id="faq-h">Questions, answered from the README.</h2>
<div class="faq">{faq_html}</div>
<h3 class="sub" id="troubleshooting">Troubleshooting</h3>
{trouble_html}
</div>
</section>
</main>
{footer(ver, 0)}"""


# --- Reference page -------------------------------------------------------------------------------


def ref_rows(readme: str) -> list[dict]:
    """Everything on the reference page, one row each, also written to reference.json."""
    out = []
    for r in RECIPES:
        params = "; ".join(
            f'{p["key"]} (default {p["default"]}' + (f'; {", ".join(p["choices"])})' if p["choices"] else ")") for p in r["params"]
        )
        out.append({"kind": "recipe", "group": "recipes", "name": r["id"], "title": r["title"], "category": r["category"],
                    "description": r["summary"], "params": params, "long_input": LONG.get(r["long_input"], ""),
                    "output": "JSON" if r["json"] else "text", "use": f"afm run {r['id']}"})
    for g in gh_recipes(readme):
        out.append({"kind": "recipe", "group": "gh-recipes", "name": g["id"], "title": g["id"], "category": "GitHub",
                    "description": plain(g["reads"]), "use": g["example"]})
    for t in MCP:
        out.append({"kind": "mcp", "group": "mcp", "name": t["name"], "title": t["title"], "description": plain(t["description"]),
                    "required": ", ".join(t["required"]), "text_or_path": t["text_or_path"]})
    for t in integration_tools(readme):
        out.append({"kind": "mcp", "group": "integration-tools", "name": t["name"], "title": t["integration"],
                    "description": plain(t["description"]), "use": t["cli"]})
    for c in CLI:
        out.append({"kind": "cli", "group": "cli", "name": c["command"], "description": c["description"]})
    for r in ROUTES:
        out.append({"kind": "api", "group": "api", "name": f'{r["method"]} {r["path"]}', "description": r["description"]})
    for m in MODELS:
        out.append({"kind": "api", "group": "models", "name": m, "description": MODEL_TEXT[m]})
    for e in env_vars(readme):
        out.append({"kind": "env", "group": "env", "name": plain(e["name"]), "description": plain(e["description"])})
    return out


MODEL_TEXT = {
    "apple-foundation-model": "Uses the default guardrails.",
    "apple-foundation-model-permissive": "Uses looser guardrails for transforming your own text.",
    "apple-foundation-model-tagging": "Uses Apple's content-tagging model.",
}

GROUPS = [
    ("recipes", "Built-in recipes", "afm run ID, the app, afm_run_recipe and POST /afm/recipes/{id}"),
    ("gh-recipes", "GitHub recipes", "read GitHub themselves while the GitHub integration is on"),
    ("mcp", "MCP tools", "afm mcp, registered with Claude Code and Claude Desktop"),
    ("integration-tools", "Integration tools for Claude", "appear in afm mcp when an integration's Tools for Claude switch is on"),
    ("cli", "CLI commands", "afm --help"),
    ("api", "API routes", "afm serve, on 127.0.0.1:11535"),
    ("models", "API models", "the model field in a chat completion"),
    ("env", "Environment variables", "read by the app, the CLI and the build scripts"),
]
KIND_LABEL = {"recipe": "Recipes", "mcp": "MCP tools", "cli": "CLI", "api": "API", "env": "Environment"}


def reference_page(readme: str, ver: str, css: str, today: str) -> str:
    url = SITE + "reference/"
    rows = ref_rows(readme)
    title = f"Every AFM Studio recipe, MCP tool, CLI command and API route · {NAME}"
    desc = (
        f"The full AFM Studio reference: {len(RECIPES)} built-in recipes, {len(MCP)} MCP tools for Claude, "
        f"{len(CLI)} afm commands, {len(ROUTES)} API routes and {len(env_vars(readme))} environment variables. Searchable."
    )
    sections, idx = [], []
    for gid, gtitle, gnote in GROUPS:
        mine = [r for r in rows if r["group"] == gid]
        trs = []
        for r in mine:
            rid = re.sub(r"[^a-z0-9]+", "-", r["name"].lower()).strip("-")
            text = " ".join(str(v) for v in r.values()).lower()
            extra = []
            if r.get("params"):
                extra.append(f'<span class="off">options: {html.escape(r["params"])}</span>')
            if r.get("long_input"):
                extra.append(f'<span class="off">long input: {html.escape(r["long_input"])}</span>')
            if r.get("required"):
                extra.append(f'<span class="off">required: {html.escape(r["required"])}</span>')
            if r.get("text_or_path"):
                extra.append('<span class="off">takes text or a path</span>')
            if r.get("output") == "JSON":
                extra.append('<span class="off">returns JSON</span>')
            use = f'<code>{html.escape(r["use"])}</code>' if r.get("use") else ""
            trs.append(
                f'<tr id="{gid}-{rid}" data-k="{r["kind"]}" data-text="{html.escape(text)}">'
                f'<th scope="row"><a href="#{gid}-{rid}"><code>{html.escape(r["name"])}</code></a></th>'
                f'<td>{html.escape(r["description"])}{"<br>" if extra else ""}{"<br>".join(extra)}</td><td>{use}</td></tr>'
            )
        idx.append(f'<li><a href="#{gid}">{gtitle}<span> {len(mine)}</span></a></li>')
        sections.append(
            f'<section class="area" id="{gid}" aria-labelledby="{gid}-h"><h2 id="{gid}-h">{gtitle} <small>{len(mine)} · {html.escape(gnote)}</small></h2>'
            '<table class="tbl stack ref"><thead><tr><th scope="col">Name</th><th scope="col">What it does</th><th scope="col">Use</th></tr></thead>'
            f"<tbody>{''.join(trs)}</tbody></table></section>"
        )
    chips = '<button class="chip" type="button" data-kind="" aria-pressed="true">All</button>' + "".join(
        f'<button class="chip" type="button" data-kind="{k}" aria-pressed="false">{v}</button>' for k, v in KIND_LABEL.items()
    )
    graph = [
        *site_nodes(desc),
        {
            "@type": "CollectionPage", "@id": url + "#page", "url": url, "name": title, "description": desc, "inLanguage": "en",
            "isPartOf": {"@id": SITE + "#website"}, "about": {"@id": SITE + "#app"}, "dateModified": today,
            "author": {"@id": ORG_ID}, "publisher": {"@id": ORG_ID},
            "breadcrumb": {"@type": "BreadcrumbList", "itemListElement": [
                {"@type": "ListItem", "position": 1, "name": NAME, "item": SITE},
                {"@type": "ListItem", "position": 2, "name": "Reference", "item": url},
            ]},
            "mainEntity": {"@type": "ItemList", "numberOfItems": len(rows), "itemListElement": [
                {"@type": "ListItem", "position": i, "name": r["name"], "description": r["description"],
                 "url": f'{url}#{r["group"]}-{re.sub(r"[^a-z0-9]+", "-", r["name"].lower()).strip("-")}'}
                for i, r in enumerate(rows, 1)
            ]},
        },
    ]  # fmt: skip
    og_alt = f"AFM Studio reference: {len(RECIPES)} recipes, {len(MCP)} MCP tools, {len(CLI)} commands."
    return f"""{head(title=title, desc=desc, url=url, depth=1, graph=graph, og_alt=og_alt, css=css)}
{header(1)}
<main id="main">
<section class="hero slim" aria-labelledby="top-h">
<div class="wrap">
<span class="run"><b>015</b> / <a href="../">{NAME}</a> / reference</span>
<h1 id="top-h">Every recipe, tool, command and route.</h1>
<p class="lede">{len(rows)} entries, generated from the Swift sources and the README on every push, so this list matches the code you'd build. Search, or filter by kind.</p>
<ul class="areaidx">{"".join(idx)}</ul>
</div>
</section>
<div class="wrap">
<div class="filters" role="search">
<label class="sr" for="q">Search the reference</label>
<input id="q" type="search" placeholder="Search: summarize, json, github, token…" autocomplete="off" spellcheck="false">
<div class="kinds" role="group" aria-label="Kind">{chips}</div>
<p class="count" aria-live="polite">{len(rows)} entries</p>
</div>
{"".join(sections)}
<p class="none">Nothing matches. Try fewer words.</p>
</div>
</main>
{footer(ver, 1, url, title)}"""


# --- Text files for answer engines --------------------------------------------------------------

DOCS = [
    ("README", "README.md", "install, the app, the CLI, Claude, integrations, the API, security and privacy"),
    ("Roadmap", "ROADMAP.md", "what's next"),
    ("Security policy", "SECURITY.md", "reporting a problem"),
]


def llms_txt(readme: str) -> str:
    bold, rest = opener(readme)
    lines = [f"# {NAME}", "", f"> {bold} {plain(rest)}", "", plain(para(readme, "The model is the roughly")), "",
             f"Made by ry-ops: {BRAND_URL}", "", "## Site", "",
             f"- [Landing page]({SITE}): surfaces, Claude over MCP, structured output, long messages, speed, the CLI, the local API, recipes, integrations, privacy, install, FAQ",
             f"- [Reference]({SITE}reference/): every recipe, MCP tool, CLI command, API route and environment variable, searchable",
             f"- [reference.json]({SITE}reference.json): the same, as JSON",
             f"- [llms-full.txt]({SITE}llms-full.txt): the whole site as text", "", "## Docs", ""]  # fmt: skip
    lines += [f"- [{t}]({RAW}{p}): {d}" for t, p, d in DOCS]
    lines += ["", "## FAQ", ""]
    lines += [f"- {plain(q)} {plain(faq_answer(a))}" for q, a in FAQ]
    lines += ["", "## Optional", ""]
    lines += [f"- [{n}]({u}): another ry-ops project" for n, u in SIBLINGS]
    lines += [f"- [ry-ops.dev]({BRAND_URL}): the author's site", ""]
    return "\n".join(lines)


def llms_full(readme: str, ver: str) -> str:
    bold, rest = opener(readme)
    out = [f"# {NAME} {ver}", "", f"> {bold} {plain(rest)}", "", plain(para(readme, "The model is the roughly")), ""]
    out += [f"Site: {SITE}", f"Source: {REPO}", f"Author: ry-ops, {BRAND_URL}", ""]
    out += ["## What's inside", ""]
    out += [f"- {plain(a)}: {plain(b)}" for a, b in table(section(readme, "What's inside"))[1:]]
    out += ["", "## Know the model", ""]
    out += [f"- {t}: {plain(d)}" for t, d in bullets(section(readme, "Know the model"))]
    out += [f"- Measured (afm bench, Apple M1): median first token {TTFT:.2f} s, decode {SPEED:.1f} tokens a second", ""]
    out += ["## What leaves your Mac", "", "Prompts to the on-device model never do. These features use the network, and each one starts off:", ""]
    out += [f"- {plain(a)}: talks to {plain(b)}; turned on by {plain(c)}" for a, b, c in table(section(readme, "Security and privacy"))[1:]]
    out += ["", "## Local API guards", ""]
    out += [f"- {t}: {plain(d)}" for t, d in bullets(section(readme, "OpenAI-compatible API"))]
    out += ["", "## Install", ""]
    out += [f"{i}. {t}: {p}" for i, (_, t, _, p) in enumerate(install_steps(readme), 1)]
    out += ["", "## FAQ", ""]
    for q, a in FAQ:
        out += [f"### {plain(q)}", "", plain(faq_answer(a)), ""]
    out += ["## Troubleshooting", ""]
    out += [f"- {plain(t)}: {plain(d)}" for t, d in bullets(section(readme, "Troubleshooting"))]
    out += ["", "## Reference", ""]
    rows = ref_rows(readme)
    for gid, gtitle, gnote in GROUPS:
        mine = [r for r in rows if r["group"] == gid]
        out += [f"### {gtitle} ({len(mine)}; {gnote})", ""]
        for r in mine:
            bits = [r["description"]]
            for k in ("params", "long_input", "required", "use"):
                if r.get(k):
                    bits.append(f"{k.replace('_', ' ')}: {r[k]}")
            out.append(f"- {r['name']}: " + "; ".join(bits))
        out.append("")
    return "\n".join(out)


def page_404(css: str) -> str:
    base = "/afm-studio/"
    top = head(title=f"Not found · {NAME}", desc="This page doesn't exist. AFM Studio's home page and its reference are one click away.", url=SITE + "404.html", depth=0,
               graph=site_nodes("Not found"), og_alt=NAME, css=css, robots="noindex")  # fmt: skip
    # GitHub serves 404.html for any missing path, so its links must not be relative.
    top = re.sub(r'(href|src)="(?!https?:|#|/)([^"]+)"', lambda m: f'{m.group(1)}="{base}{m.group(2)}"', top)
    top = top.replace("url(fonts/", f"url({base}fonts/")
    return f"""{top}
<body>
<main id="main" class="hero"><div class="wrap">
<span class="run"><b>404</b> / <a href="{BRAND_URL}">ry-ops</a> / {NAME}</span>
<h1>That page isn't here.</h1>
<p class="lede">Try the <a href="{base}">home page</a>, the <a href="{base}reference/">reference</a> or the <a href="{REPO}">repository</a>.</p>
</div></main>
</body>
</html>
"""


def manifest() -> str:
    return json.dumps(
        {
            "name": NAME,
            "short_name": "AFM Studio",
            "description": "Apple's on-device foundation model, everywhere you work on a Mac.",
            "start_url": SITE,
            "scope": SITE,
            "display": "browser",
            "background_color": "#f2f0e9",
            "theme_color": "#f2f0e9",
            "icons": [
                {"src": "ry-ops.png", "sizes": "512x512", "type": "image/png"},
                {"src": "favicon.svg", "sizes": "any", "type": "image/svg+xml"},
            ],
        },
        indent=1,
    )


# --- Social card and previews --------------------------------------------------------------------


def og_stamp() -> dict:
    return {"recipes": len(RECIPES), "mcp_tools": len(MCP)}


def render_png(svg: str, out: Path, w: int, h: int) -> None:
    """SVG to PNG with rsvg-convert, or with librsvg and cairo through ctypes when it isn't installed."""
    rsvg = shutil.which("rsvg-convert")
    if rsvg:
        subprocess.run([rsvg, "-w", str(w), "-h", str(h), "-o", str(out)], input=svg.encode(), check=True)
        return
    import ctypes
    import ctypes.util

    lr = ctypes.CDLL(ctypes.util.find_library("rsvg-2") or "librsvg-2.so.2")
    cr = ctypes.CDLL(ctypes.util.find_library("cairo") or "libcairo.so.2")
    lr.rsvg_handle_new_from_data.restype = ctypes.c_void_p
    lr.rsvg_handle_new_from_data.argtypes = [ctypes.c_char_p, ctypes.c_size_t, ctypes.c_void_p]
    lr.rsvg_handle_render_document.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p]
    cr.cairo_image_surface_create.restype = ctypes.c_void_p
    cr.cairo_create.restype = ctypes.c_void_p
    cr.cairo_create.argtypes = [ctypes.c_void_p]
    cr.cairo_surface_write_to_png.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
    cr.cairo_destroy.argtypes = [ctypes.c_void_p]
    cr.cairo_surface_destroy.argtypes = [ctypes.c_void_p]

    class Rect(ctypes.Structure):
        _fields_ = [("x", ctypes.c_double), ("y", ctypes.c_double), ("width", ctypes.c_double), ("height", ctypes.c_double)]

    data = svg.encode()
    handle = lr.rsvg_handle_new_from_data(data, len(data), None)
    assert handle, "librsvg couldn't read the SVG"
    surface = cr.cairo_image_surface_create(0, w, h)  # CAIRO_FORMAT_ARGB32
    ctx = cr.cairo_create(surface)
    ok = lr.rsvg_handle_render_document(handle, ctx, ctypes.byref(Rect(0, 0, w, h)), None)
    assert ok, "librsvg couldn't render the SVG"
    cr.cairo_surface_write_to_png(surface, str(out).encode())
    cr.cairo_destroy(ctx)
    cr.cairo_surface_destroy(surface)


def draw_og() -> None:
    s = og_stamp()
    render_png(art.social_card(s["recipes"], s["mcp_tools"]), HERE / "og.png", 1200, 630)
    (HERE / "og.json").write_text(json.dumps(s) + "\n")


def previews(out: Path) -> None:
    """A still PNG of each diagram's last frame, for reviewing the art without a browser."""
    out.mkdir(parents=True, exist_ok=True)
    readme = (ROOT / "README.md").read_text()
    rows = [(plain(f), re.sub(r" \(.*\)$", "", plain(h)), plain(w)) for f, h, w in table(section(readme, "Security and privacy"))[1:]]
    for name, fn in [
        ("surfaces", art.surfaces_wide), ("surfaces-phone", art.surfaces_narrow), ("handoff", art.handoff_wide),
        ("handoff-phone", art.handoff_narrow), ("prose", art.prose_wide), ("prose-phone", art.prose_narrow),
        ("long", art.long_wide), ("long-phone", art.long_narrow), ("bench", art.bench_wide), ("bench-phone", art.bench_narrow),
        ("terminal", art.term_wide), ("terminal-phone", art.term_narrow), ("guards", art.guards_wide),
        ("guards-phone", art.guards_narrow), ("switchboard", lambda: art.switch_wide(rows)),
        ("switchboard-phone", lambda: art.switch_narrow(rows)),
    ]:  # fmt: skip
        svg = fn()
        w, h = (int(float(x)) for x in re.search(r'viewBox="0 0 ([\d.]+) ([\d.]+)"', svg).groups())
        scale = 2 if w < 500 else 1
        still = art.still(svg, w, h)
        still = still.replace(f'width="{w + 48}" height="{h + 48}"', f'width="{(w + 48) * scale}" height="{(h + 48) * scale}"', 1)
        render_png(still, out / f"{name}.png", (w + 48) * scale, (h + 48) * scale)
    render_png(art.social_card(len(RECIPES), len(MCP)), out / "og.png", 1200, 630)


# --- Build ---------------------------------------------------------------------------------------


def build(out: Path) -> None:
    readme = (ROOT / "README.md").read_text()
    ver = version()
    today = last_commit()
    if out.exists():
        shutil.rmtree(out)
    (out / "reference").mkdir(parents=True)
    shutil.copytree(HERE / "fonts", out / "fonts")
    for name in ("site.js", "og.png", "ry-ops.png"):
        shutil.copy(HERE / name, out / name)
    shutil.copy(HERE / "ry-ops.svg", out / "favicon.svg")
    (out / "index.html").write_text(landing(readme, ver, today))
    css = (HERE / "style.css").read_text()  # the reference and 404 pages draw no animated diagrams
    (out / "reference" / "index.html").write_text(reference_page(readme, ver, css, today))
    (out / "404.html").write_text(page_404(css))
    (out / "reference.json").write_text(
        json.dumps({"name": NAME, "version": ver, "site": SITE, "entries": ref_rows(readme)}, indent=1, ensure_ascii=False) + "\n"
    )
    (out / "llms.txt").write_text(llms_txt(readme))
    (out / "llms-full.txt").write_text(llms_full(readme, ver))
    (out / "site.webmanifest").write_text(manifest() + "\n")
    (out / "robots.txt").write_text(f"User-agent: *\nAllow: /\n\nSitemap: {SITE}sitemap.xml\n")
    urls = "".join(f"  <url><loc>{u}</loc><lastmod>{today}</lastmod></url>\n" for u in (SITE, SITE + "reference/"))
    (out / "sitemap.xml").write_text(
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        f'<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n{urls}</urlset>\n'
    )
    (out / ".nojekyll").write_text("")


if __name__ == "__main__":
    if sys.argv[1:] == ["--og"]:
        draw_og()
        print("drew", HERE / "og.png")
    elif sys.argv[1:2] == ["--previews"]:
        target = Path(sys.argv[2]) if len(sys.argv) > 2 else ROOT / "_previews"
        previews(target)
        print("drew previews in", target)
    else:
        target = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "_site"
        build(target)
        print("built", target)
