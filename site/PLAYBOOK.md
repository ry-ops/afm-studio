# ry-ops project site playbook

How this site is built, and the bar every ry-ops project site on GitHub Pages has to clear.

m0n0 was the first benchmark. proxmox-mcp-server, k3s-mcp-server, fortigate-mcp-server and
unifi-mcp-server each raised it, and each kept its own copy of this file, so the copies drifted
apart. This one merges all four checklists into one list and adds what AFM Studio's site raised.
Whichever site is newest is the benchmark for the next: copy this file, keep every line, and add
what your site raises under "What this site added".

## How this site works

- `site/build.py` writes the whole site into one folder (`_site` by default) with the Python
  standard library alone, so the workflow needs nothing but `python3`.
- Words come from `README.md`. Counts and names come from the Swift sources: the built-in recipes
  (`Sources/AFMKit/BuiltinRecipes.swift`), the MCP tools (`Sources/AFMServer/MCPTools.swift`),
  the CLI's help text (`Sources/afm/main.swift`) and the API's routes and models
  (`Sources/AFMServer/OpenAIServer.swift`). The numbers in the art come from
  `scripts/make-visuals.py`, which holds what real `afm` runs printed on an M1. If a README
  heading or a source shape the builder reads changes, the build fails with its name instead of
  shipping a gap.
- `site/style.css` (inlined into each page), `site/site.js` (optional, no dependencies),
  `site/art.py` (every diagram, the icons and the social card) and `site/fonts/` (self-hosted
  variable fonts with their OFL licences).
- Each diagram in `site/art.py` returns a wide and a narrow SVG. Its motion is written with a
  small `Timeline` (show, sweep, draw, grow, flash) that generates one set of keyframes per
  element; `art.css()` returns them inside `prefers-reduced-motion: no-preference`. An element's
  ordinary styles are its last frame, so nothing depends on the animation running.
- `site/og.png` is the social card. It shows counts but no version, so it only changes when the
  counts do. `python3 site/build.py --og` redraws it and stamps `site/og.json`; the tests fail
  when the stamp no longer matches.
- `python3 site/build.py --previews DIR` writes a still PNG of every diagram, wide and phone, to
  review the art without a browser. Both use `rsvg-convert` when it is installed and the librsvg
  and cairo libraries through `ctypes` when it isn't.
- `.github/workflows/pages.yml` runs `site/test_site.py` and the build on pull requests (download
  the `github-pages` artifact to look) and builds and deploys on pushes to `main`. Turn it on once
  in Settings > Pages > Build and deployment > Source: GitHub Actions.
- Look locally: `python3 site/build.py /tmp/site && python3 -m http.server -d /tmp/site`.

## Design rules (ry-ops.dev style)

- Palette: ivory `#f2f0e9`, paper `#faf9f5`, clay `#e6dfd2`, ink `#161514`, stone, hairline
  rules, one accent (`#d9442a`, `#ff6a4d` in dark). Dark mode follows the system; the header
  toggle overrides it and is remembered.
- Each site gets its own identity inside the family through its art, not its palette: proxmox has
  VM tiles, k3s hexagon pods, FortiGate a firewall's checkpoints, UniFi a network map. AFM Studio
  has a glowing on-device chip with four surfaces wired to it, and a second accent family (blue,
  violet, pink, amber) used only for the chip's glow and for matching extracted fields to the
  words they came from.
- Type: Schibsted Grotesk for text, Source Serif 4 for ledes and quotes, JetBrains Mono for labels
  and code. Self-hosted, `font-display: swap`, the main face preloaded.
- Structure from m0n0: numbered runs (`000 / …`), 1px rules, one idea per band, alternating ivory
  and paper bands.
- Copy is first person singular. ry-ops is one person: "I", never "we" or "our".

## Benchmark checklist

Each new site meets every line, or says in its pull request why a line doesn't apply.

**Brand**
- [ ] The ry-ops mark, copied unchanged from ry-ops.dev (`public/logo-black.svg` and `logo.png` in
      fabric-forge/blog), in the header linking to https://ry-ops.dev, in the footer with "ry-ops",
      and on the social card with "ry-ops.dev". It is drawn in `currentColor` so it follows the
      theme. A test checks both files' hashes.
