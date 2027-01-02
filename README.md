# AFM Studio

![AFM Studio: Apple's on-device model, reached from the app, the afm CLI, Claude over MCP and an OpenAI-compatible API, all on your Mac](docs/images/hero.svg)

**Apple's on-device foundation model, everywhere you work on a Mac.** A native SwiftUI app, a command-line tool (`afm`), an MCP server, and a local OpenAI-compatible API. All of it is one Swift package with no third-party dependencies, no accounts and no API keys.

![Recipes](docs/images/recipes.png)

The model is the roughly 3-billion-parameter model behind Apple Intelligence. It runs on the Mac itself. It's free and works offline, and what you send the model stays on your Mac. Two features use the network on purpose, and each one is off until you turn it on. [Security and privacy](#security-and-privacy) lists them.

## What's inside

| Surface | What it gives you |
| --- | --- |
| **AFM Studio app** | Chat with tools, 24 recipes, a structured-output builder, batch runs over folders, side-by-side comparisons, a token inspector, benchmarks, history, and a menu-bar quick-ask panel. |
| **`afm` CLI** | Pipe-friendly prompts, recipes, JSON extraction, resumable chats, token counts and benchmarks. |
| **MCP server** (`afm mcp`) | 15 tools that let Claude and other MCP clients hand text work to the on-device model. Files are processed locally with `path`, so their contents never enter the client's context. |
| **OpenAI-compatible API** (`afm serve`) | `/v1/chat/completions` on `127.0.0.1`, with streaming and `response_format: json_schema`. |

## Requirements

- A Mac with Apple silicon, running macOS 27.1 or later
- Apple Intelligence turned on in System Settings
- Command Line Tools for Xcode 27.0 or later, which include the macOS 27 SDK and Swift 6.2 or later
- Git, which comes with the Command Line Tools

You don't need the Xcode app. The Command Line Tools alone build, install and test everything.

Check which SDK you have:

```bash
xcrun --show-sdk-version   # needs 27.0 or later
```

If it prints 26.x or an error, install or update the Command Line Tools:

```bash
xcode-select --install                                                 # first install
softwareupdate --list                                                  # find the current label
sudo softwareupdate -i "Command Line Tools for Xcode 27.0-27.0"        # update
```

With an older SDK, the build fails with errors such as `cannot find 'LanguageModelError' in scope`.

Run `afm status` to check whether the model is ready.

## Install

```bash
git clone https://github.com/ry-ops/afm-studio.git ~/Projects/afm-studio
bash ~/Projects/afm-studio/scripts/build-app.sh --install
```

That builds the app and installs it as `/Applications/AFM Studio.app`, then links the `afm` command into `~/.local/bin`. The scripts work from any folder. If you cloned somewhere else, use that path instead.

```bash
bash ~/Projects/afm-studio/scripts/build-app.sh   # build only, into ~/Projects/afm-studio/build
bash ~/Projects/afm-studio/scripts/install.sh     # CLI only: links afm into ~/.local/bin
```

If you can't write to `/Applications`, `--install` uses `~/Applications` instead. An older copy in `~/Applications` goes to the Trash, and a running copy is quit first.

Builds work offline, since there is nothing to download. On launch, a copy installed in `/Applications` or `~/Applications` links `~/.local/bin/afm` to its bundled CLI. A copy opened from anywhere else, such as the build folder or a download, leaves the link alone.

### Upgrading from 0.2

Version 0.3.0 uses only Apple's on-device model. The Claude section and `afm claude`, the GitHub and Jev integrations, the six `gh-` recipes and the built-in terminal are gone. Your chats, history, settings and recipes still load. A recipe of your own that read GitHub now takes text like any other.

- **MCP.** An existing registration in Claude keeps working. AFM Studio no longer adds or updates one for you. See [MCP server](#mcp-server).
- **Saved keys.** Keys you gave an older version are still in your login Keychain. Delete the ones you no longer need:

```bash
security delete-generic-password -s dev.ry-ops.afm-studio.anthropic   # Anthropic key
security delete-generic-password -s dev.ry-ops.afm-studio.github     # GitHub token
security delete-generic-password -s dev.ry-ops.afm-studio.typesafe   # TypeSafe key
```

### Keep permissions across rebuilds

By default the app is ad-hoc signed, and every rebuild looks like a new program to macOS, so it can ask again for permissions you already gave, such as access to a folder. Run this once to give your builds a stable identity:

```bash
bash ~/Projects/afm-studio/scripts/make-signing-identity.sh
```

It creates a self-signed certificate named "AFM Studio Local Signing" in your login keychain and asks for your password once to trust it for code signing. `build-app.sh` and `install.sh` use it automatically from then on. The certificate works only on this Mac and can't publish or notarize apps. `--remove` deletes it.

### Updates

AFM Studio can tell you when a new release is out. Turn on **Check for updates once a day** in Settings > General, or run `afm update auto on`. When a newer release exists, an **Update available** button appears at the bottom of the sidebar. It shows the release notes and how to update your copy. You can also choose **AFM Studio > Check for Updates…** or run:

```bash
afm update check      # compare this copy with the latest release on GitHub
afm update auto on    # check once a day (off by default)
```

A check is one request to GitHub's releases API, and nothing about you or your use is sent. For a copy built from source, updating means `git pull --ff-only` and `bash scripts/build-app.sh --install`. For a downloaded copy, download the new zip. Installing with one click is next on the [roadmap](ROADMAP.md).

## macOS 27 and AFM 3

In 2026 Apple announced its third generation of foundation models, AFM 3, alongside macOS 27. AFM Studio requires macOS 27.1 or later and builds with the macOS 27 SDK. Here is what changed.

- **Custom adapters are gone.** The macOS 27 SDK removes the API for loading `.fmadapter` files, and it has no replacement. AFM Studio dropped the `--adapter` flag, the adapter line in `afm status` and the Model pane's adapter card. Settings saved by an older version still load, and any adapter path in them is ignored.
- **Apple ships its own `fm` command.** macOS 27 adds a command-line tool named `fm`. AFM Studio's command stays `afm`, so the two don't collide.
- **Views use `@ViewState`, not `@State`.** The macOS 27 SDK turns `@State` into a macro whose plugin ships with Xcode but not with the Command Line Tools. `@ViewState` is an alias for the same property wrapper, so the app builds with either toolchain. Use it in new views.
- **Errors use the new framework types.** macOS 27 reports model failures as `LanguageModelError` instead of `GenerationError`. AFM Studio maps the new types, so its messages and fix hints are back, and chats again summarize older turns when the context fills up.
- **Not yet supported.** The macOS 27 framework also adds the Private Cloud Compute model, Dynamic Profiles and an Evaluations framework. They aren't in AFM Studio yet. The [roadmap](ROADMAP.md) covers them.

## The app

![Structured output](docs/images/structured.png)

- **Chat:** streaming replies with tool calls shown inline. The model warms up as soon as you start typing, so the first token arrives sooner. Date and time and an exact calculator are on by default. System info, reading files in your home folder, listing folders and fetching a web page are opt-in. Chats are saved, and they appear in the sidebar whether you started them in the app, in Terminal or over MCP. When the 4,096-token context fills up, older turns are summarized automatically. A message too long for the context, such as a pasted transcript, is read in parts: the model works out what you're asking, takes notes on each part, and answers from the notes. While it reads, a card in the conversation shows the message's size, how many parts, a progress bar, the time so far and an estimate of the time left, with a Stop button that puts your message back in the box. The estimate starts from typical speeds and adjusts as parts finish. A line after the answer says how many parts were read and how long it took. Follow-up questions work from the same notes. Expect about a minute and a half for 10,000 tokens. `afm chat` prints the same steps as text.
- **Images in chat:** add up to four pictures to a message with the photo button, by dropping them on the chat, or with **Paste Image**. Ask what's in a photo, or get the total from a receipt. See [Images](#images).
- **Sell an Item:** the first entry under **Skills** in the sidebar gets photos ready for eBay or another store. Drop in up to 24 photos. Each item is cut out onto white, and its light is improved, with before and after side by side. Serial numbers, product keys and barcodes are covered when they're found. Some can be missed, so check each photo and drag over anything else you want hidden. Mark a photo that shows a flaw, and its background, light and color stay as they are. Saving makes a new folder of numbered JPEGs, at most 1600 pixels on a side and without location or camera data. Your originals aren't changed. Photos you haven't saved are gone when you quit. Writing the listing text is next on the [roadmap](ROADMAP.md).
- **Recipes:** summarize, key points, ask-the-document, rewrite, proofread, translate, draft from notes, redact, sentiment, classify, entities, action items, meeting notes, tags, quiz, explain an error, commit messages and more. Redact hides names, addresses, emails, phone numbers and ID numbers behind placeholders such as `[Person 1]`. The model only finds them, and AFM Studio makes the replacements, so nothing else in the text changes. Explain an error reads a log from the end, where the error usually is, and suggests only checks that change nothing. Summary lengths are kept: a short summary has at most 5 bullets or 3 sentences, and a medium one at most 10 or 6, even for long documents. Inputs longer than the context are split on paragraph and sentence boundaries, run piece by piece, and combined. You can write your own recipes in the app or as JSON files.
- **Structured output:** build a schema with fields or paste JSON Schema, then watch valid JSON stream in. Apple's constrained decoding guarantees the result matches the schema. One click exports the schema as Swift `@Generable` code.
- **Batch:** drop files or folders, pick a recipe, then export the results as JSON Lines, CSV or Markdown.
- **Compare:** run one prompt with several sampling settings at once.
- **Tokens:** exact counts from the on-device tokenizer, measured against the context window.
- **Benchmark:** time to first token and tokens per second on your Mac, charted.
- **History:** every run from every surface, stored only on this Mac.
- **Model:** availability, capabilities and supported languages.
- **Menu bar:** ask a question, or summarize, proofread, rewrite or translate whatever is on the clipboard.

## The CLI

![afm in a terminal: the calculator tool, a sentiment recipe and JSON extraction](docs/images/terminal.svg)

```bash
afm "Explain DNS like I'm new to networking"
git diff | afm run commit-message
afm run summarize -f report.md -p style="an executive summary"
pbpaste | afm run translate -p language=Japanese
afm extract --fields "vendor:string, total:number, items:[string]" < receipt.txt
afm --tool safe "What's 17.5% of 2,340, and what day is it?"
afm -i receipt.jpg "What did I spend the most on?"
afm extract -i receipt.jpg --fields "shop:string, total:number"
afm chat --session ideas          # resumable; /help inside for commands
afm tokens -f big-file.txt
afm bench
afm recipes                       # lists recipes and their -p parameters
```

Streaming is on by default in a terminal. Add `--json` for machine-readable output and `--stats` for timing and token counts. `afm --help` lists everything.

## Images

The on-device model can look at pictures. PNG, JPEG, HEIC, GIF, TIFF and WebP files work, up to four per message.

| Where | How |
| --- | --- |
| App | The photo button in a chat, drag and drop, or **Paste Image** |
| CLI | `--image PATH` (or `-i`) with `afm`, `afm extract` and `afm chat`, or `/image PATH` inside a chat |
| MCP | `image_paths` on `afm_generate`, `afm_structured` and `afm_chat` |
| API | `image_url` content with a base64 `data:` URL. Web addresses are refused, because the server never downloads anything. |

On its own, the model makes up small text in a picture. So AFM Studio first reads the text with Apple's Vision framework, also on this Mac, and gives the model both. Still check numbers and small details. The text reader knows only Latin letters. For other scripts the model relies on the picture alone, and quotes them less exactly.

A picture uses roughly 150 to 200 tokens of the context, plus the text found in it. Pictures are redrawn before use, at most 2,048 pixels on the longer side, which drops metadata such as where a photo was taken. A chat keeps its pictures in AFM Studio's data folder so you can come back to it. Deleting or clearing the chat deletes them. The run history stores only their names.

Recipes and batch runs don't take images yet.

## MCP server

`afm mcp` is a Model Context Protocol server. It lets Claude Code, Claude Desktop and other MCP clients hand text work to the on-device model. Register it yourself; AFM Studio doesn't change other apps' settings. The app's CLI & API pane shows the same commands to copy.

```bash
claude mcp add --scope user afm -- ~/.local/bin/afm mcp   # Claude Code
afm mcp config                                            # the same, plus the JSON for Claude Desktop and other clients
```

| Tool | What it does |
| --- | --- |
| `afm_summarize`, `afm_ask_document` | Summarize text or a file, or answer a question from it. Long inputs are chunked. |
| `afm_extract`, `afm_structured` | JSON that matches `fields` shorthand or a JSON Schema. |
| `afm_classify`, `afm_tag` | Pick a label from your list, or tag topics with Apple's content-tagging model. |
| `afm_rewrite`, `afm_proofread`, `afm_translate` | Text transformations. |
| `afm_generate`, `afm_chat` | Free-form prompts and saved multi-turn chats. |
| `afm_recipes`, `afm_run_recipe` | Run any recipe, including your own. |
| `afm_count_tokens`, `afm_status` | Tokenizer and model status. The status names the build the server is running, which can lag the installed app until the client reconnects. |

`afm_generate`, `afm_structured` and `afm_chat` also take `image_paths`, with the same folder limits as `path`.

Most tools accept `path` instead of `text`. With `path`, Claude can have a 50-page file summarized without reading it into its own context. File access is limited to your home folder. Set `AFM_ALLOWED_PATHS` (colon-separated) to allow other folders. Known key and credential files are refused, wherever they are. [Security and privacy](#security-and-privacy) lists them.

`afm_chat` keeps its own conversations. Claude can continue only chats it started, never ones from the app or Terminal. Its chats never get the file or web tools.

## OpenAI-compatible API

```bash
afm serve --port 11535            # or toggle it in the app's CLI & API pane
```

```python
from openai import OpenAI
client = OpenAI(base_url="http://127.0.0.1:11535/v1", api_key="unused")
r = client.chat.completions.create(model="apple-foundation-model",
                                   messages=[{"role": "user", "content": "Hello!"}])
```

The server offers three models. `apple-foundation-model` uses the default guardrails. `apple-foundation-model-permissive` uses looser guardrails for transforming your own text. `apple-foundation-model-tagging` uses Apple's content-tagging model.

It supports `stream`, `temperature`, `top_p`, `seed`, `max_tokens`, and `response_format` with `json_schema` or `json_object`. With `json_object`, any Markdown code fence the model puts around the JSON is removed, so the reply parses as is. Messages can include [images](#images). It also serves `GET /afm/recipes` and `POST /afm/recipes/{id}`.

The server listens only on `127.0.0.1`. Web pages from other sites can't use it:

- **Host check.** It answers only requests addressed to `127.0.0.1` or `localhost`. That stops DNS rebinding, where a website points its own name at your Mac.
- **Origin check.** It refuses requests from web pages served by any other site, and it sends no CORS headers.
- **JSON only.** `POST` bodies must be sent as `Content-Type: application/json`. Browsers can't send that cross-site without asking first, and the server refuses to answer. With `curl`, add `-H 'Content-Type: application/json'`.
- **Request timeout.** A client has 30 seconds to send its whole request, so stalled connections can't use up the 32 connection slots. Long responses and streams aren't cut off.

Any program running as you on this Mac can still call the server. Add `--token <secret>` to require `Authorization: Bearer <secret>`. Clients then pass the secret as their API key.

```bash
afm serve --port 11535 --token "$(openssl rand -hex 16)"
```

## Know the model

![An email turned into typed JSON: each field lights up the words it came from](docs/images/prose-to-json.svg)

- **Good at:** summaries, extraction, classification, tagging, rewriting, short drafts, and translation in 15 languages (24 locales).
- **Not good at:** world knowledge, multi-step math, long reasoning and writing code. Treat its output as a draft. The calculator tool exists because the model alone gets arithmetic wrong.
- **Context:** 4,096 tokens for instructions, prompt and reply combined. AFM Studio works around this with chunking and chat compaction.
- **Guardrails:** Apple's safety filter sometimes blocks harmless prompts. The permissive mode, `--permissive`, helps when you're transforming text you supplied.
- **Speed:** about half a second to the first token, then roughly 40 tokens a second on an M1. Run `afm bench` to measure your Mac. Replies too short to time show a dash instead of a speed.

![afm bench results drawn at their real speed](docs/images/bench.svg)

The animations above are drawn by `scripts/make-visuals.py` from real `afm` runs. Run it again after capturing new output.

## Security and privacy

**What leaves your Mac.** Prompts to the on-device model never do. Two features use the network, and each one starts off:

| Feature | Talks to | Turned on by |
| --- | --- | --- |
| Fetch web page tool | the URL the model picks | each chat, or `--tool fetch_url` |
| Update checks | `api.github.com` (latest release only) | Settings > General, `afm update auto on`, or checking by hand |

**Files the model and MCP clients can't read.** The file tools and the MCP `path` argument read only from your home folder and any `AFM_ALLOWED_PATHS` folders. Inside those, these are always refused. The list covers common tools, not every one, so keep other secrets out of files you hand to the model:

- **Folders:** `~/.ssh`, `~/.gnupg`, `~/.aws`, `~/.azure`, `~/.kube`, `~/.docker`, `~/.config/gh`, `~/.config/gcloud`, `~/.config/op`, `~/.config/hub`, `~/.config/github-copilot`, `~/.config/sops`, `~/.config/rclone`, `~/.config/doctl`, `~/.config/stripe`, `~/.claude`, `~/.codex`, `~/.gemini`, `~/.fly`, Wrangler's login folders, `~/.password-store`, `~/.terraform.d`, `~/Library/Keychains`, `~/Library/Cookies`, `~/Library/Mail`, `~/Library/Messages`, `~/Library/Safari`, the Chrome, Firefox, Brave and Edge profiles, Claude Desktop's settings, and AFM Studio's own data folder. Letter case doesn't matter: `~/.SSH` is refused too.
- **Files anywhere:** `.env` and `.env.*`, `.envrc`, `.dev.vars` and `.dev.vars.*`, `secrets.json`, `secrets.yaml`, `secrets.yml` and `secrets.toml`, `.htpasswd`, `.netrc`, `.npmrc`, `.pypirc`, `.git-credentials`, `.pgpass`, `.my.cnf`, `.claude.json`, `.vault-token`, `.terraformrc`, `credentials`, `credentials.json` and `credentials.toml` files, SSH private keys, and shell and database prompt history such as `.zsh_history`.
- **Extensions:** `.pem`, `.key`, `.p12`, `.pfx`, `.keychain`, `.keychain-db`, `.kdbx` and `.ovpn`.

**Web fetches stay on the public internet.** `fetch_url` refuses local and private addresses, and it checks every redirect too. That covers `localhost`, your home network, `.local` names and cloud metadata addresses. It also checks the address each connection actually reached, so a DNS server that answers with a public address and then a private one (DNS rebinding) gets nothing back. A page the model reads can't send it to your router or to local services. Set `AFM_FETCH_ALLOW_PRIVATE=1` if you want it to reach your own network.

**Tool combinations.** A chat with both a file tool and Fetch web page on gets a warning. A file or web page with hidden instructions could make the model read a file and send it to a website in a URL. Turn on both only when you trust everything the model will read.

**Local data.** Chats, history, recipes and settings are stored unencrypted in `~/Library/Application Support/AFMStudio`. History keeps the first 4,000 characters of each input. Turn history off in Settings, or set `AFM_NO_HISTORY=1`.

**Reporting a problem.** See [SECURITY.md](SECURITY.md).

## Environment variables

| Variable | What it does |
| --- | --- |
| `AFM_HOME` | Stores chats, recipes, history and settings in another folder. |
| `AFM_ALLOWED_PATHS` | Extra folders the file tools and MCP `path` may read, separated by colons. |
| `AFM_FETCH_ALLOW_PRIVATE` | Set to `1` to let `fetch_url` reach local and private addresses. |
| `AFM_NO_HISTORY` | Set to `1` to skip writing history. |
| `AFM_TRACE` | Set to `1` to log each model call's time and input and output sizes to stderr. |
| `AFM_DEBUG` | Set to `1` to print full underlying errors to stderr. |
| `AFM_INSTALL_DIR` | Where `scripts/install.sh` links `afm`. The default is `~/.local/bin`. |
| `NO_COLOR` | Turns off colored terminal output. |
| `AFM_SIGN_IDENTITY` | The code-signing identity the build scripts use. The default is `AFM Studio Local Signing`. |
| `AFM_SOURCE_PATH`, `AFM_SOURCE_BRANCH` | The checkout and branch `build-app.sh` records for Check for Updates. Set them when building from a git worktree. |

## Troubleshooting

- **Apple Intelligence is off.** Turn it on in System Settings > Apple Intelligence & Siri. Then run `afm status`.
- **The model is still preparing.** It downloads after Apple Intelligence is first turned on. Wait a few minutes and try again.
- **A harmless prompt is blocked.** Apple's guardrails sometimes misfire. Try `--permissive` when you're transforming your own text.
- **"The on-device model hit an internal error."** The framework sometimes fails this way during long runs of back-to-back requests. Recipes retry once on their own. If it still fails, wait a moment and run it again.
- **The input is larger than the context window.** The model has 4,096 tokens in total. Use a recipe, which chunks long input, or check the size with `afm tokens`.
- **macOS asks for a permission again after rebuilding.** Each ad-hoc build is a new program to macOS. Run `scripts/make-signing-identity.sh` once and rebuild. See [Keep permissions across rebuilds](#keep-permissions-across-rebuilds).
- **Claude doesn't list the afm tools.** Run `claude mcp get afm`. If it isn't registered, run `afm mcp config` and use the command it prints. Then restart Claude Code or Claude Desktop.
- **The API server answers with 403 or 415.** Use `127.0.0.1` or `localhost` in the URL, and send `Content-Type: application/json`.
- **`fetch_url` says an address is private.** That's the network guard. Set `AFM_FETCH_ALLOW_PRIVATE=1` if you meant to reach your own network.

## Uninstall

```bash
claude mcp remove afm --scope user         # the registration in Claude Code; for Claude Desktop, delete "afm" from its config
rm -rf /Applications/"AFM Studio.app" ~/Applications/"AFM Studio.app" ~/.local/bin/afm ~/.local/share/afm-studio
rm -rf ~/Library/Application\ Support/AFMStudio            # chats, history, recipes and settings
defaults delete dev.ry-ops.afm-studio                      # window positions
bash ~/Projects/afm-studio/scripts/make-signing-identity.sh --remove   # the local signing certificate, if you made one
```

## Project layout

```
Sources/AFMKit       engine: generation, schemas, tools, recipes, chunking, chats, updates
Sources/AFMServer    MCP stdio server and OpenAI-compatible HTTP server
Sources/afm          the CLI
Sources/AFMStudio    the SwiftUI app
Tests/SelfTest       self-test (swift run afm-selftest)
scripts/             app bundle, install, signing identity, release and icon scripts, and make-visuals.py for the README animations
docs/images/         screenshots and the animated SVGs
```

```bash
swift build
swift run afm-selftest            # unit checks, plus a live model check when Apple Intelligence is available
swift run afm-selftest --offline  # skip the live check
```

The self-test is a plain executable because Swift Testing doesn't run under the Command Line Tools alone. It needs no Xcode. Every pull request builds the app and runs the offline checks on GitHub's macOS 27 runner.

`scripts/release.sh` makes the zip for a release: signed with a Developer ID certificate, notarized by Apple and stapled. The setup steps are at the top of the script, and `--check` tells you whether your Mac is ready. It never publishes anything.

Data such as chats, recipes, history and settings lives in `~/Library/Application Support/AFMStudio`. Set `AFM_HOME` to use a different folder.

## License

AFM Studio is released under the [MIT License](LICENSE).
