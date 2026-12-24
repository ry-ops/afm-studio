import SwiftUI
import AFMKit

struct RecipesView: View {
    @Environment(AppState.self) private var app
    @ViewState private var path: [Recipe] = []
    @ViewState private var search = ""
    @ViewState private var editing: RecipeEdit?
    @ViewState private var deleting: Recipe?
    @ViewState private var deleteError: String?

    struct RecipeEdit: Identifiable {
        let id = UUID()
        let recipe: Recipe
        /// The ID of the recipe being changed, or nil for a new one.
        let original: String?
    }

    var filtered: [Recipe] {
        guard !search.isEmpty else { return app.recipes }
        return app.recipes.filter { ($0.title + $0.summary + $0.id).localizedCaseInsensitiveContains(search) }
    }

    var categories: [String] {
        let base = ["Understand", "Write", "Extract", "Code", "GitHub"]
        let extra = Set(filtered.map(\.category)).subtracting(base).sorted()
        return (base + extra).filter { c in filtered.contains { $0.category == c } }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    PaneHeader(title: "Recipes", subtitle: "Ready-made tasks. Long documents are chunked and combined automatically.", symbol: "wand.and.stars")
                    ForEach(categories, id: \.self) { cat in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(cat).font(.title3.weight(.semibold))
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 12)], spacing: 12) {
                                ForEach(filtered.filter { $0.category == cat }) { r in
                                    Button { path.append(r) } label: { RecipeCard(recipe: r) }
                                        .buttonStyle(.plain)
                                        .contextMenu {
                                            Button(r.isBuiltin ? "Duplicate & Edit…" : "Edit…", systemImage: "pencil") {
                                                var copy = r
                                                if r.isBuiltin { copy.id = r.id + "-custom"; copy.title = r.title + " (custom)"; copy.category = "Custom"; copy.builtin = nil }
                                                editing = RecipeEdit(recipe: copy, original: r.isBuiltin ? nil : r.id)
                                            }
                                            if !r.isBuiltin {
                                                Button("Delete…", systemImage: "trash", role: .destructive) { deleting = r }
                                            }
                                        }
                                }
                            }
                        }
                    }
                }
                .padding(24)
            }
            .searchable(text: $search, placement: .toolbar, prompt: "Search recipes")
            .toolbar {
                Button("New Recipe", systemImage: "plus") {
                    editing = RecipeEdit(recipe: Recipe(id: "my-recipe", title: "My recipe", summary: "What it does", category: "Custom",
                                     instructions: "You are a helpful assistant.", template: "Do the task for this text.\n\nText:\n\"\"\"\n{{input}}\n\"\"\""), original: nil)
                }
                Button("Reveal Recipes Folder", systemImage: "folder") { NSWorkspace.shared.open(RecipeBook.shared.userDirectory) }
            }
            .navigationDestination(for: Recipe.self) { RecipeRunView(recipe: $0) }
        }
        // Integration recipes come and go with their integration's switch.
        .onAppear { app.reloadRecipes() }
        .sheet(item: $editing) { e in
            RecipeEditor(recipe: e.recipe) { saved in
                try RecipeBook.shared.save(saved, replacing: e.original)
                app.reloadRecipes()
            }
        }
        .confirmationDialog("Delete \"\(deleting?.title ?? "")\"?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { r in
            Button("Delete Recipe", role: .destructive) {
                do { try RecipeBook.shared.delete(r.id) } catch { deleteError = AFMError.from(error).message }
                app.reloadRecipes()
            }
        }
        .alert("The recipe wasn't deleted", isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {} message: { Text(deleteError ?? "") }
    }
}

struct RecipeCard: View {
    let recipe: Recipe
    @ViewState private var hover = false
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: recipe.symbol)
                .font(.system(size: 18, weight: .medium))
                .frame(width: 36, height: 36)
                .foregroundStyle(Color.accentColor)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(recipe.title).font(.headline)
                    if recipe.isStructured { Text("JSON").font(.caption2.bold()).padding(.horizontal, 5).padding(.vertical, 1).background(.purple.opacity(0.18), in: Capsule()) }
                    if !recipe.isBuiltin { Text("YOURS").font(.caption2.bold()).padding(.horizontal, 5).padding(.vertical, 1).background(.green.opacity(0.18), in: Capsule()) }
                }
                Text(recipe.summary).font(.callout).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(hover ? Color.accentColor.opacity(0.6) : Color.secondary.opacity(0.15)))
        .scaleEffect(hover ? 1.01 : 1)
        .animation(.easeOut(duration: 0.12), value: hover)
        .onHover { hover = $0 }
        .contentShape(Rectangle())
    }
}

