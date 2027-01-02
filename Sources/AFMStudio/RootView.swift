import SwiftUI
import AFMKit

struct RootView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var app = app
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
        } detail: {
            // Panes are designed to fit 520 × 400 points. Below that they scroll rather than overlap.
            paneContent.scrollsWhenSmallerThan(width: 520, height: 400)
            #if !APP_STORE
            .sheet(isPresented: Bindable(app.updates).showSheet) { UpdateSheet().environment(app) }
            #endif
        }
    }

    @ViewBuilder private var paneContent: some View {
        if !app.status.available, app.pane != .model, app.pane != .cliAPI, app.pane != .sell {
            UnavailableView(status: app.status)
        } else {
            switch app.pane {
            case .chat(let id): ChatView(vm: app.chatModel(id)).id(id)
            case .sell: SellView()
            case .recipes: RecipesView()
            case .structured: StructuredView()
            case .batch: BatchView()
            case .compare: CompareView()
            case .tokens: TokensView()
            case .bench: BenchView()
            case .history: HistoryView()
            case .model: ModelView()
            case .cliAPI: CLIAPIView()
            case nil: RecipesView()
            }
        }
    }
}

struct Sidebar: View {
    @Environment(AppState.self) private var app
    @ViewState private var deleting: ChatSessionRecord?

    var body: some View {
        @Bindable var app = app
        List(selection: $app.pane) {
            Section {
                ForEach(app.sessions) { s in
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.title.isEmpty ? "Untitled" : s.title).lineLimit(1)
                            Text(subtitle(s)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    } icon: {
                        Image(systemName: icon(s.source))
                    }
                    .tag(Pane.chat(s.id))
                    .contextMenu {
                        Button("Delete Chat…", systemImage: "trash", role: .destructive) { deleting = s }
                    }
                }
            } header: {
                HStack {
                    Text("Chats")
                    Spacer()
                    Button { app.newChat() } label: { Image(systemName: "square.and.pencil") }
                        .buttonStyle(.borderless).help("New chat (⌘N)")
                }
            }
            Section("Skills") {
                Label("Sell an Item", systemImage: "tag").tag(Pane.sell)
            }
            Section("Workbench") {
                Label("Recipes", systemImage: "wand.and.stars").tag(Pane.recipes)
                Label("Structured Output", systemImage: "curlybraces.square").tag(Pane.structured)
                Label("Batch", systemImage: "square.stack.3d.up").tag(Pane.batch)
                Label("Compare", systemImage: "rectangle.split.3x1").tag(Pane.compare)
                Label("Tokens", systemImage: "number.square").tag(Pane.tokens)
            }
            Section("Insights") {
                Label("Benchmark", systemImage: "speedometer").tag(Pane.bench)
                Label("History", systemImage: "clock.arrow.circlepath").tag(Pane.history)
            }
            Section("System") {
                Label("Model", systemImage: "cpu").tag(Pane.model)
                Label(CLIAPIView.title, systemImage: Edition.isAppStore ? "antenna.radiowaves.left.and.right" : "terminal").tag(Pane.cliAPI)
            }
        }
        .listStyle(.sidebar)
        .confirmationDialog("Delete \"\(deleting?.title ?? "")\"?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { s in
            Button("Delete Chat", role: .destructive) { app.deleteChat(s.id) }
        } message: { _ in Text("You can't undo this.") }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                #if !APP_STORE
                UpdateBadge()
                #endif
                HStack(spacing: 8) {
                    Circle().fill(app.status.available ? Color.green : Color.orange).frame(width: 8, height: 8)
                    Text(app.status.available ? "On-device model ready" : "Model unavailable").font(.caption)
                    Spacer()
                    if app.server.running {
                        Label("API", systemImage: "antenna.radiowaves.left.and.right").font(.caption).foregroundStyle(.secondary)
                            .help("OpenAI-compatible server is running")
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.bar)
        }
    }

    func icon(_ source: String) -> String {
        switch source {
        case "mcp": "point.3.connected.trianglepath.dotted"
        case "cli": "terminal"
        default: "bubble.left.and.text.bubble.right"
        }
    }

    func subtitle(_ s: ChatSessionRecord) -> String {
        let n = s.messages.filter { $0.role != .notice }.count
        let src = s.source == "mcp" ? "MCP" : s.source == "cli" ? "Terminal" : "Studio"
        return "\(src) · \(n) message\(n == 1 ? "" : "s") · \(s.updated.formatted(.relative(presentation: .named)))"
    }
}

struct UnavailableView: View {
    let status: ModelStatus
    var body: some View {
        ContentUnavailableView {
            Label("Apple's on-device model is unavailable", systemImage: "exclamationmark.triangle")
        } description: {
            Text(status.guidance ?? "The model can't be used right now.")
        } actions: {
            Button("Open System Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")!)
            }
            .buttonStyle(.borderedProminent)
        }
    }
}