- [ ] The mark is the favicon and (`ry-ops.png`, 512 px) the apple-touch icon and JSON-LD logo.
- [ ] ry-ops is the `Organization` in JSON-LD (`url` https://ry-ops.dev, `logo`, `sameAs` GitHub),
      and the author and publisher of the app, the source code and each page. `rel="author"` and
      `article:author` point at https://ry-ops.dev.
- [ ] llms.txt and llms-full.txt name ry-ops and link https://ry-ops.dev.
- [ ] Credit for upstream work (a fork's original author) and a trademark line when the project
      works with someone else's product.

**GitHub stars and sharing**
- [ ] Live star count from `api.github.com/repos/OWNER/REPO`, fetched in the browser with no
      token, cached in localStorage for an hour, in a slot whose width is reserved so nothing moves
      when the number arrives. If the API is unreachable the count is hidden and the button still
      works. Without JavaScript the button shows no empty slot.
- [ ] A "Star on GitHub" button in the header, in the hero and in the share row.
- [ ] Share links as plain intent URLs, nothing loaded until clicked: X, LinkedIn, Bluesky,
      Hacker News, Reddit, Copy link, and the native share sheet where the browser has one.
      No third-party scripts, widgets or trackers anywhere on the page.

**Motion and art**
- [ ] Original SVG art inline in the page, drawn with the page's CSS variables so it follows light
      and dark mode, telling a true story from the README (no invented features or numbers).
- [ ] The art's default styles are its final frame: with `prefers-reduced-motion`, the page's
      pause button, or a still render (the social card), every outcome is visible.
- [ ] A separate phone layout of every diagram, not a scaled-down desktop one.
- [ ] Every story band gets its own animated diagram, each with a phone layout.
- [ ] Motion has a purpose (a call travelling through checkpoints, a list arriving, a counter
      landing), pauses when off screen, and a visible "Pause motion" control stops all of it and
      is remembered.
- [ ] Numbers in the art come from the repository (a recorded run, the README's own graphics, the
      registry), and a test reads them from the same place.

**Interactive**
- [ ] One control that lets a reader try the project's main setting and see the result on the
      art, using the same data the code or README uses, with a test that the two match (proxmox:
      toolsets; FortiGate: read-only; UniFi: settings preview; k3s: switches; AFM Studio: which
      features talk to the network).
- [ ] A searchable reference page with kind filters, `?q=` deep links, a stable `id` on every
      row and the row highlighted when linked to.

**Answer engines (AEO)**
- [ ] Section headings are the questions people ask; the first paragraph under each answers it.
- [ ] One JSON-LD `@graph` per page with `@id`s that join up: WebSite, Organization, WebPage with
      BreadcrumbList, SoftwareApplication, SoftwareSourceCode, FAQPage and HowTo, plus
      CollectionPage with an ItemList on reference pages.
- [ ] The WebPage names what it is about (`mentions`, sibling ry-ops sites included) and which
      parts a voice assistant should read (`speakable`).
- [ ] FAQ answers are README passages, word for word, and a test checks each one. Write the
      questions people ask; take the answers from the docs, so the FAQ can't promise more.
- [ ] Every FAQ question is an `h3` on the page and every HowTo step has its own visible `id`.
- [ ] Every step-by-step section in the README becomes a HowTo.
- [ ] `llms.txt` (short, with links), `llms-full.txt` (everything in one file) and a JSON export of
      the reference data (`reference.json` here).
- [ ] Reference rows carry the facts a reader needs to act (here: options and defaults, what a
      recipe does with long input, required arguments, the command to run it).
- [ ] A desktop app is a `SoftwareApplication` with `operatingSystem`, `processorRequirements`,
      `softwareRequirements`, a free `Offer`, `downloadUrl` and `installUrl`. No App Store claim
      unless it is on the App Store.

**Search (SEO)**
- [ ] Unique title and description per page (description 50 to 160 characters), canonical URL,
      `robots` meta, `theme-color` for light and dark, Open Graph and Twitter tags with a 1200x630
      PNG card and its alt text.
- [ ] `sitemap.xml` with every page, `robots.txt` pointing at it, `.nojekyll`, a `404.html`
      marked `noindex` whose links work from any path, and a `site.webmanifest`.
- [ ] Deep links: every section and every reference item has a stable `id`, with
      `scroll-margin-top` so the sticky header doesn't cover it.

**Security**
- [ ] A Content-Security-Policy meta on every page: scripts only from the site plus the hash of the
      one inline theme script, `connect-src` only `api.github.com` (for the star count), no
      objects, no forms. A test checks the hash matches the script.
- [ ] The Pages workflow pins every action to a commit SHA, reads only `contents` except in the
      deploy job, and a test checks the pins.

**Quality**
- [ ] Generated from the repository, with a test that fails when the site and the repository
      disagree (version, summary, FAQ, steps, counts, social card stamp, links, anchors).
- [ ] The build is reproducible: dates come from the last commit, and a test builds twice and
      compares every file.
- [ ] Tests for no third-party `src`, page weight, one inline script, first-person copy, no
      placeholder text, no unrendered Markdown, and every class the art uses is styled.
- [ ] Accessible: skip link, landmarks, one `h1`, labelled SVG (`role="img"`, title, desc),
      visible focus, `type="button"` on every button, tables that stack on phones, nothing
      conveyed by colour alone.
- [ ] Fast: no framework, CSS inlined, one small deferred script, self-hosted fonts, no external
      requests before first paint.
- [ ] Desktop and phone screenshots in the pull request. Where the session has no browser, say so,
      render the diagrams' still frames instead (`--previews`), and point at the `github-pages`
      artifact of the pull request's build.
- [ ] The Pages workflow builds on pull requests even before Pages is turned on (`configure-pages`
      runs only when deploying), so the first PR's build is a real check.
- [ ] **The footer's about text names Ryan and reads for people who don't write code.** It opens
      "Hi, I'm Ryan", says ry-ops is the name I make things under, says in plain words what the
      project does (and, where someone else makes the product it works with, that they don't make
      this one), and points to ry-ops.dev. No jargon: not "push to main", "drift", "repository",
      "README", "registry", "fork" or "in the open"; "rebuilds itself every time I make a change"
      says the same thing. Say "free" only where the project has an open licence. A test checks the
      name, ry-ops.dev and the banned words. (Carried over from m5stack-lab/Liner.)

## What the earlier sites added

- **proxmox-mcp-server over m0n0:** the ry-ops mark and links, live stars, Star buttons and share
  links; a generated reference page with its own ItemList; HowTo, BreadcrumbList,
  `llms-full.txt` and a JSON export; light and dark mode; CSS-driven SVG art with a designed still
  frame and a site-wide pause; a toolset picker; a PR build and a tested social card.
- **k3s-mcp-server:** FAQ answers checked word for word against the README; reference rows with the
  API call and permissions each tool needs; reproducible builds from the last commit's date.
- **fortigate-mcp-server:** an animated diagram per story band, each with a phone layout; the
  `Timeline` that generates keyframes; a read-only preview; `speakable`, `mentions` and a web
  manifest; `configure-pages` only when deploying.
- **unifi-mcp-server:** the Content-Security-Policy; a settings preview tested against the code; a
  terminal replay of a recorded run; a stdlib-only builder; view transitions; credit and trademark
  lines.

## What this site added

- One merged playbook: the union of all four sites' checklists in one file.
- An interactive "what leaves your Mac" switchboard built from the README's Security and privacy
  table. Each switch lights its line and the host it talks to, and a live status line says what
  would leave. A test checks every switch against the table.
- Replays of real runs: `afm bench` bars drawn at the speed they ran, an extraction whose fields
  light up the words they came from, a terminal replaying three recorded commands. All numbers
  come from `scripts/make-visuals.py`, which the tests read too.
- A reference generated from the Swift sources themselves (24 recipes with options and long-input
  handling, 15 MCP tools with required arguments, integration tools, every `afm --help` line, the
  API's routes and models, environment variables), filterable by kind.
- Eight animated diagrams, one per story band (surfaces, Claude handoff, structured output, long messages, speed,
  terminal, API guards, switchboard), each with its own phone layout.
- `--previews` renders every diagram's still frame, and the renderer falls back to librsvg through
  `ctypes` when `rsvg-convert` isn't installed.
- Bullets keep the README's own punctuation, and a test fails on any unrendered Markdown.
- Tests that every class the art uses is styled, that every colour the art uses exists in the
  still palette, that the workflow's actions are pinned, and that the site names no Claude model.
- A `SoftwareApplication` for a desktop app: operating system, Apple silicon, software
  requirements, a free offer, download and install URLs, and no App Store claim.