struct RecipeRunView: View {
    let recipe: Recipe
    @Environment(AppState.self) private var app
    @ViewState private var input = ""
    @ViewState private var params: [String: String] = [:]
    @ViewState private var output = ""
    @ViewState private var result: GenerationResult?
    @ViewState private var running = false
    @ViewState private var progress: String?
    @ViewState private var error: String?
    @ViewState private var task: Task<Void, Never>?
    @ViewState private var options = GenOptions()
    @ViewState private var config = ModelConfig()

    var needsInput: Bool { recipe.needsInput }

    var body: some View {
        AdaptiveSplit(leadingMinWidth: 380, trailingMinWidth: 360) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        Image(systemName: recipe.symbol).font(.title2).foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading) {
                            Text(recipe.title).font(.title2.bold())
                            Text(recipe.summary).foregroundStyle(.secondary)
                        }
                    }
                    if needsInput { InputEditor(text: $input, minHeight: 240) }
                    if let src = recipe.source {
                        Label("Reads \(IntegrationRegistry.find(src.integrationID)?.name ?? src.integrationID) when you run it. Nothing is posted.", systemImage: "arrow.down.circle")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    if !recipe.params.isEmpty {
                        Card(title: "Options", symbol: "slider.horizontal.3") {
                            ForEach(recipe.params) { p in
                                if let choices = p.choices {
                                    Picker(p.label, selection: binding(p)) { ForEach(choices, id: \.self) { Text($0).tag($0) } }
                                } else {
                                    VStack(alignment: .leading, spacing: 3) {
                                        TextField(p.label, text: binding(p), prompt: Text(p.defaultValue.isEmpty ? p.label : p.defaultValue))
                                        if let help = p.help { Text(help).font(.caption).foregroundStyle(.secondary) }
                                    }
                                }
                            }
                        }
                    }
                    DisclosureGroup("Advanced") {
                        Form { OptionsEditor(options: $options, config: $config, showUseCase: recipe.useCase == nil) }.formStyle(.columns).padding(.top, 6)
                    }
                    HStack {
                        if running {
                            Button("Stop", systemImage: "stop.fill") { task?.cancel() }
                            ProgressView().controlSize(.small)
                            if let progress { Text(progress).font(.callout).foregroundStyle(.secondary) }
                        } else {
                            Button("Run \(recipe.title)", systemImage: "play.fill") { run() }
                                .buttonStyle(.borderedProminent)
                                .keyboardShortcut(.return, modifiers: .command)
                                .disabled(needsInput && input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        Spacer()
                        Text("⌘↩").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .padding(22)
            }
        } trailing: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Output").font(.headline)
                    Spacer()
                    CopyButton(text: output)
                    Button("Save…", systemImage: "square.and.arrow.down") {
                        FileLoader.save(output, name: "\(recipe.id).\(recipe.isStructured ? "json" : "md")", type: recipe.isStructured ? .json : .plainText)
                    }
                    .buttonStyle(.borderless).disabled(output.isEmpty)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                ScrollView {
                    Group {
                        if recipe.isStructured {
                            Text(output).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        } else {
                            MarkdownText(text: output)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                }
                .background(.background, in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    if output.isEmpty && !running {
                        ContentUnavailableView("No output yet", systemImage: recipe.symbol, description: Text("Run the recipe to see results here."))
                    }
                }
                if let items = result?.sources, !items.isEmpty {
                    DisclosureGroup("Read \(items.count) item\(items.count == 1 ? "" : "s")") {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(items, id: \.url) { i in
                                if let u = URL(string: i.url) { Link("\(i.ref)  \(i.title)", destination: u).lineLimit(1) }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                    }.font(.callout)
                }
                if let result { ResultStats(result: result) }
            }
            .padding(22)
        }
        .navigationTitle(recipe.title)
        .onAppear { if params.isEmpty { params = recipe.defaults() } }
    }

    func binding(_ p: RecipeParam) -> Binding<String> {
        Binding(get: { params[p.key] ?? p.defaultValue }, set: { params[p.key] = $0 })
    }

    func run() {
        running = true
        error = nil
        output = ""
        result = nil
        progress = nil
        let text = input, ps = params, o = options, c = config, r = recipe
        task = Task {
            do {
                let res = try await RecipeRunner.run(r, input: text, params: ps, options: o, config: c,
                    onPartial: { s in Task { @MainActor in output = s } },
                    onProgress: { p in Task { @MainActor in progress = p.stage } })
                output = res.text
                result = res
                History.append(HistoryEntry(source: "studio", kind: "recipe", title: r.title, input: text, output: res.text, seconds: res.seconds, outputTokens: res.outputTokens))
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { self.error = AFMError.from(error).fullDescription }
            }
            running = false
            progress = nil
        }
    }
}

struct RecipeEditor: View {
    @ViewState var recipe: Recipe
    let onSave: (Recipe) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @ViewState private var paramsText = ""
    @ViewState private var schemaText = ""
    @ViewState private var schemaError: String?
    @ViewState private var saveError: String?
    @ViewState private var temperature: Double = 0.5

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Basics") {
                    TextField("ID (used by `afm run`)", text: $recipe.id)
                    TextField("Title", text: $recipe.title)
                    TextField("Summary", text: $recipe.summary)
                    TextField("Category", text: $recipe.category)
                    TextField("SF Symbol", text: $recipe.symbol)
                }
                Section("Prompt") {
                    LabeledContent("Instructions") { TextEditor(text: $recipe.instructions).frame(minHeight: 70).font(.callout) }
                    LabeledContent("Template") { TextEditor(text: $recipe.template).frame(minHeight: 90).font(.system(.callout, design: .monospaced)) }
                    Text("Use {{input}} for the text and {{key}} for each parameter. {{key_json}} turns a comma-separated value into a JSON array.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Parameters") {
                    TextEditor(text: $paramsText).frame(minHeight: 60).font(.system(.callout, design: .monospaced))
                    Text("One per line: key = default | choice 1 | choice 2").font(.caption).foregroundStyle(.secondary)
                }
                Section("Structured output (optional JSON Schema)") {
                    TextEditor(text: $schemaText).frame(minHeight: 90).font(.system(.callout, design: .monospaced))
                    if let schemaError { Text(schemaError).font(.caption).foregroundStyle(.orange) }
                }
                Section("Behavior") {
                    LabeledContent(String(format: "Temperature %.2f", temperature)) { Slider(value: $temperature, in: 0...1.5) }
                    Toggle("Permissive guardrails", isOn: Binding(get: { recipe.permissive == true }, set: { recipe.permissive = $0 }))
                    Picker("Long documents", selection: Binding(get: { recipe.strategy }, set: { recipe.long = $0 })) {
                        Text("Summarize the parts, then combine").tag(LongStrategy.reduce)
                        Text("Process each part and join in order").tag(LongStrategy.concatenate)
                        Text("Merge JSON from every part").tag(LongStrategy.merge)
                        Text("Reject input that doesn't fit").tag(LongStrategy.reject)
                        Text("Keep the end that fits (logs)").tag(LongStrategy.tail)
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                if let saveError { Label(saveError, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Recipe") { save() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
            .padding()
        }
        .frame(width: 620, height: ScreenFit.height(720))
        .onAppear {
            paramsText = recipe.params.map { p in ([p.key + " = " + p.defaultValue] + (p.choices ?? []).filter { $0 != p.defaultValue }).joined(separator: " | ") }.joined(separator: "\n")
            schemaText = recipe.schema.map { JSONRender.pretty(json: $0) } ?? ""
            temperature = recipe.temperature ?? 0.5
        }
    }

    func save() {
        schemaError = nil
        saveError = nil
        recipe.params = paramsText.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let first = parts.first, let eq = first.firstIndex(of: "=") else { return nil }
            let key = first[..<eq].trimmingCharacters(in: .whitespaces)
            let def = first[first.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            let choices = parts.count > 1 ? [def] + parts.dropFirst() : nil
            return RecipeParam(key: key, label: key.replacingOccurrences(of: "_", with: " ").capitalized, defaultValue: def, choices: choices)
        }
        if let twice = Dictionary(grouping: recipe.params, by: \.key).first(where: { $0.value.count > 1 })?.key {
            saveError = "The parameter \(twice) is listed twice."
            return
        }
        let s = schemaText.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { recipe.schema = nil } else {
            do {
                _ = try JSONSchemaConverter.schema(fromJSON: Recipe.render(s, recipe.defaults()))
                recipe.schema = s
            } catch {
                schemaError = AFMError.from(error).message
                return
            }
        }
        recipe.temperature = temperature
        recipe.builtin = nil
        do { try onSave(recipe) } catch {
            saveError = AFMError.from(error).fullDescription
            return
        }
        dismiss()
    }
}
