import SwiftUI
import FoundationModels
import AFMKit

@Observable @MainActor
final class ChatViewModel {
    let engine: ChatEngine
    weak var app: AppState?
    var messages: [ChatMessage]
    var draft = "" {
        // Warm the model up while the person is still typing their first words.
        didSet { if oldValue.isEmpty && !draft.isEmpty && !busy { engine.prewarm() } }
    }
    /// Pictures that go with the next message.
    var attachments: [ImageInput] = []
    var streaming: String?
    var liveTools: [String] = []
    var busy = false
    var error: String?
    var used = 0
    var total = 4096
    var notice: String?
    /// Progress while a message too long for the context is read in parts. nil otherwise.
    var longRead: LongReadProgress?
    private var task: Task<Void, Never>?

    // Editable copies of the record's settings
    var instructions: String
    var options: GenOptions
    var config: ModelConfig
    var tools: Set<ToolKind>

    init(engine: ChatEngine, app: AppState) {
        self.engine = engine
        self.app = app
        messages = engine.record.messages
        instructions = engine.record.instructions
        options = engine.record.options
        config = engine.record.config
        tools = Set(engine.record.tools)
        Task { await refreshUsage() }
    }

    var title: String { engine.record.title }
    var source: String { engine.record.source }

    func reloadIfChanged(_ r: ChatSessionRecord) {
        guard !busy, r.messages != messages else { return }
        engine.update { $0 = r }
        messages = r.messages
    }

    func applySettings() {
        let i = instructions, o = options, c = config, t = ToolKind.allCases.filter { tools.contains($0) }
        engine.update { r in r.instructions = i; r.options = o; r.config = c; r.tools = t }
        Task { await refreshUsage() }
    }

    func refreshUsage() async {
        let u = await engine.contextUsage()
        used = u.used
        total = u.total
    }

