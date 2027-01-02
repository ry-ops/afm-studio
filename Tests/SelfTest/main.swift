// Self-test for AFMKit and AFMServer. Runs with only the Command Line Tools installed:
//   swift run afm-selftest            (unit checks plus a live model check when available)
//   swift run afm-selftest --offline  (skip the live model check)
import Foundation
import CoreText
import FoundationModels
import ImageIO
import AFMKit
import AFMServer

var passed = 0
var failed: [String] = []
var current = ""

func check(_ ok: @autoclosure () throws -> Bool, _ what: String, line: Int = #line) {
    do {
        if try ok() { passed += 1 } else { failed.append("\(current): \(what) (line \(line))") }
    } catch {
        failed.append("\(current): \(what) threw \(error) (line \(line))")
    }
}

func checkThrows(_ what: String, line: Int = #line, _ op: () throws -> Void) {
    do { try op(); failed.append("\(current): \(what) should have thrown (line \(line))") } catch { passed += 1 }
}

@MainActor func suite(_ name: String, _ body: () async throws -> Void) async {
    current = name
    let before = failed.count
    do { try await body() } catch { failed.append("\(name): threw \(error)") }
    print((failed.count == before ? "✓ " : "✗ ") + name)
}

let home = FileManager.default.temporaryDirectory.appendingPathComponent("afm-selftest-\(getpid())")
setenv("AFM_HOME", home.path, 1)

await suite("Calculator") {
    check(try Calculator.evaluate("2 + 3 * 4") == 14, "precedence")
    check(try Calculator.evaluate("(2 + 3) * 4") == 20, "parentheses")
    check(try Calculator.evaluate("2 ^ 10") == 1024, "power")
    check(try Calculator.evaluate("-2^2") == -4 && Calculator.evaluate("(-2)^2") == 4, "a sign applies after a power")
    check(try Calculator.evaluate("2^-1") == 0.5 && Calculator.evaluate("2^3^2") == 512 && Calculator.evaluate("3 * -2") == -6, "negative powers, power towers and signed factors")
    check(try Calculator.evaluate(String(repeating: "(", count: 50) + "7" + String(repeating: ")", count: 50)) == 7, "nested parentheses")
    checkThrows("very deep nesting is refused, not a crash") { _ = try Calculator.evaluate(String(repeating: "(", count: 100_000) + "1") }
    checkThrows("a very long run of signs is refused, not a crash") { _ = try Calculator.evaluate(String(repeating: "-", count: 100_000) + "1") }
    check(try Calculator.evaluate("-3 + sqrt(16)") == 1, "unary and functions")
    check(try Calculator.evaluate("1,250 * 2") == 2500, "thousands separators")
    check(try Calculator.evaluate("17.5% of 2340") == 409.5, "percent of")
    check(try Calculator.evaluate("200 * 15%") == 30, "trailing percent")
    check(try Calculator.evaluate("10 % 3") == 1, "modulo")
    check(abs(try Calculator.evaluate("$86.40 times 0.18") - 15.552) < 1e-9, "words and currency")
    checkThrows("division by zero") { _ = try Calculator.evaluate("1 / 0") }
    checkThrows("dangling operator") { _ = try Calculator.evaluate("2 +") }
    checkThrows("unknown function") { _ = try Calculator.evaluate("foo(2)") }
}

