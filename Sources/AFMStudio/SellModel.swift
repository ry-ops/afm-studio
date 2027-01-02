import AppKit
import Observation
import AFMKit

/// An area of a photo that is painted over when it's saved.
struct CoverBox: Identifiable {
    let id = UUID()
    let title: String
    let box: CGRect
    var on = true
}

struct SellPhoto: Identifiable {
    let id = UUID()
    let name: String
    /// The file's own bytes. Photos are decoded when needed: 24 open ones would take over 600 MB.
    let data: Data
    let preview: CGImage
    var mask: PhotoMask?
    var edit = PhotoEdit()
    var covers: [CoverBox] = []
    var result: CGImage?
    var ready = false
    /// The check for private codes failed, so the person has to look.
    var unchecked = false
    var failed: String?

    var isCutOff: Bool { mask?.isCutOff == true }
    var finalEdit: PhotoEdit { var e = edit; e.covers = covers.filter(\.on).map(\.box); return e }
}

/// The Sell an Item pane's photos. They're kept while the app is open and not stored on disk.
@Observable @MainActor
final class SellModel {
    static let previewSide = 1200

    var name = ""
    var photos: [SellPhoto] = []
    var selection: SellPhoto.ID?
    var notice: String?
    var saving = false
    var saved: URL?
    @ObservationIgnored private var checking: Task<Void, Never>?
    @ObservationIgnored private var rendering: [SellPhoto.ID: Task<Void, Never>] = [:]

    var readyCount: Int { photos.filter(\.ready).count }
    var canSave: Bool { !photos.isEmpty && readyCount == photos.count && !saving }

    func add(_ urls: [URL]) {
        notice = nil
        saved = nil
        for url in urls {
            guard photos.count < ListingPhotos.maxCount else { notice = "A listing holds at most \(ListingPhotos.maxCount) photos."; break }
            do {
                let data = try ListingPhotos.read(url)
                let preview = try ListingPhotos.decode(data, name: url.lastPathComponent, maxSide: Self.previewSide)
                photos.append(SellPhoto(name: url.lastPathComponent, data: data, preview: preview))
            } catch { notice = AFMError.from(error).fullDescription }
        }
        if selection == nil { selection = photos.first?.id }
        check()
    }

    func remove(_ id: SellPhoto.ID) {
        saved = nil
        rendering.removeValue(forKey: id)?.cancel()
        photos.removeAll { $0.id == id }
        if selection == id { selection = photos.first?.id }
    }

    func move(_ from: IndexSet, _ to: Int) { photos.move(fromOffsets: from, toOffset: to); saved = nil }

    func clear() {
        checking?.cancel(); checking = nil
        rendering.values.forEach { $0.cancel() }; rendering = [:]
        photos = []; selection = nil; name = ""; saved = nil; notice = nil
    }

    /// Changes one photo and redraws its preview.
    func update(_ id: SellPhoto.ID, _ change: (inout SellPhoto) -> Void) {
        guard let i = photos.firstIndex(where: { $0.id == id }) else { return }
        change(&photos[i])
        saved = nil
        render(id)
    }

    /// Finds the item and any private codes in new photos, one photo at a time.
    private func check() {
        guard checking == nil else { return }
        checking = Task {
            while !Task.isCancelled, let p = photos.first(where: { !$0.ready }) {
                let found = await Task.detached(priority: .userInitiated) { Self.inspect(p.data, name: p.name) }.value
                if Task.isCancelled { return }
                update(p.id) { q in
                    q.mask = found.mask
                    // Half an item on white looks like a mistake, so a cut-off photo keeps its background.
                    q.edit.removeBackground = found.mask.map { !$0.isCutOff } ?? false
                    q.covers += (found.codes ?? []).map { CoverBox(title: Self.title($0.kind), box: $0.box) }
                    q.unchecked = found.codes == nil
                    q.ready = true
                }
            }
            checking = nil
        }
    }

    private nonisolated static func inspect(_ data: Data, name: String) -> (mask: PhotoMask?, codes: [PrivateCode]?) {
        guard let image = try? ListingPhotos.decode(data, name: name) else { return (nil, nil) }
        let mask = (try? ListingPhotos.mask(of: image)) ?? nil
        return (mask, try? PrivateCodes.find(in: image))
    }

    private static func title(_ kind: PrivateCode.Kind) -> String {
        switch kind {
        case .serial: "Serial number"
        case .productKey: "Product key"
        case .barcode: "Barcode"
        }
    }

    private func render(_ id: SellPhoto.ID) {
        rendering[id]?.cancel()
        rendering[id] = Task {
            try? await Task.sleep(for: .milliseconds(80))   // a dragged slider sends many changes
            guard !Task.isCancelled, let p = photos.first(where: { $0.id == id }) else { return }
            let edit = p.finalEdit
            let result = await Task.detached(priority: .userInitiated) {
                Result { try ListingPhotos.render(p.preview, mask: p.mask, edit: edit, maxSide: 1000) }
            }.value
            guard !Task.isCancelled, let i = photos.firstIndex(where: { $0.id == id }) else { return }
            switch result {
            case .success(let image): photos[i].result = image; photos[i].failed = nil
            case .failure(let error): photos[i].result = nil; photos[i].failed = AFMError.from(error).fullDescription
            }
        }
    }

    func save() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Save Here"
        panel.message = "AFM Studio makes a new folder here for the photos."
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        let items = photos.map { (name: $0.name, data: $0.data, mask: $0.mask, edit: $0.finalEdit) }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        saving = true
        saved = nil
        notice = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<URL, Error> in
                Result {
                    let folder = try ListingPhotos.newFolder(named: title, in: parent)
                    for (i, item) in items.enumerated() {
                        try autoreleasepool {
                            let image = try ListingPhotos.render(ListingPhotos.decode(item.data, name: item.name), mask: item.mask, edit: item.edit)
                            guard let jpeg = ListingPhotos.jpeg(image) else { throw AFMError(code: "photo_failed", message: "\(item.name) couldn't be saved.") }
                            try jpeg.write(to: folder.appendingPathComponent(ListingPhotos.fileName(i)), options: .atomic)
                        }
                    }
                    return folder
                }
            }.value
            saving = false
            switch result {
            case .success(let folder): saved = folder
            case .failure(let error): notice = AFMError.from(error).fullDescription
            }
        }
    }
}