    func send(_ override: String? = nil) {
        let text = (override ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        let images = override == nil ? attachments : []
        guard !text.isEmpty || !images.isEmpty, !busy else { return }
        draft = ""
        if override == nil { attachments = [] }
        images.forEach(ChatPictures.remember)
        error = nil
        busy = true
        streaming = ""
        liveTools = []
        let shown = text.isEmpty ? ImageInput.defaultPrompt : text
        messages.append(ChatMessage(role: .user, text: shown, images: images.isEmpty ? nil : images.map { ChatImage($0) }))
        task = Task {
            do {
                _ = try await engine.send(text, images: images,
                    onPartial: { s in Task { @MainActor in self.streaming = s } },
                    onTool: { t in Task { @MainActor in self.liveTools.append(t) } },
                    onNotice: { n in Task { @MainActor in self.notice = n } },
                    onProgress: { p in Task { @MainActor in self.longRead = p } })
            } catch is CancellationError {
                // Stopped while reading a long message: the message was taken back, so return it to the composer.
                if engine.record.messages.last(where: { $0.role == .user })?.text != shown { self.restore(text, images) }
            } catch {
                self.error = AFMError.from(error).fullDescription
                self.restore(text, images)
            }
            self.messages = engine.record.messages
            self.streaming = nil
            self.longRead = nil
            self.busy = false
            self.app?.reloadSessions()
            await self.refreshUsage()
        }
    }

    /// Puts a message that wasn't sent back in the composer.
    private func restore(_ text: String, _ images: [ImageInput]) {
        if draft.isEmpty { draft = text }
        if attachments.isEmpty { attachments = images }
    }

    func attach(_ urls: [URL]) { add(urls.map { u in { try ImageInput(file: u) } }) }

    func pasteImage() {
        let board = NSPasteboard.general
        let files = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !files.isEmpty { return attach(files) }
        guard let data = board.data(forType: .png) ?? board.data(forType: .tiff) else { notice = "There's no image on the clipboard."; return }
        add([{ try ImageInput(data: data, name: "Pasted image") }])
    }

    private func add(_ loaders: [() throws -> ImageInput]) {
        error = nil
        do {
            for load in loaders {
                try ImageInput.checkCount(attachments.count + 1)
                attachments.append(try load())
            }
        } catch { self.error = AFMError.from(error).fullDescription }
    }

    func stop() { task?.cancel() }

    func reset() {
        stop()
        engine.reset()
        messages = []
        Task { await refreshUsage() }
    }

    func compact() {
        busy = true
        Task {
            do { try await engine.compact() } catch { self.error = AFMError.from(error).fullDescription }
            self.messages = engine.record.messages
            self.busy = false
            await self.refreshUsage()
        }
    }

    func feedback(positive: Bool, issue: LanguageModelFeedback.Issue.Category?) {
        if let url = engine.feedbackAttachment(positive: positive, issue: issue) {
            notice = "Feedback saved. Attach it in Feedback Assistant."
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            notice = "Send a message in this window first, then leave feedback."
        }
    }
}

struct ChatView: View {
    @Environment(AppState.self) private var app
    @Bindable var vm: ChatViewModel
    @ViewState private var showInspector = true
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if vm.messages.isEmpty && vm.streaming == nil {
                            ChatEmptyState { vm.send($0) }
                        }
                        ForEach(vm.messages) { m in
                            MessageRow(message: m, chatID: vm.engine.record.id, onFeedback: m.role == .assistant ? { vm.feedback(positive: $0, issue: $1) } : nil)
                        }
                        if let p = vm.longRead, (vm.streaming ?? "").isEmpty {
                            LongReadCard(progress: p) { vm.stop() }
                        } else if let s = vm.streaming {
                            MessageRow(message: ChatMessage(role: .assistant, text: s.isEmpty ? "" : s, tools: vm.liveTools), live: true)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 28).padding(.vertical, 20)
                    .frame(maxWidth: 860)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: vm.streaming) { proxy.scrollTo("bottom", anchor: .bottom) }
                .onChange(of: vm.longRead == nil) { proxy.scrollTo("bottom", anchor: .bottom) }
                .onChange(of: vm.messages.count) { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            if let e = vm.error {
                Label(e, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
                    .padding(.horizontal, 20).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let n = vm.notice {
                Label(n, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 20).padding(.bottom, 4)
                    .task(id: n) { try? await Task.sleep(for: .seconds(5)); if vm.notice == n { vm.notice = nil } }
            }
            composer
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            vm.attach(files)
            return !files.isEmpty
        }
        .navigationTitle(vm.title)
        .navigationSubtitle(vm.source == "mcp" ? "Started over MCP" : vm.source == "cli" ? "Started in Terminal" : "On-device, private")
        .toolbar {
            ToolbarItemGroup {
                TokenGauge(used: vm.used, total: vm.total)
                Menu {
                    Button("Copy as Markdown", systemImage: "doc.on.doc") { Pasteboard.copy(vm.engine.markdownExport()) }
                    Button("Export Markdown…", systemImage: "square.and.arrow.up") {
                        FileLoader.save(vm.engine.markdownExport(), name: "\(vm.title).md", type: .plainText)
                    }
                    Divider()
                    Button("Summarize older turns now", systemImage: "arrow.down.right.and.arrow.up.left") { vm.compact() }
                    Button("Clear conversation", systemImage: "trash", role: .destructive) { vm.reset() }
                } label: { Label("More", systemImage: "ellipsis.circle") }
                Button { showInspector.toggle() } label: { Label("Settings", systemImage: "sidebar.trailing") }
            }
        }
        .inspector(isPresented: $showInspector) {
            ChatInspector(vm: vm).inspectorColumnWidth(min: 260, ideal: 300, max: 380)
        }
        .onAppear { focused = true }
    }

    var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !vm.attachments.isEmpty {
                HStack(spacing: 8) {
                    ForEach(vm.attachments, id: \.id) { a in
                        Image(decorative: a.cgImage, scale: 2).resizable().scaledToFill()
                            .frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 10))
                            .accessibilityLabel(a.name).help(a.name)
                            .overlay(alignment: .topTrailing) {
                                Button { vm.attachments.removeAll { $0.id == a.id } } label: {
                                    Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.7))
                                }
                                .buttonStyle(.plain).padding(3).accessibilityLabel("Remove \(a.name)")
                            }
                    }
                    Text("Check numbers and small details. The model can misread them.").font(.caption).foregroundStyle(.secondary)
                }
            }
            messageBar
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(.bar)
    }

    var messageBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Menu {
                Button("Choose Images…", systemImage: "photo.on.rectangle") { vm.attach(FileLoader.pickImages()) }
                Button("Paste Image", systemImage: "doc.on.clipboard") { vm.pasteImage() }
            } label: { Image(systemName: "photo.badge.plus").font(.system(size: 18)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .padding(.bottom, 8)
                .accessibilityLabel("Add images").help("Add up to \(ImageInput.maxCount) images, or drop them on the chat")
            TextField("Message the on-device model…", text: $vm.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...8)
                .focused($focused)
                .onSubmit { vm.send() }
                .padding(.vertical, 10).padding(.horizontal, 14)
                .background(.background, in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.separator))
            if vm.busy {
                Button { vm.stop() } label: { Image(systemName: "stop.circle.fill").font(.system(size: 28)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Stop")
            } else {
                Button { vm.send() } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 28)) }
                    .buttonStyle(.plain).foregroundStyle(vm.draft.isEmpty && vm.attachments.isEmpty ? Color.secondary : Color.accentColor)
                    .disabled(vm.draft.trimmingCharacters(in: .whitespaces).isEmpty && vm.attachments.isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("Send (Return)")
            }
        }
    }
}