await suite("JSON Schema") {
    let s = try JSONSchemaConverter.jsonSchema(fromFields: "name:string, age:int, tags:[string], mood:enum(happy|sad), note:string?")
    let props = s["properties"] as! [String: Any]
    check(props.count == 5, "five fields")
    check((s["required"] as! [String]) == ["name", "age", "tags", "mood"], "optional marker")
    check(((props["mood"] as! [String: Any])["enum"] as! [String]) == ["happy", "sad"], "enum values")
    checkThrows("unknown type") { _ = try JSONSchemaConverter.jsonSchema(fromFields: "x:color") }

    let nested = ##"{"type":"object","title":"Order","properties":{"id":{"type":"integer","minimum":1},"items":{"type":"array","maxItems":3,"items":{"type":"object","properties":{"sku":{"type":"string"},"qty":{"type":"integer"}},"required":["sku","qty"]}},"status":{"type":"string","enum":["open","shipped"]},"ref":{"$ref":"#/$defs/Ref"}},"required":["id","items","status"],"$defs":{"Ref":{"type":"object","properties":{"code":{"type":"string"}}}}}"##
    let schema = try JSONSchemaConverter.schema(fromJSON: nested)
    let encoded = String(decoding: try JSONEncoder().encode(schema), as: UTF8.self)
    check(encoded.contains("shipped") && encoded.contains("sku"), "nested schema converts")

    for r in Recipe.builtins where r.schema != nil {
        check((try? JSONSchemaConverter.schema(fromJSON: Recipe.render(r.schema!, r.defaults()))) != nil, "recipe \(r.id) schema compiles")
    }

    let ordered = try JSONSchemaConverter.schema(fromJSON: #"{"type":"object","properties":{"b":{"type":"string"},"a":{"type":"integer"}},"x-order":["b","a"]}"#)
    let content = GeneratedContent(kind: .structure(properties: ["a": GeneratedContent(kind: .number(1)), "b": GeneratedContent(kind: .string("x"))], orderedKeys: ["a", "b"]))
    let out = JSONRender.pretty(SchemaOrder(ordered)!.apply(content))
    check(out.range(of: "\"b\"")!.lowerBound < out.range(of: "\"a\"")!.lowerBound, "schema key order restored")
}

await suite("Text utilities") {
    let text = (1...60).map { "Paragraph \($0). " + String(repeating: "Words go here. ", count: 20) }.joined(separator: "\n\n")
    let chunks = Chunker.split(text, maxChars: 2000)
    check(chunks.count > 1, "splits long text")
    check(chunks.allSatisfy { $0.count <= 2000 }, "chunks respect the limit")
    check(chunks.joined().components(separatedBy: "Paragraph ").count - 1 == 60, "no paragraph lost")

    let merged = JSONMerge.merge([#"{"people":["Ann"],"summary":""}"#, #"{"people":["Ann","Bo"],"summary":"Hi"}"#])
    check(merged.contains("Bo") && merged.components(separatedBy: "Ann").count == 2 && merged.contains("Hi"), "JSON merge")
    let capped = JSONMerge.merge([#"{"tags":["a","b","c"]}"#, #"{"tags":["d","e","f"]}"#],
                                 schema: #"{"type":"object","properties":{"tags":{"type":"array","maxItems":4,"items":{"type":"string"}}}}"#)
    check(capped.contains("\"d\"") && !capped.contains("\"e\""), "merged arrays keep the schema's maxItems")
    let nested = JSONMerge.merge([#"{"q":[{"t":["x","y"]}]}"#],
                                 schema: #"{"type":"object","properties":{"q":{"type":"array","items":{"type":"object","properties":{"t":{"type":"array","maxItems":1}}}}}}"#)
    check(nested.contains("x") && !nested.contains("y"), "maxItems applies inside array items")

    check(Recipe.render("{{labels}} / {{labels_json}}", ["labels": "a, b ,c"]) == #"a, b ,c / ["a","b","c"]"#, "template rendering")
    // Dictionary order changes from run to run, so one pass isn't proof: use enough values to make a repeat pass unlikely.
    let echo = Dictionary(uniqueKeysWithValues: (0..<12).map { ("k\($0)", "{{k\(($0 + 1) % 12)}}") })
    check(Recipe.render("{{k0}}{{k5}}{{k11}}", echo) == "{{k1}}{{k6}}{{k0}}", "placeholders inside a value are left alone")
    check(Recipe.render("{{{x}}} {{nope}} {{ {{x}}", ["x": "1"]) == "{1} {{nope}} {{ 1", "unknown placeholders and stray braces are kept")
    let twice = Recipe(id: "t", title: "T", summary: "", instructions: "", params: [RecipeParam(key: "a", label: "A", defaultValue: "1"), RecipeParam(key: "a", label: "A", defaultValue: "2")])
    check(twice.defaults() == ["a": "1"], "a parameter listed twice doesn't crash")
    check(WebText.strip("<html><head><title>x</title></head><body><script>bad()</script><p>Hello &amp; welcome</p></body></html>") == "Hello & welcome", "HTML stripping")
    checkThrows("reading /etc is refused") { _ = try FileAccess.resolve("/etc/hosts") }
    checkThrows("path traversal is refused") { _ = try FileAccess.resolve("~/../../etc/hosts") }
    checkThrows("SSH keys are refused") { _ = try FileAccess.resolve("~/.ssh/id_ed25519") }
    checkThrows("SSH folder listing is refused") { _ = try FileAccess.resolve("~/.ssh") }
    checkThrows("AWS credentials are refused") { _ = try FileAccess.resolve("~/.aws/credentials") }
    checkThrows(".env files are refused") { _ = try FileAccess.resolve("~/code/app/.env.local") }
    checkThrows("private keys are refused") { _ = try FileAccess.resolve("~/certs/server.pem") }
    checkThrows("Claude Desktop config is refused") { _ = try FileAccess.resolve("~/Library/Application Support/Claude/claude_desktop_config.json") }
    checkThrows("blocked folders ignore case") { _ = try FileAccess.resolve("~/.SSH/config") }
    checkThrows("gh CLI token file is refused") { _ = try FileAccess.resolve("~/.Config/gh/hosts.yml") }
    checkThrows("cargo credentials are refused") { _ = try FileAccess.resolve("~/.cargo/credentials.toml") }
    checkThrows("browser profiles are refused") { _ = try FileAccess.resolve("~/Library/Application Support/Google/Chrome/Default/Login Data") }
    for path in ["~/code/app/.envrc", "~/code/app/.dev.vars", "~/code/app/.dev.vars.production", "~/code/app/secrets.yaml", "~/.zsh_history",
                 "~/.local/share/fish/fish_history", "~/.codex/auth.json", "~/.config/sops/age/keys.txt", "~/Library/Application Support/sops/age/keys.txt",
                 "~/Library/Preferences/.wrangler/config/default.toml", "~/.config/.wrangler/config/default.toml"] {
        checkThrows("\(path) is refused") { _ = try FileAccess.resolve(path) }
    }
    check((try? FileAccess.resolve("~/Documents/notes.txt")) != nil, "ordinary files still allowed")
    check((try? FileAccess.resolve("~/code/history.md")) != nil && (try? FileAccess.resolve("~/code/secrets.md")) != nil, "names that merely mention history or secrets are allowed")
    check((try? FileAccess.resolve("~/code/environment.md")) != nil, "names that merely contain env are allowed")

    check(ToolKind.riskWarning([.readFile, .fetchURL]) != nil, "file + fetch warns")
    check(ToolKind.riskWarning([.readFile, .calculator]) == nil, "file alone doesn't warn")
}

await suite("JSON fences") {
    check(JSONRender.unfenced("```json\n{\"a\": 1}\n```") == "{\"a\": 1}", "json fence removed")
    check(JSONRender.unfenced("Here you go:\n```\n[1, 2]\n```\nDone.") == "[1, 2]", "untagged fence with prose")
    check(JSONRender.unfenced("  {\"b\": true} ") == "{\"b\": true}", "no fence is trimmed only")
    check(JSONRender.unfenced("```json\n{\"c\": 3}") == "{\"c\": 3}", "unclosed fence")
}

await suite("Redaction") {
    let text = "Dana Ortiz (dana.ortiz@riverton.gov, 608-555-0142) met Lee Park at 12 Elm Street. Ortiz paid with 4111 1111 1111 1111. SSN 123-45-6789. Call +44 20 7946 0958. Meeting on 2026-10-25, order 1234567."
    let r = Redactor.redact(text, people: ["Dana Ortiz", "Lee Park", "Nobody Here"], addresses: ["12 Elm Street"])
    check(r.text.hasPrefix("[Person 1] ([Email 1], [Phone 1]) met [Person 2] at [Address 1]."), "names, email, phone and address replaced")
    check(r.text.contains("[Person 1] paid"), "a last name alone gets the full name's placeholder")
    check(r.text.contains("[Card 1]") && r.text.contains("[ID 1]") && r.text.contains("[Phone 2]"), "card, SSN and international phone replaced")
    check(r.text.contains("2026-10-25") && r.text.contains("order 1234567"), "dates and short numbers kept")
    check(r.counts["Person"] == 2, "a name not in the text is ignored")
    check(!Redactor.redact("Card 4111 1111 1111 1112", people: [], addresses: []).text.contains("[Card"), "a number failing the card checksum is kept")
    check(Redactor.redact("Same: a@b.co and A@B.CO", people: [], addresses: []).text == "Same: [Email 1] and [Email 1]", "one value keeps one placeholder")
    check(Redactor.redact("Hi Sam", found: "not json").text == "Hi Sam", "bad model output hides nothing and changes nothing")
    let internalError = NSError(domain: "FoundationModels.LanguageModelError", code: -1)
    check(AFMError.isTransientModelError(internalError) && AFMError.from(internalError).code == "model_internal", "the model's unnamed internal error gets a message")
    check(!AFMError.isTransientModelError(NSError(domain: NSCocoaErrorDomain, code: -1)), "other errors aren't treated as transient")
    let recipe = Recipe.builtins.first { $0.id == "redact" }
    check(recipe?.isStructured == false && recipe?.schema != nil, "redact answers in text though it uses a schema")
}

await suite("Prose cleanup") {
    check(TextCleanup.tidy("\"\"\"\nThey're here.\n\"\"\"") == "They're here.", "recipe quote delimiters removed")
    check(TextCleanup.tidy("```markdown\n# Title\n- a\n```") == "# Title\n- a", "markdown fence around the answer removed")
    check(TextCleanup.tidy("```md\n## Summary\nx\n```") == "## Summary\nx", "md fence removed")
    check(TextCleanup.tidy("```\n^v?\\d+$\n```\nMatches a version.") == "```\n^v?\\d+$\n```\nMatches a version.", "code fence with prose kept")
    check(TextCleanup.tidy("```swift\nlet a = 1\n```") == "```swift\nlet a = 1\n```", "code fence kept")
    check(TextCleanup.tidy("```markdown\nA\n```\nand\n```markdown\nB\n```") .hasPrefix("```markdown\nA"), "two separate fences kept")
    check(TextCleanup.tidy("  Plain answer.  ") == "Plain answer.", "plain text is trimmed only")
    check(TextCleanup.tidy("Subject: Hello\n\nDear Ryan,\nHi.", input: "Hi Ryan, hi.") == "Dear Ryan,\nHi.", "invented subject line dropped")
    check(TextCleanup.tidy("Subject: Hello\n\nHi.", input: "Subject: Hello\nhi") == "Subject: Hello\n\nHi.", "subject line from the input kept")
    let list = "Summary:\n- one\n  - detail\n- two\n* three\n1. four\n2) five\n- six\n\nTrailing note."
    check(TextCleanup.bulletCount(list) == 6, "top-level bullets and numbered items counted, sub-bullets not")
    check(TextCleanup.firstBullets(list, 2) == "Summary:\n- one\n  - detail\n- two", "first bullets kept with their header and sub-lines")
    check(TextCleanup.firstBullets(list, 10) == list, "a list within the limit is unchanged")
    check(TextCleanup.bulletCount("2026 was a year.\n-1 is negative.") == 0, "a year or a minus sign is not a bullet")
    let summarize = Recipe.builtins.first { $0.id == "summarize" }
    check(summarize?.bulletLimit(["length": "short", "style": "bullet points"]) == 5, "short summaries hold 5 bullets")
    check(summarize?.bulletLimit(["length": "detailed", "style": "bullet points"]) == nil, "detailed summaries have no bullet limit")
    check(summarize?.bulletLimit(["length": "short", "style": "a paragraph"]) == nil, "a paragraph has no bullet limit")
    check(summarize?.sentenceLimit(["length": "short", "style": "a paragraph"]) == 3, "short paragraph summaries hold 3 sentences")
    check(summarize?.sentenceLimit(["length": "short", "style": "bullet points"]) == nil, "bullets have no sentence limit")
    check(TextCleanup.droppingUnfinishedLine("- One.\n- Two is cut o") == "- One.", "a line cut off at the token limit is dropped")
    check(TextCleanup.droppingUnfinishedLine("- One.\n- Two.") == "- One.\n- Two.", "finished lines are kept")
    check(TextCleanup.droppingUnfinishedLine("Only a cut-off lin") == "Only a cut-off lin", "a lone line is kept")
    let prose = "AFM runs on device, e.g. on a Mac. It is free. It works offline! Does it need a key? No."
    check(TextCleanup.sentenceCount(prose) == 5, "sentences counted past an abbreviation")
    check(TextCleanup.firstSentences(prose, 2) == "AFM runs on device, e.g. on a Mac. It is free.", "first sentences kept whole")
}

await suite("Benchmark math") {
    check(GenerationResult(text: "Tokyo", seconds: 0.38, firstTokenSeconds: 0.3799, outputTokens: 2).tokensPerSecond == nil, "two-token reply isn't timed")
    check(GenerationResult(text: "", seconds: 3.0, firstTokenSeconds: 0.5, outputTokens: 101).tokensPerSecond == 40, "speed counts tokens after the first")
    let runs = [BenchRun(round: 1, task: "a", firstToken: 0.4, total: 0.4, outputTokens: 2, tokensPerSecond: 0),
                BenchRun(round: 1, task: "b", firstToken: 0.5, total: 3.0, outputTokens: 101, tokensPerSecond: 40),
                BenchRun(round: 1, task: "c", firstToken: 0.5, total: 1.0, outputTokens: 31, tokensPerSecond: 60)]
    check(Bench.decodeSpeed(runs) == 130.0 / 3.0, "overall speed weights by tokens, skips untimed runs")
}

await suite("CLI link") {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    check(CLILink.isInstalledApp(URL(fileURLWithPath: "/Applications/AFM Studio.app")), "/Applications copy relinks afm")
    check(CLILink.isInstalledApp(URL(fileURLWithPath: home + "/Applications/AFM Studio.app")), "~/Applications copy relinks afm")
    check(!CLILink.isInstalledApp(URL(fileURLWithPath: "/private/tmp/old/AFM Studio.app")), "a copy in a temp folder doesn't")
    check(!CLILink.isInstalledApp(URL(fileURLWithPath: home + "/Projects/afm-studio/build/AFM Studio.app")), "a build folder copy doesn't")
    check(CLILink.isInstalledApp(URL(fileURLWithPath: "/Applications/Tools/AFM Studio.app")), "a subfolder of Applications counts")
    check(!CLILink.isInstalledApp(URL(fileURLWithPath: "/ApplicationsX/AFM Studio.app")), "a look-alike folder doesn't")

    // Sandbox HOME so the real ~/.local/bin/afm is never touched.
    let realHome = ProcessInfo.processInfo.environment["HOME"]
    setenv("HOME", AFMPaths.root.appendingPathComponent("home").path, 1)
    defer { if let realHome { setenv("HOME", realHome, 1) } }
    try CLILink.link(to: "/x/old/afm")
    try CLILink.link(to: "/x/it's new/afm")
    check(try FileManager.default.destinationOfSymbolicLink(atPath: CLILink.path) == "/x/it's new/afm", "afm is relinked to the new copy")
    check(MCPSetup.claudeCodeCommand(cli: "/x/it's new/afm") == #"claude mcp add --scope user afm -- '/x/it'\''s new/afm' mcp"#, "the setup command quotes the path")
}

await suite("Long messages") {
    let short = LongMessage.ends("Summarize this, please.")
    check(short.head == "Summarize this, please." && short.tail.isEmpty, "a short message is all head")
    let long = "give me the highlights: " + String(repeating: "word ", count: 400) + "and list the dates."
    let e = LongMessage.ends(long)
    check(e.head.hasPrefix("give me the highlights") && e.head.count == LongMessage.endChars, "head keeps the start, where the request usually is")
    check(e.tail.hasSuffix("and list the dates.") && e.tail.count == LongMessage.endChars, "tail keeps the end")
    let ask = LongMessage.requestPrompt(head: e.head, tail: e.tail)
    check(ask.contains("give me the highlights") && ask.contains("list the dates"), "request prompt sees both ends")
    let notes = LongMessage.notesPrompt(part: "PART", index: 1, count: 3, request: "REQ")
    check(notes.contains("part 2 of 3") && notes.contains("PART") && notes.contains("REQ"), "notes prompt carries the part and the request")
    check(!notes.contains("give me the highlights"), "notes prompt doesn't quote the raw ends")
    check(LongMessage.join(["a", " b\n"]) == "Part 1:\na\n\nPart 2:\nb", "notes are joined in order")
    let final = LongMessage.finalPrompt(request: "REQ", notes: "N")
    check(final.hasPrefix("My request: REQ") && final.contains("N") && final.contains("without calling tools"), "final prompt leads with the request")
    check(!final.contains("It ended"), "final prompt doesn't quote the end of the message")

    let t0 = Date(timeIntervalSince1970: 1000)
    var pr = LongReadProgress(tokens: 20893, parts: 9, done: 0, stage: .request, started: t0, updated: t0, remaining: 100)
    check(pr.fraction == 0 && pr.status == "Working out what you're asking", "request stage")
    pr.stage = .reading; pr.done = 3
    check(pr.fraction == 0.3 && pr.status == "Reading part 4 of 9", "reading counts parts, with the answer as one more step")
    pr.stage = .answering; pr.done = 9
    check(pr.fraction == 0.9 && pr.status == "Writing the answer", "answering")
    check(pr.remaining(at: t0.addingTimeInterval(30)) == 70 && pr.remaining(at: t0.addingTimeInterval(500)) == 0, "remaining counts down and stops at zero")
    check(LongMessage.remaining(parts: 9, done: 0, measuredPerPart: nil, includeRequest: true) == 9 * 13 + 30 + 3, "first estimate uses the default speed")
    check(LongMessage.remaining(parts: 9, done: 4, measuredPerPart: 10) == 5 * 10 + 30, "later estimates use the measured speed")
    check(LongMessage.roughly(30) == "under a minute" && LongMessage.roughly(70) == "about a minute" && LongMessage.roughly(170) == "about 3 minutes", "rough durations")
    check(LongMessage.clock(48) == "48 s" && LongMessage.clock(167) == "2 min 47 s", "exact durations")
    check(LongMessage.summary(tokens: 20893, parts: 9, seconds: 167) == "Read this 20,893-token message in 9 parts in 2 min 47 s.", "summary line")

    check(ChatEngine.answerCap(room: 2200, promptTokens: 2000) == 1040, "the answer gets the room the prompt leaves")
    check(ChatEngine.answerCap(room: 2200, promptTokens: 2900) == nil, "no cap when too little is left to answer")

    let old = #"{"id":"00000000-0000-0000-0000-000000000001","role":"user","text":"hi","date":0,"tools":[]}"#
    let m = try JSONDecoder().decode(ChatMessage.self, from: Data(old.utf8))
    check(m.contextText == nil && m.modelText == "hi", "chats saved before contextText still load")
    var n = m; n.contextText = "notes"
    check(n.modelText == "notes" && n.text == "hi", "the model sees the notes, the person sees what they wrote")
    let round = try JSONDecoder().decode(ChatMessage.self, from: JSONEncoder().encode(n))
    check(round.contextText == "notes", "contextText is saved")
}

await suite("Updates") {
    check(SemVer("v0.2.0")! > SemVer("0.1.0")!, "newer minor wins")
    check(SemVer("0.10.0")! > SemVer("0.9.9")!, "numbers compare as numbers")
    check(SemVer("1.0.0-beta.2")! < SemVer("1.0.0")!, "pre-release sorts before release")
    check(SemVer("1.0.0-beta.10")! > SemVer("1.0.0-beta.2")!, "pre-release numbers compare as numbers")
    check(SemVer("1.0") == SemVer("1.0.0"), "missing parts count as zero")
    check(SemVer("latest") == nil && SemVer("1.x") == nil, "junk tags don't parse")
    let json = """
    {"tag_name":"v0.2.0","name":"AFM Studio 0.2.0","body":"Notes","html_url":"https://github.com/ry-ops/afm-studio/releases/tag/v0.2.0",
     "published_at":"2026-11-01T12:00:00Z","assets":[
       {"name":"AFM-Studio-0.2.0.zip","browser_download_url":"https://github.com/ry-ops/afm-studio/releases/download/v0.2.0/AFM-Studio-0.2.0.zip","size":5},
       {"name":"evil.zip","browser_download_url":"https://evil.example/evil.zip","size":1}]}
    """
    let r = try Updates.parse(Data(json.utf8))
    check(r.version?.description == "0.2.0" && r.publishedAt != nil, "parses the release")
    check(r.assets.map(\.name) == ["AFM-Studio-0.2.0.zip"] && r.appZip != nil, "keeps only downloads from this repo")
    let foreign = try Updates.parse(Data(#"{"tag_name":"v9.0.0","html_url":"https://evil.example/x"}"#.utf8))
    check(foreign.url == "https://github.com/ry-ops/afm-studio/releases/tag/v9.0.0", "replaces a release link that points elsewhere")
    check(Updates.status(for: r, current: SemVer("0.1.0")!) == .available(r), "newer release is offered")
    check(Updates.status(for: r, current: SemVer("0.2.0")!) == .upToDate(latest: "0.2.0"), "same version is up to date")
    check(Updates.status(for: nil) == .noReleases, "no releases yet")
    check(Updates.howToUpdate(r, source: "/tmp/it's here").contains("'/tmp/it'\\''s here'"), "source path is shell-quoted")
    check(AFMSettings().checkForUpdates == false, "update checks start off")
}

await suite("Model config") {
    // Settings written before adapters were removed still carry an adapterPath key.
    let legacy = #"{"guardrails":"permissive","useCase":"tagging","adapterPath":"/old/x.fmadapter"}"#
    let cfg = try? JSONDecoder().decode(ModelConfig.self, from: Data(legacy.utf8))
    check(cfg == ModelConfig(guardrails: .permissive, useCase: .tagging), "legacy settings with an adapter path still decode")
}

await suite("Error mapping") {
    // macOS 27 throws LanguageModelError. These codes drive chat compaction and the fix hints users see.
    let overflow = LanguageModelError.contextSizeExceeded(.init(contextSize: 4096, tokenCount: 5000, debugDescription: "too long"))
    check(AFMError.from(overflow).code == "context_exceeded", "context overflow")
    check(AFMError.from(overflow).message.contains("5000"), "context overflow names the token count")
    check(AFMError.from(LanguageModelError.guardrailViolation(.init(debugDescription: "unsafe"))).code == "guardrail", "guardrail violation")
    check(AFMError.from(LanguageModelError.rateLimited(.init(resetDate: nil, debugDescription: "slow down"))).code == "rate_limited", "rate limited")
    check(AFMError.from(SystemLanguageModel.Error.assetsUnavailable(.init(debugDescription: "downloading"))).code == "assets_unavailable", "assets unavailable")
    check(AFMError.from(LanguageModelSession.Error.concurrentRequests).code == "concurrent", "concurrent requests")
}

await suite("Network guard") {
    check(NetGuard.isPrivate([127, 0, 0, 1]), "loopback")
    check(NetGuard.isPrivate([10, 1, 2, 3]) && NetGuard.isPrivate([172, 20, 0, 1]) && NetGuard.isPrivate([192, 168, 1, 1]), "RFC 1918")
    check(NetGuard.isPrivate([169, 254, 169, 254]), "cloud metadata / link-local")
    check(NetGuard.isPrivate([100, 64, 0, 1]), "carrier-grade NAT")
    check(!NetGuard.isPrivate([8, 8, 8, 8]) && !NetGuard.isPrivate([172, 32, 0, 1]), "public IPv4")
    check(NetGuard.isPrivate([UInt8](repeating: 0, count: 15) + [1]), "IPv6 loopback")
    check(NetGuard.isPrivate([0xfe, 0x80] + [UInt8](repeating: 0, count: 14)), "IPv6 link-local")
    check(NetGuard.isPrivate([0xfd, 0x12] + [UInt8](repeating: 0, count: 14)), "IPv6 unique local")
    check(NetGuard.isPrivate([UInt8](repeating: 0, count: 10) + [0xff, 0xff, 192, 168, 0, 1]), "IPv4-mapped private")
    check(!NetGuard.isPrivate([0x26, 0x06, 0x47, 0x00] + [UInt8](repeating: 0, count: 11) + [1]), "public IPv6")
    checkThrows("localhost is refused") { try NetGuard.check(URL(string: "http://localhost:8080/")!) }
    checkThrows("127.0.0.1 is refused") { try NetGuard.check(URL(string: "http://127.0.0.1/")!) }
    checkThrows("metadata IP is refused") { try NetGuard.check(URL(string: "http://169.254.169.254/latest/meta-data")!) }
    checkThrows("bare hostnames are refused") { try NetGuard.check(URL(string: "http://router/")!) }
    checkThrows("IPv6 loopback is refused") { try NetGuard.check(URL(string: "http://[::1]/")!) }
    checkThrows("file URLs are refused") { try NetGuard.check(URL(string: "file:///etc/passwd")!) }
    check(NetGuard.bytes(ofAddress: "127.0.0.1") == [127, 0, 0, 1], "parses the connected IPv4 address")
    check(NetGuard.bytes(ofAddress: "fe80::1%en0").map(NetGuard.isPrivate) == true, "parses a scoped IPv6 address")
    check(NetGuard.bytes(ofAddress: "93.184.215.14").map(NetGuard.isPrivate) == false, "public connected address passes")
}

await suite("Servers") {
    let r = HTTPRequest.parse(Data("POST /v1/chat/completions HTTP/1.1\r\nHost: x\r\nContent-Length: 2\r\n\r\n{}".utf8))
    check(r?.method == "POST" && r?.path == "/v1/chat/completions", "HTTP parse")
    check(HTTPRequest.parse(Data("POST / HTTP/1.1\r\nContent-Length: 10\r\n\r\n{}".utf8)) == nil, "waits for full body")
    if case .invalid(400, _) = HTTPRequest.inspect(Data("POST / HTTP/1.1\r\nContent-Length: -5\r\n\r\nabc".utf8)) { passed += 1 } else { failed.append("Servers: negative Content-Length is rejected") }
    if case .invalid(400, _) = HTTPRequest.inspect(Data("POST / HTTP/1.1\r\nContent-Length: abc\r\n\r\n".utf8)) { passed += 1 } else { failed.append("Servers: non-numeric Content-Length is rejected") }
    if case .invalid(413, _) = HTTPRequest.inspect(Data("POST / HTTP/1.1\r\nContent-Length: 999999999999\r\n\r\n".utf8)) { passed += 1 } else { failed.append("Servers: huge Content-Length is rejected up front") }
    check(HTTPRequest.isLocalHost("127.0.0.1:11535") && HTTPRequest.isLocalHost("localhost") && HTTPRequest.isLocalHost("[::1]:11535"), "local Host headers")
    check(!HTTPRequest.isLocalHost("attacker.example") && !HTTPRequest.isLocalHost("127.0.0.1.attacker.example:11535"), "DNS-rebinding Host headers")
    check(HTTPRequest.isLocalOrigin(nil) && HTTPRequest.isLocalOrigin("http://localhost:3000"), "local or missing Origin")
    check(!HTTPRequest.isLocalOrigin("https://attacker.example") && !HTTPRequest.isLocalOrigin("null"), "foreign Origin")
    check(HTTPRequest.tokenMatches("Bearer s3cret", "s3cret") && !HTTPRequest.tokenMatches("Bearer s3cre", "s3cret") && !HTTPRequest.tokenMatches(nil, "s3cret"), "token check")

    final class Capture: @unchecked Sendable {
        var lines: [String] = []
        let lock = NSLock()
        func add(_ s: String) { lock.lock(); lines.append(s); lock.unlock() }
    }
    let cap = Capture()
    let server = MCPServer(output: cap.add)
    await server.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}"#)
    await server.handleLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
    await server.handleLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
    await server.handleLine(#"{"jsonrpc":"2.0","id":3,"method":"nope"}"#)
    await server.handleLine("not json")
    check(cap.lines.count == 4, "one reply per request, none for notifications")
    check(cap.lines[0].contains("2025-03-26"), "protocol version negotiated")
    let list = try JSONSerialization.jsonObject(with: Data(cap.lines[1].utf8)) as! [String: Any]
    let tools = (list["result"] as! [String: Any])["tools"] as! [[String: Any]]
    check(tools.count == 15, "15 MCP tools")
    check(tools.allSatisfy { ($0["inputSchema"] as? [String: Any])?["type"] as? String == "object" }, "tool schemas are objects")
    check(cap.lines[2].contains("-32601"), "unknown method error")
    check(cap.lines[3].contains("-32700"), "parse error")

    SessionStore.shared.save(ChatSessionRecord(id: "studio-private", title: "Private", source: "studio"))
    let before = cap.lines.count
    await server.handleLine(#"{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"afm_chat","arguments":{"session_id":"studio-private","message":"hi"}}}"#)
    check(cap.lines.count == before + 1 && cap.lines[before].contains("chat_not_shared"), "MCP can't continue a chat started in the app")
    let atStatus = cap.lines.count
    await server.handleLine(#"{"jsonrpc":"2.0","id":10,"method":"tools/call","params":{"name":"afm_status","arguments":{}}}"#)
    check(cap.lines.count == atStatus + 1 && cap.lines[atStatus].contains("server_started"), "afm_status says when the server started")
    check(AFMVersion.commit.isEmpty || cap.lines[atStatus].contains(AFMVersion.commit), "afm_status names the server's build when it has one")

    // A file that can't be read must be an error, not an answer made up without it.
    let atPath = cap.lines.count
    await server.handleLine(#"{"jsonrpc":"2.0","id":11,"method":"tools/call","params":{"name":"afm_structured","arguments":{"prompt":"Extract the total.","path":"~/.ssh/id_ed25519","fields":"total:number"}}}"#)
    check(cap.lines.count == atPath + 1 && cap.lines[atPath].contains("sensitive_path"), "afm_structured reports a path it can't read")
}

await suite("Saved recipes") {
    let book = RecipeBook()
    func mine(_ id: String, _ title: String) -> Recipe { Recipe(id: id, title: title, summary: "", instructions: "") }
    func titles() -> [String] { book.userRecipes().map(\.title).sorted() }
    try book.save(mine("my-recipe", "One"))
    checkThrows("a second recipe with the same ID is refused") { try book.save(mine("My-Recipe", "Two")) }
    check(titles() == ["One"], "the first recipe is kept")
    try book.save(mine("my recipe", "Three"))
    check(titles() == ["One", "Three"], "IDs that give the same file name get their own files")
    try book.save(mine("my-recipe", "One, edited"), replacing: "my-recipe")
    check(titles() == ["One, edited", "Three"], "editing updates the recipe in place")
    try book.save(mine("renamed", "Renamed"), replacing: "my-recipe")
    check(titles() == ["Renamed", "Three"], "changing the ID renames the recipe")
    checkThrows("renaming onto another recipe is refused") { try book.save(mine("my recipe", "Clash"), replacing: "renamed") }
    checkThrows("an empty ID is refused") { try book.save(mine("  ", "Blank")) }

    // A file added by hand, whose name isn't its ID.
    try JSONEncoder().encode(mine("by-hand", "By hand")).write(to: book.userDirectory.appendingPathComponent("downloaded (1).json"))
    try book.save(mine("by-hand", "By hand, edited"), replacing: "by-hand")
    check(titles() == ["By hand, edited", "Renamed", "Three"], "a recipe in a file with another name can be edited")
    for id in ["by-hand", "renamed", "my recipe"] { try book.delete(id) }
    check(titles().isEmpty, "recipes are deleted whatever their file is called")
}

/// A PNG with `text` drawn in black, on white or on a transparent background.
func picture(_ text: String, width: Int = 420, height: Int = 200, clear: Bool = false) -> Data {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    if !clear { ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height)) }
    let font = CTFontCreateWithName("Helvetica" as CFString, 24, nil)
    for (i, line) in text.components(separatedBy: "\n").enumerated() {
        ctx.textPosition = CGPoint(x: 20, y: height - 40 - i * 36)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])), ctx)
    }
    let out = NSMutableData()
    let dest = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
    return out as Data
}

func errorCode(_ op: () throws -> Void) -> String? {
    do { try op(); return nil } catch { return AFMError.from(error).code }
}

await suite("Images") {
    let png = picture("Harbor Hardware\nTotal 20.07")
    let img = try ImageInput(data: png, name: "receipt.png")
    check(img.cgImage.width == 420 && img.cgImage.height == 200, "a small image keeps its size")
    let big = try ImageInput(data: picture("x", width: 5000, height: 1000), name: "big.png")
    check(big.cgImage.width == 2048, "a large image is scaled down")
    let read = await img.recognizedText()
    check(read.contains("Harbor Hardware") && read.contains("20.07"), "Vision reads the text")
    let clear = await (try ImageInput(data: picture("Harbor Hardware", clear: true), name: "clear.png")).recognizedText()
    check(clear.contains("Harbor"), "dark text on a transparent background stays readable")
    check(errorCode { _ = try ImageInput(data: Data("not an image".utf8), name: "a.png") } == "bad_image", "a file that isn't an image")
    check(errorCode { _ = try ImageInput(dataURL: "https://example.com/a.png", name: "a") } == "remote_image", "web addresses are refused")
    check(errorCode { _ = try ImageInput(dataURL: "data:image/png;base64,@@@", name: "a") } == "bad_image", "a broken data URL")
    check(errorCode { _ = try ImageInput.load(paths: ["~/.ssh/id_ed25519"]) } == "sensitive_path", "secret files are refused as images")
    check(errorCode { _ = try ImageInput.load(paths: ["/etc/hosts"]) } == "forbidden", "images outside the home folder are refused")
    check(errorCode { try ImageInput.checkCount(5) } == "too_many_images", "at most four images")

    let url = "data:image/png;base64," + png.base64EncodedString()
    check(try OpenAIServer.images([["type": "text", "text": "hi"], ["type": "image_url", "image_url": ["url": url]]]).count == 1, "OpenAI image content")
    check(errorCode { _ = try OpenAIServer.images([["type": "input_audio"]]) } == "unsupported_content", "audio content is an error")
    check(try OpenAIServer.images("plain text").isEmpty, "text content has no images")

    let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","role":"user","text":"hi","date":0,"tools":[]}"#
    check(try JSONDecoder().decode(ChatMessage.self, from: Data(old.utf8)).images == nil, "messages saved before images still load")
    let store = SessionStore.shared
    check(store.imageURL("a", "../../settings.json").path.hasSuffix("/images/a/settings.json"), "an image name can't leave the chat's folder")
}

await suite("Deleted chats") {
    let store = SessionStore.shared
    let engine = ChatEngine(record: ChatSessionRecord(id: "to-delete", title: "Mine"))
    check(!engine.isDeleted, "a chat that was never saved isn't deleted")
    engine.update { $0.title = "Saved" }
    check(store.load("to-delete")?.title == "Saved", "a new chat is saved")
    let opened = ChatEngine.open(id: "to-delete")
    store.delete("to-delete")
    engine.update { $0.title = "Back again" }
    opened.reset()
    check(!store.exists("to-delete") && engine.isDeleted && opened.isDeleted, "an open chat doesn't come back after it's deleted")
}

await suite("API server limits") {
    check(OpenAIServer.validPort(11535) == 11535 && OpenAIServer.validPort(65535) == 65535, "ordinary ports")
    check([0, -1, 70000].allSatisfy { OpenAIServer.validPort($0) == nil }, "ports out of range are refused, not a crash")
    check(OpenAIServer.finishReason(tokens: 20, limit: 20) == "length", "an answer cut off by max_tokens says so")
    check(OpenAIServer.finishReason(tokens: 5, limit: 20) == "stop" && OpenAIServer.finishReason(tokens: 5000, limit: nil) == "stop", "a complete answer")
}

await suite("MCP cancellation") {
    final class Capture: @unchecked Sendable {
        private var stored: [String] = []
        private let lock = NSLock()
        func add(_ s: String) { lock.lock(); stored.append(s); lock.unlock() }
        var lines: [String] { lock.lock(); defer { lock.unlock() }; return stored }
    }
    let cap = Capture()
    let server = MCPServer(output: cap.add)
    // Hold the model, as a long generation would, so the next call has to wait for its turn.
    let (held, signal) = AsyncStream.makeStream(of: Void.self)
    let holder = Task { try await server.gate.serial { signal.finish(); try await Task.sleep(for: .seconds(60)) } }
    for await _ in held {}
    await server.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"afm_status","arguments":{}}}"#)
    check(cap.lines.count == 1 && !holder.isCancelled, "afm_status answers while the model is busy")

    let started = Date()
    let waiting = Task { await server.handleLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"afm_proofread","arguments":{"text":"helo"}}}"#) }
    try await Task.sleep(for: .milliseconds(500))
    await server.handleLine(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":"2"}}"#)
    try await Task.sleep(for: .milliseconds(100))
    await server.handleLine(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":2}}"#)
    await waiting.value
    check(Date().timeIntervalSince(started) < 30, "a cancelled call stops waiting")
    check(cap.lines.count == 1, "a cancelled call gets no reply")

    holder.cancel()
    _ = try? await holder.value
    let after = try await server.gate.serial { 7 }
    check(after == 7, "the model is free again after a cancelled run")
}

await suite("Settings") {
    // The app holds its settings in memory while the CLI edits the file.
    AFMSettings().save()
    let atLaunch = AFMSettings.load()
    var fromCLI = atLaunch
    fromCLI.checkForUpdates = true
    fromCLI.save()
    var inApp = atLaunch
    inApp.serverPort = 12000
    let merged = inApp.save(changedSince: atLaunch)
    check(merged.checkForUpdates, "saving in the app doesn't undo the CLI's change")
    check(merged == AFMSettings.load() && merged.serverPort == 12000, "the app's own change is saved")

    // Files written by 0.2.x, before the Claude, GitHub and Jev features were removed.
    let old = #"{"serverPort":12001,"historyEnabled":false,"claudeModel":"x","autoHookClaudeCode":true,"integrationPrefs":{"github":{"enabled":true,"chat":true,"claude":true}}}"#
    try Data(old.utf8).write(to: AFMPaths.settings)
    let loaded = AFMSettings.load()
    check(loaded.serverPort == 12001 && !loaded.historyEnabled, "0.2 settings still load")
    AFMSettings().save()

    var chat = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ChatSessionRecord(id: "old", title: "Old"))) as! [String: Any]
    chat["integrations"] = ["github"]
    check(try JSONDecoder().decode(ChatSessionRecord.self, from: JSONSerialization.data(withJSONObject: chat)).title == "Old", "0.2 chats still load")
    let recipe = #"{"id":"mine","title":"Mine","summary":"","symbol":"x","category":"GitHub","instructions":"i","template":"{{input}}","params":[],"source":{"kind":"github.search"}}"#
    check(try JSONDecoder().decode(Recipe.self, from: Data(recipe.utf8)).needsInput, "a 0.2 recipe that read GitHub now takes text")
}

/// The red, green and blue of one pixel, counted from the top left.
func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
    var p = [UInt8](repeating: 0, count: 4)
    let ctx = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
    return p.prefix(3).map(Int.init)
}

/// A blue photo with a red item, in the same place `mask` says.
func itemPhoto(_ width: Int, _ height: Int, item: CGRect) -> CGImage {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(red: 0.1, green: 0.2, blue: 0.8, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    ctx.setFillColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1); ctx.fill(item)
    return ctx.makeImage()!
}

func maskOf(_ width: Int, _ height: Int, x: Range<Int>, y: Range<Int>) -> PhotoMask {
    PhotoMask(width: width, height: height, pixels: (0..<width * height).map { x.contains($0 % width) && y.contains($0 / width) ? 255 : 0 })!
}

func turned(_ image: CGImage, quarters: Int) -> CGImage {
    let w = image.width, h = image.height, flat = quarters % 2 == 0
    let ctx = CGContext(data: nil, width: flat ? w : h, height: flat ? h : w, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.translateBy(x: CGFloat(ctx.width) / 2, y: CGFloat(ctx.height) / 2)
    ctx.rotate(by: CGFloat(quarters) * .pi / 2)
    ctx.draw(image, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
    return ctx.makeImage()!
}

await suite("Private codes") {
    func kinds(_ texts: String...) -> [PrivateCode.Kind] {
        PrivateCodes.match(texts.enumerated().map { PrivateCodes.Line($1, CGRect(x: 0.1, y: 0.8 - 0.3 * Double($0), width: 0.4, height: 0.04)) }).map(\.kind)
    }
    check(kinds("Serial No. ABC1234XYZ") == [.serial] && kinds("S/N: 99881") == [.serial] && kinds("Service Tag 7XK22") == [.serial], "labeled serial numbers")
    check(kinds("Product Key: AB1CD-EF2GH-IJ3KL-MN4OP-QR5ST") == [.productKey] && kinds("AB1CD · EF2GH · IJ3KL · MN4OP") == [.productKey], "product keys, with or without the label")
    check(kinds("Product No K1234", "MADE IN MEXICO", "INPUT 19.5V 3.33A", "HP ProDesk", "snack 12", "Aerial view 3").isEmpty, "ordinary label text is left alone")
    let label = PrivateCodes.Line("Serial No.", CGRect(x: 0.1, y: 0.5, width: 0.2, height: 0.04))
    let beside = PrivateCodes.Line("ABC1234", CGRect(x: 0.4, y: 0.5, width: 0.2, height: 0.04))
    let under = PrivateCodes.Line("ABC1234", CGRect(x: 0.1, y: 0.45, width: 0.2, height: 0.04))
    let far = PrivateCodes.Line("Model 5", CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.04))
    check(PrivateCodes.match([label, far, beside]).map(\.box) == [label.box, beside.box], "a value beside its label")
    check(PrivateCodes.match([label, far, under]).map(\.box) == [label.box, under.box], "a value under its label")
    check(PrivateCodes.match([label, far]).count == 1, "a value far from the label isn't taken")

    // The text is at the top left of an upright picture, and moves as the picture turns.
    let upright = try ImageInput(data: picture("Serial No. ABC1234XYZ", width: 800, height: 600), name: "label.png").cgImage
    for (quarters, place) in [CGPoint(x: 0.17, y: 0.945), CGPoint(x: 0.055, y: 0.17), CGPoint(x: 0.83, y: 0.055), CGPoint(x: 0.945, y: 0.83)].enumerated() {
        let codes = try PrivateCodes.find(in: turned(upright, quarters: quarters))
        check(codes.contains { $0.kind == .serial && $0.box.insetBy(dx: -0.02, dy: -0.02).contains(place) }, "a serial number turned \(quarters * 90)°, found \(codes.map(\.box))")
    }
}

await suite("Listing photos") {
    let mask = maskOf(200, 100, x: 60..<100, y: 20..<80)
    check(mask.bounds.map { abs($0.minX - 0.3) < 0.001 && abs($0.minY - 0.2) < 0.001 && abs($0.width - 0.2) < 0.001 && abs($0.height - 0.6) < 0.001 } == true, "the item's bounds")
    check(!mask.isCutOff && maskOf(200, 100, x: 60..<200, y: 20..<80).isCutOff && maskOf(200, 100, x: 60..<100, y: 0..<80).isCutOff, "an item that runs off the photo")
    check(maskOf(200, 100, x: 0..<0, y: 0..<0).bounds == nil, "an empty mask has no bounds")

    // The mask is smaller than the photo, as it is when saving at full size.
    let photo = itemPhoto(2000, 1000, item: CGRect(x: 600, y: 200, width: 400, height: 600))
    var edit = PhotoEdit()
    edit.improveLight = false
    let cut = try ListingPhotos.render(photo, mask: mask, edit: edit)
    check(cut.width == cut.height && abs(cut.width - 672) <= 2, "a cutout is square with a margin, got \(cut.width) × \(cut.height)")
    check(pixel(cut, 3, 3).allSatisfy { $0 > 250 } && pixel(cut, cut.width - 4, cut.height - 4).allSatisfy { $0 > 250 }, "the background is white")
    let middle = pixel(cut, cut.width / 2, cut.height / 2)
    check(abs(middle[0] - 204) < 4 && abs(middle[2] - 26) < 4, "the item keeps its color, got \(middle)")

    edit.warmth = -1
    check(pixel(try ListingPhotos.render(photo, mask: mask, edit: edit), 336, 336)[0] < middle[0] - 10, "cooler has less red")
    edit = PhotoEdit()
    edit.showsFlaw = true
    edit.warmth = 1
    let flaw = try ListingPhotos.render(photo, mask: mask, edit: edit)
    check(flaw.width == 1600 && flaw.height == 800, "a large photo is scaled down, got \(flaw.width) × \(flaw.height)")
    let corner = pixel(flaw, 10, 10)
    check(abs(corner[0] - 26) < 4 && abs(corner[2] - 204) < 4, "a flaw photo keeps its background and color, got \(corner)")
    edit.covers = [CGRect(x: 0, y: 0.8, width: 0.1, height: 0.2)]   // the top left
    let covered = try ListingPhotos.render(photo, mask: mask, edit: edit)
    check(Set(pixel(covered, 10, 10)).count == 1 && pixel(covered, 10, 780)[2] > 190, "a covered area is solid gray, even in a flaw photo, and nothing else is")
    let small = try ListingPhotos.render(itemPhoto(300, 200, item: .zero), mask: nil, edit: PhotoEdit())
    check(small.width == 300 && small.height == 200, "a small photo isn't enlarged, and no mask means no cutout")

    // A photo with a place in it.
    let tagged = NSMutableData()
    let dest = CGImageDestinationCreateWithData(tagged, "public.jpeg" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, photo, [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 41.5, kCGImagePropertyGPSLatitudeRef: "N"]] as CFDictionary)
    CGImageDestinationFinalize(dest)
    func hasPlace(_ d: Data) -> Bool {
        (CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithData(d as CFData, nil)!, 0, nil) as? [CFString: Any])?[kCGImagePropertyGPSDictionary] != nil
    }
    let clean = try ListingPhotos.jpeg(ListingPhotos.render(ListingPhotos.decode(tagged as Data, name: "a.jpg"), mask: nil, edit: PhotoEdit()))!
    check(hasPlace(tagged as Data) && !hasPlace(clean), "a saved photo doesn't say where it was taken")

    let first = try ListingPhotos.newFolder(named: "HP/ProDesk", in: home), second = try ListingPhotos.newFolder(named: "HP/ProDesk", in: home)
    check(first.lastPathComponent == "HP-ProDesk" && second.lastPathComponent == "HP-ProDesk 2", "a folder is never reused")
    check(try ListingPhotos.newFolder(named: "..", in: home).lastPathComponent == "Listing photos", "a name can't leave the folder")
    check(ListingPhotos.fileName(0) == "01.jpg" && ListingPhotos.fileName(23) == "24.jpg", "photos are numbered in order")
}

if !CommandLine.arguments.contains("--offline") {
    await suite("Live cutout") {
        // A dark box on a light surface.
        let ctx = CGContext(data: nil, width: 1200, height: 900, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(red: 0.9, green: 0.9, blue: 0.88, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 900))
        ctx.setFillColor(red: 0.15, green: 0.15, blue: 0.17, alpha: 1); ctx.fill(CGRect(x: 350, y: 250, width: 500, height: 400))
        let box = try ListingPhotos.mask(of: ctx.makeImage()!)?.bounds
        check(box.map { abs($0.midX - 0.5) < 0.05 && abs($0.width - 0.417) < 0.08 } == true, "the item is found, got \(String(describing: box))")
    }
    if SystemLanguageModel.default.isAvailable {
        await suite("Live model") {
            let r = try await RecipeRunner.run(RecipeBook.shared.find("sentiment")!, input: "I absolutely love this, best purchase all year.")
            check(r.isJSON && r.text.contains("positive"), "structured sentiment")
            let calc = try await AFM.run(GenerationRequest(prompt: "Use the calculator: what is 23 * 47?", tools: [.calculator]))
            check(calc.text.contains("1081") || calc.text.contains("1,081"), "tool calling")
        }
        await suite("Live images") {
            let img = try ImageInput(data: picture("Harbor Hardware\nTotal 20.07"), name: "receipt.png")
            let schema = try JSONSchemaConverter.schema(from: JSONSchemaConverter.jsonSchema(fromFields: "shop:string, total:number", title: "Receipt"))
            let r = try await AFM.run(GenerationRequest(prompt: "Extract the shop and the total.", options: GenOptions(sampling: .greedy), schema: schema, images: [img]))
            check(r.text.contains("Harbor") && r.text.contains("20.07"), "fields from an image")

            let store = SessionStore.shared
            let engine = ChatEngine(record: ChatSessionRecord(id: "pictures", title: "Pictures", tools: []))
            _ = try await engine.send("", images: [img])
            let ref = engine.record.messages.first?.images?.first
            check(engine.record.messages.first?.text == ImageInput.defaultPrompt, "an image without text asks for a description")
            check(ref.map { FileManager.default.fileExists(atPath: store.imageURL("pictures", $0.file).path) } == true, "the chat keeps its image")
            let again = ChatEngine.open(id: "pictures")
            let reply = try await again.send("What is the shop's name? Reply with the name only.")
            check(reply.text.contains("Harbor"), "a reopened chat still sees the image")
            store.delete("pictures")
            check(ref.map { FileManager.default.fileExists(atPath: store.imageURL("pictures", $0.file).path) } == false, "deleting the chat deletes its image")
        }
    } else {
        print("– Live model (skipped: Apple Intelligence unavailable)")
    }
}

try? FileManager.default.removeItem(at: home)
print("\n\(passed) checks passed, \(failed.count) failed")
for f in failed { print("  ✗ " + f) }
exit(failed.isEmpty ? 0 : 1)
