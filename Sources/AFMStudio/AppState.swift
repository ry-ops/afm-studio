import SwiftUI
import AFMKit
import AFMServer

enum Pane: Hashable {
    case chat(String)
    case sell, recipes, structured, batch, compare, tokens, bench, history, model, cliAPI
}

@Observable @MainActor
final class AppState {
    var status = ModelStatus.current()
    var sessions: [ChatSessionRecord] = []
    var pane: Pane? = .recipes
    var recipes: [Recipe] = []
    var settings = AFMSettings.load()
    /// The settings as last read from or written to disk, to tell this app's changes from the CLI's.
    private var savedSettings = AFMSettings()
    var chatModels: [String: ChatViewModel] = [:]
    let server = ServerController()
    let sell = SellModel()
    #if !APP_STORE
    let updates = UpdateState()
    #endif

    init() {
        savedSettings = settings
        reloadSessions()
        reloadRecipes()
        if let first = sessions.first { pane = .chat(first.id) }
        Task { await watch() }
        #if !APP_STORE
        Task.detached { CLILocator.linkIfInstalled() }
        updates.startBackgroundChecks { [weak self] in self?.settings.checkForUpdates == true }
        #endif
    }

    /// Picks up chats created by the CLI or the MCP server, settings changed by the CLI, and model status changes.
    private func watch() async {
        while true {
            try? await Task.sleep(for: .seconds(4))
            let fresh = SessionStore.shared.list()
            if fresh.map({ "\($0.id)\($0.updated)" }) != sessions.map({ "\($0.id)\($0.updated)" }) {
                sessions = fresh
                for (id, m) in chatModels where !m.busy && m.engine.isDeleted {   // deleted in Terminal
                    chatModels[id] = nil
                    if pane == .chat(id) { pane = fresh.first.map { .chat($0.id) } ?? .recipes }
                }
                for s in fresh where chatModels[s.id]?.busy == false { chatModels[s.id]?.reloadIfChanged(s) }
            }
            reloadSettings()
            let st = ModelStatus.current()
            if st != status { status = st }
        }
    }

    private func reloadSettings() {
        guard settings == savedSettings, let disk = AFMSettings.loadIfPresent(), disk != settings else { return }
        savedSettings = disk
        settings = disk
    }

    func reloadSessions() { sessions = SessionStore.shared.list() }
    func reloadRecipes() { recipes = RecipeBook.shared.all() }

    func newChat() {
        let r = ChatSessionRecord(instructions: settings.defaultInstructions, config: settings.defaultConfig,
                                  options: settings.defaultOptions, tools: settings.defaultTools, source: "studio")
        SessionStore.shared.save(r)
        reloadSessions()
        pane = .chat(r.id)
    }

    func chatModel(_ id: String) -> ChatViewModel {
        if let m = chatModels[id] { return m }
        let rec = SessionStore.shared.load(id) ?? ChatSessionRecord(id: id)
        let m = ChatViewModel(engine: ChatEngine(record: rec), app: self)
        chatModels[id] = m
        return m
    }

    func deleteChat(_ id: String) {
        chatModels[id]?.stop()
        chatModels[id] = nil
        SessionStore.shared.delete(id)
        reloadSessions()
        if pane == .chat(id) { pane = sessions.first.map { .chat($0.id) } ?? .recipes }
    }

    func saveSettings() {
        guard settings != savedSettings else { return }
        let merged = settings.save(changedSince: savedSettings)
        savedSettings = merged
        if settings != merged { settings = merged }
    }
}

@Observable @MainActor
final class ServerController {
    var running = false
    var error: String?
    var log: [String] = []
    private var server: OpenAIServer?

    func start(port: Int, token: String?) {
        stop()
        guard let port = OpenAIServer.validPort(port) else { error = OpenAIServer.portMessage; return }
        let s = OpenAIServer(port: port, token: token)
        s.onLog = { line in Task { @MainActor in self.append(line) } }
        s.onState = { ok, err in Task { @MainActor in self.running = ok; self.error = err } }
        do { try s.start(); server = s } catch { self.error = AFMError.from(error).message }
    }

    func stop() {
        server?.stop()
        server = nil
        running = false
    }

    private func append(_ line: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        log.append("\(f.string(from: Date()))  \(line)")
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }
}