/// Pictures shown in chats, kept in memory so scrolling doesn't read them from disk again.
@MainActor
enum ChatPictures {
    private static let cache = NSCache<NSString, NSImage>()

    static func remember(_ i: ImageInput) { cache.setObject(NSImage(cgImage: i.cgImage, size: .zero), forKey: ChatImage(i).file as NSString) }

    static func find(_ ref: ChatImage, chat: String) -> NSImage? {
        if let i = cache.object(forKey: ref.file as NSString) { return i }
        guard let i = NSImage(contentsOf: SessionStore.shared.imageURL(chat, ref.file)) else { return nil }
        cache.setObject(i, forKey: ref.file as NSString)
        return i
    }
}

struct MessageRow: View {
    let message: ChatMessage
    var chatID = ""
    var live = false
    var onFeedback: ((Bool, LanguageModelFeedback.Issue.Category?) -> Void)?
    @ViewState private var hover = false

    var body: some View {
        switch message.role {
        case .notice:
            HStack {
                Spacer()
                Label(message.text, systemImage: "arrow.triangle.2.circlepath").font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
        case .user:
            HStack {
                Spacer(minLength: 80)
                VStack(alignment: .trailing, spacing: 6) {
                    ForEach(message.images ?? [], id: \.file) { ref in
                        if let i = ChatPictures.find(ref, chat: chatID) {
                            Image(nsImage: i).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12))
                                .frame(maxWidth: 280, maxHeight: 220, alignment: .trailing).accessibilityLabel(ref.name).help(ref.name)
                        } else {
                            Label(ref.name, systemImage: "photo").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text(message.text)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 16))
                }
            }
        case .assistant:
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(LinearGradient(colors: [.indigo, .purple, .pink], startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
                VStack(alignment: .leading, spacing: 8) {
                    if !message.tools.isEmpty {
                        HStack(spacing: 6) { ForEach(message.tools, id: \.self) { StatChip(symbol: "wrench.and.screwdriver", text: $0) } }
                    }
                    if message.text.isEmpty && live {
                        ProgressView().controlSize(.small)
                    } else {
                        MarkdownText(text: message.text)
                    }
                    if !live {
                        HStack(spacing: 10) {
                            if let s = message.seconds { Text(String(format: "%.1fs", s)) }
                            if let t = message.tokens { Text("\(t) tokens") }
                            CopyButton(text: message.text, compact: true)
                            if let onFeedback {
                                Menu {
                                    Button("Good response", systemImage: "hand.thumbsup") { onFeedback(true, nil) }
                                    Divider()
                                    ForEach(LanguageModelFeedback.Issue.Category.allCases, id: \.self) { c in
                                        Button(Self.label(c)) { onFeedback(false, c) }
                                    }
                                } label: { Image(systemName: "hand.thumbsup") }
                                .menuStyle(.borderlessButton).fixedSize()
                                .help("Save Apple feedback for this response")
                            }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        .opacity(hover ? 1 : 0.55)
                    }
                }
                Spacer(minLength: 40)
            }
            .onHover { hover = $0 }
        }
    }

    static func label(_ c: LanguageModelFeedback.Issue.Category) -> String {
        switch c {
        case .unhelpful: "Unhelpful"
        case .tooVerbose: "Too verbose"
        case .didNotFollowInstructions: "Didn't follow instructions"
        case .incorrect: "Incorrect"
        case .stereotypeOrBias: "Stereotype or bias"
        case .suggestiveOrSexual: "Suggestive or sexual"
        case .vulgarOrOffensive: "Vulgar or offensive"
        case .triggeredGuardrailUnexpectedly: "Blocked unexpectedly"
        @unknown default: "Other"
        }
    }
}

struct ChatEmptyState: View {
    let pick: (String) -> Void
    let ideas = [
        ("lightbulb", "Give me three ideas for a rainy Saturday."),
        ("function", "What's 18% tip on $86.40, split four ways?"),
        ("calendar", "What day of the week is it, and how many days until New Year's?"),
        ("text.quote", "Rewrite: 'pls send the deck asap, need it 4 the call' in a polite tone."),
    ]

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "sparkles").font(.system(size: 44)).foregroundStyle(
                LinearGradient(colors: [.indigo, .purple, .pink], startPoint: .topLeading, endPoint: .bottomTrailing))
            Text("Private chat with Apple's on-device model").font(.title2.bold())
            Text("Runs entirely on this Mac. Free, offline, and nothing leaves the device.")
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(ideas, id: \.1) { idea in
                    Button { pick(idea.1) } label: {
                        Label(idea.1, systemImage: idea.0).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: 620)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }
}

