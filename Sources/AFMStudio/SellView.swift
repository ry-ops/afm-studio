import SwiftUI
import UniformTypeIdentifiers
import AFMKit

/// The Sell an Item skill. This first part cleans up the photos.
struct SellView: View {
    @Environment(AppState.self) private var app
    @ViewState private var dropping = false
    @ViewState private var clearing = false

    var body: some View {
        @Bindable var model = app.sell
        VStack(alignment: .leading, spacing: 14) {
            PaneHeader(title: "Sell an Item", subtitle: "Clean up photos for eBay and other stores. Everything stays on this Mac.", symbol: "tag")
            HStack(spacing: 10) {
                TextField("Item name", text: $model.name, prompt: Text("Item name, used for the folder")).textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                Button("Add Photos…", systemImage: "photo.badge.plus") { model.add(FileLoader.pickImages()) }
                Button("Clear…", systemImage: "trash") { clearing = true }.disabled(model.photos.isEmpty || model.saving)
                Spacer()
                if model.saving { ProgressView().controlSize(.small) }
                Button("Save Photos…", systemImage: "square.and.arrow.down") { model.save() }
                    .buttonStyle(.borderedProminent).disabled(!model.canSave)
            }
            if let notice = model.notice { Label(notice, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            if let saved = model.saved {
                HStack {
                    Label("Saved to \(saved.lastPathComponent)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([saved]) }.buttonStyle(.link)
                }
            }
            if model.photos.isEmpty {
                ContentUnavailableView("Drop photos of your item here", systemImage: "photo.on.rectangle.angled",
                                       description: Text("Use a plain, light surface and leave space around the item. Add close-ups of any damage. Up to \(ListingPhotos.maxCount) photos."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                AdaptiveSplit(leadingMinWidth: 200, trailingMinWidth: 420, leadingIdealWidth: 230) {
                    photoList
                } trailing: {
                    if let p = model.photos.first(where: { $0.id == model.selection }) {
                        SellPhotoView(photo: p, model: model).id(p.id)
                    } else {
                        Text("Select a photo.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .padding(22)
        .dropDestination(for: URL.self) { urls, _ in
            let images = urls.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
            guard !images.isEmpty else { return false }
            model.add(images)
            return true
        } isTargeted: { dropping = $0 }
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: dropping ? 2 : 0))
        .confirmationDialog("Clear all photos?", isPresented: $clearing) {
            Button("Clear Photos", role: .destructive) { model.clear() }
        } message: { Text("Your original files and saved folders stay where they are.") }
    }

    private var photoList: some View {
        @Bindable var model = app.sell
        return VStack(alignment: .leading, spacing: 6) {
            List(selection: $model.selection) {
                ForEach(Array(model.photos.enumerated()), id: \.element.id) { i, p in
                    HStack(spacing: 10) {
                        Image(decorative: p.result ?? p.preview, scale: 2).resizable().scaledToFill()
                            .frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(i == 0 ? "Main photo" : "Photo \(i + 1)").font(.callout)
                            if !p.ready {
                                Text("Checking…").font(.caption).foregroundStyle(.secondary)
                            } else if p.unchecked || p.isCutOff || p.failed != nil {
                                Label("Needs a look", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                            } else if p.edit.showsFlaw {
                                Text("Shows a flaw").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .tag(p.id)
                    .contextMenu { Button("Remove Photo", systemImage: "trash", role: .destructive) { model.remove(p.id) }.disabled(model.saving) }
                }
                .onMove { model.move($0, $1) }
            }
            Text("Drag to change the order.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// One photo before and after, with its settings.
struct SellPhotoView: View {
    let photo: SellPhoto
    let model: SellModel
    @ViewState private var drag: CGRect?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Before").font(.headline)
                        before
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("After").font(.headline)
                        if let r = photo.result {
                            Image(decorative: r, scale: 1).resizable().aspectRatio(contentMode: .fit)
                                .overlay(Rectangle().strokeBorder(.separator))
                        } else if let failed = photo.failed {
                            Label(failed, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        } else {
                            ProgressView().frame(maxWidth: .infinity, minHeight: 160)
                        }
                    }
                }
                .frame(maxHeight: 460)
                ForEach(warnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                if photo.ready {
                    Card(title: "Photo", symbol: "slider.horizontal.3") {
                        Toggle("This photo shows a flaw", isOn: bind(\.edit.showsFlaw))
                            .help("Keeps the background, light and color as they are, so buyers see the real condition.")
                        Group {
                            Toggle("Remove the background", isOn: bind(\.edit.removeBackground)).disabled(photo.mask == nil)
                            Toggle("Improve the light", isOn: bind(\.edit.improveLight))
                            LabeledContent("Color") {
                                Slider(value: bind(\.edit.warmth), in: -1...1) { Text("Color") } minimumValueLabel: { Text("Cooler") } maximumValueLabel: { Text("Warmer") }
                                    .labelsHidden().frame(maxWidth: 320)
                            }
                        }
                        .disabled(photo.edit.showsFlaw)
                    }
                    Card(title: "Covered areas", symbol: "eye.slash") {
                        Text("Serial numbers, product keys and barcodes are covered when they're found. Some can be missed: drag over anything else in the Before photo to cover it.")
                            .font(.callout).foregroundStyle(.secondary)
                        ForEach(photo.covers) { c in
                            Toggle(c.title, isOn: Binding(get: { photo.covers.first { $0.id == c.id }?.on ?? false },
                                                          set: { on in model.update(photo.id) { p in if let i = p.covers.firstIndex(where: { $0.id == c.id }) { p.covers[i].on = on } } }))
                        }
                    }
                }
                Button("Remove Photo", systemImage: "trash", role: .destructive) { model.remove(photo.id) }
            }
            .padding(.horizontal, 14)
            .disabled(model.saving)
        }
    }

    private var before: some View {
        Image(decorative: photo.preview, scale: 1).resizable().aspectRatio(contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        Color.clear
                        ForEach(photo.covers) { c in box(c.box, in: geo.size, color: c.on ? .red : .secondary) }
                        if let drag { box(drag, in: geo.size, color: .accentColor) }
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 4)
                        .onChanged { drag = area($0, in: geo.size) }
                        .onEnded { g in
                            let a = area(g, in: geo.size)
                            drag = nil
                            guard let a, a.width > 0.005, a.height > 0.005 else { return }
                            model.update(photo.id) { $0.covers.append(CoverBox(title: "Covered by you", box: a)) }
                        })
                }
            }
    }

    private func box(_ b: CGRect, in size: CGSize, color: Color) -> some View {
        Rectangle().strokeBorder(color, lineWidth: 2).background(color.opacity(0.2))
            .frame(width: b.width * size.width, height: b.height * size.height)
            .offset(x: b.minX * size.width, y: (1 - b.maxY) * size.height)
    }

    /// The dragged area as fractions of the photo from the bottom left, or nil when it's outside.
    private func area(_ g: DragGesture.Value, in size: CGSize) -> CGRect? {
        guard size.width > 0, size.height > 0 else { return nil }
        let r = CGRect(x: min(g.startLocation.x, g.location.x), y: min(g.startLocation.y, g.location.y),
                       width: abs(g.translation.width), height: abs(g.translation.height)).intersection(CGRect(origin: .zero, size: size))
        guard !r.isNull else { return nil }
        return CGRect(x: r.minX / size.width, y: 1 - r.maxY / size.height, width: r.width / size.width, height: r.height / size.height)
    }

    private var warnings: [String] {
        guard photo.ready else { return [] }
        var out: [String] = []
        if photo.unchecked { out.append("This photo couldn't be checked for serial numbers and keys. Look for them yourself.") }
        if photo.isCutOff { out.append("The item runs off the edge of this photo. Retake it with space around the item for a clean cutout.") }
        if photo.mask == nil { out.append("The item couldn't be told apart from the background. Try a plain surface in a different color.") }
        if max(photo.preview.width, photo.preview.height) < ListingPhotos.minSide { out.append("This photo is too small for eBay, which needs at least \(ListingPhotos.minSide) pixels on the longest side.") }
        return out
    }

    private func bind<V>(_ key: WritableKeyPath<SellPhoto, V>) -> Binding<V> {
        Binding(get: { photo[keyPath: key] }, set: { v in model.update(photo.id) { $0[keyPath: key] = v } })
    }
}