struct ChatInspector: View {
    @Bindable var vm: ChatViewModel

    var body: some View {
        Form {
            Section("Instructions") {
                TextEditor(text: $vm.instructions)
                    .font(.callout)
                    .frame(minHeight: 110)
                Button("Apply") { vm.applySettings() }
                    .disabled(vm.instructions == vm.engine.record.instructions)
            }
            Section("Model & sampling") {
                OptionsEditor(options: $vm.options, config: $vm.config)
            }
            .onChange(of: vm.options) { vm.applySettings() }
            .onChange(of: vm.config) { vm.applySettings() }
            Section("Tools the model can call") {
                ForEach(ToolKind.allCases) { t in
                    Toggle(isOn: Binding(get: { vm.tools.contains(t) }, set: { on in
                        if on { vm.tools.insert(t) } else { vm.tools.remove(t) }
                        vm.applySettings()
                    })) {
                        Label { VStack(alignment: .leading) { Text(t.title); Text(t.summary).font(.caption).foregroundStyle(.secondary) } } icon: { Image(systemName: t.symbol) }
                    }
                }
                if let w = ToolKind.riskWarning(vm.tools) {
                    Label(w, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                }
            }
            Section("Context") {
                Gauge(value: Double(vm.used), in: 0...Double(max(vm.total, 1))) {
                    Text("Context window")
                } currentValueLabel: {
                    Text("\(vm.used) / \(vm.total) tokens")
                }
                Text("When the context fills up, older turns are summarized automatically so the chat can keep going.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Shown in place of the answer while a message too long for the context is read in parts.
struct LongReadCard: View {
    let progress: LongReadProgress
    let onStop: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(LinearGradient(colors: [.indigo, .purple, .pink], startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
            VStack(alignment: .leading, spacing: 10) {
                Text("Reading a long message").font(.headline)
                Text("This message is about \(progress.tokens.formatted()) tokens, more than the model can read at once. AFM Studio is reading it in \(progress.parts) parts, taking notes on each, and will answer from the notes.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ProgressView(value: progress.fraction).progressViewStyle(.linear)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    HStack {
                        Text(progress.status + "…")
                        Spacer()
                        Text("\(LongMessage.clock(ctx.date.timeIntervalSince(progress.started))) · \(Self.left(progress.remaining(at: ctx.date)))")
                            .monospacedDigit()
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Button("Stop", systemImage: "stop.fill", action: onStop).controlSize(.small)
                    .help("Stop reading. Your message goes back to the message box.")
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
        }
        .accessibilityElement(children: .combine)
    }

    static func left(_ seconds: TimeInterval) -> String {
        seconds < 1 ? "almost done" : LongMessage.roughly(seconds) + " left"
    }
}
