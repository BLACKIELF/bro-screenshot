import AppKit
import Combine
import os

let log = Logger(subsystem: "local.yichen.TencentCapture", category: "tendedero-line")

/// One screenshot hanging on the line.
struct Pegged: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    var thumb: NSImage
    /// Every photo hangs a little crooked, like on a real line.
    let tilt = Double.random(in: -2.5...2.5)
    var falling = false
    /// Still flying in from where it was captured; the card waits hidden.
    var flying = false

    static func == (a: Pegged, b: Pegged) -> Bool {
        a.id == b.id && a.falling == b.falling && a.flying == b.flying && a.thumb === b.thumb
    }
}

/// The line itself: what hangs on it and what you can do with each item.
/// The files never move. The line is only a view onto them.
@MainActor
final class Line: ObservableObject {
    @Published private(set) var items: [Pegged] = []
    @Published private(set) var gust = 0
    @Published var copiedID: UUID?
    @Published var draggingID: UUID?
    @Published var pressedID: UUID?
    /// Whether the line has slid down into view.
    @Published var revealed = false

    /// Card frames in window coordinates, reported by the views. The panel
    /// uses them to only catch clicks over photos and let the rest through.
    var hitRects: [UUID: CGRect] = [:]

    var maxItems = 12 { didSet { enforceCapacity() } }
    let storage: BroShelfStorage
    var actionHandler: ((String, Data) -> Void)?
    var statusHandler: ((String) -> Void)?
    private var unreadablePaths: Set<String> = []

    var soundOn: Bool {
        get { !storage.defaults.bool(forKey: "broShelf.soundOff") }
        set { storage.defaults.set(!newValue, forKey: "broShelf.soundOff") }
    }

    var liveCount: Int { items.filter { !$0.falling }.count }

    init(storage: BroShelfStorage, animate: Bool = true) {
        self.storage = storage
        restore()
        if animate { scheduleGust() }
    }

    private func enforceCapacity() {
        while liveCount > maxItems || storage.byteCount(items.filter { !$0.falling }.map(\.url)) > BroShelfStorage.maximumBytes {
            guard let oldest = items.first(where: { !$0.falling }) else { break }
            let before = liveCount
            discard(oldest.id, quietly: true)
            if liveCount == before { break }
        }
    }

    // MARK: Hanging and dropping

    @discardableResult
    func hang(_ url: URL, quietly: Bool = false, flying: Bool = false) -> UUID? {
        guard storage.isOwned(url), !items.contains(where: { $0.url == url && !$0.falling }),
              let data = storage.read(url), let thumb = makeThumbnail(data) else { return nil }
        var item = Pegged(url: url, thumb: thumb)
        item.flying = flying
        items.append(item)
        // A full line lets the oldest photo fall off the far end.
        enforceCapacity()
        save()
        if !quietly { play("Tink", volume: 0.35) }
        return item.id
    }

    /// The capture has reached the line: the real card takes over.
    func land(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].flying = false
    }

    /// Called just before a photo starts falling, so the fall can be drawn
    /// over the whole screen.
    var onFall: ((Pegged) -> Void)?

    func drop(_ id: UUID, quietly: Bool = false) {
        guard let i = items.firstIndex(where: { $0.id == id }), !items[i].falling else { return }
        onFall?(items[i])
        items[i].falling = true
        hitRects[id] = nil
        save()
        if !quietly { play("Pop", volume: 0.25) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.items.removeAll { $0.id == id }
        }
    }

    func clear() {
        let live = items.filter { !$0.falling }
        for (n, item) in live.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06 * Double(n)) { [weak self] in
                self?.discard(item.id, quietly: n > 0)
            }
        }
    }

    /// Photos whose file was deleted or moved away fall off by themselves.
    func prune() {
        for item in items where !item.falling && !FileManager.default.fileExists(atPath: item.url.path) {
            drop(item.id, quietly: true)
        }
    }

    // MARK: Actions on one photo

    func copy(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        guard let png = storage.read(item.url) else { return }
        let entry = NSPasteboardItem()
        entry.setData(png, forType: .png)
        entry.setString(item.url.absoluteString, forType: .fileURL)
        let pb = NSPasteboard.general
        pb.clearContents()
        guard pb.writeObjects([entry]) else {
            statusHandler?("复制截图失败，请重试。")
            return
        }

        copiedID = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if self?.copiedID == id { self?.copiedID = nil }
        }
    }

    func open(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        guard storage.isOwned(item.url) else { return }
        if let preview = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") {
            NSWorkspace.shared.open([item.url], withApplicationAt: preview, configuration: NSWorkspace.OpenConfiguration())
        } else { NSWorkspace.shared.open(item.url) }
    }

    /// Bro only owns its private cached copies. No original file is moved or deleted.
    func isInInbox(_ id: UUID) -> Bool {
        items.first(where: { $0.id == id }).map { storage.isOwned($0.url) } ?? false
    }

    func discard(_ id: UUID, quietly: Bool = false) {
        guard let item = items.first(where: { $0.id == id }), !item.falling else { return }
        guard !Markup.shared.isEditing else {
            statusHandler?("请先完成或取消当前标注，再移除收纳截图。")
            return
        }
        do {
            try storage.remove(item.url)
            drop(id, quietly: quietly)
        } catch {
            statusHandler?("截图收纳移除失败：\(error.localizedDescription)")
        }
    }

    func perform(_ action: String, id: UUID) {
        guard let item = items.first(where: { $0.id == id && !$0.falling }),
              let png = storage.read(item.url) else { return }
        actionHandler?(action, png)
    }

    /// Long press: open the photo in the system Markup editor.
    func markup(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        guard storage.isOwned(item.url) else { return }
        Markup.shared.edit(item.url, storage: storage)
    }

    /// After editing, the photo on the line shows the new version.
    func reloadThumbnail(for url: URL) {
        guard let i = items.firstIndex(where: { $0.url == url && !$0.falling }),
              let data = storage.read(url), let thumb = makeThumbnail(data) else { return }
        items[i].thumb = thumb
    }

    func reveal(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    // MARK: Breeze

    /// Every so often a little wind moves the line. It is the detail that
    /// makes it feel like an object and not a widget.
    private func scheduleGust() {
        DispatchQueue.main.asyncAfter(deadline: .now() + .random(in: 7...16)) { [weak self] in
            guard let self else { return }
            if !self.items.isEmpty && self.draggingID == nil { self.gust += 1 }
            self.scheduleGust()
        }
    }

    // MARK: Persistence

    private func save() {
        guard storage.isAvailable else { return }
        let live = items.filter { !$0.falling }.map(\.url.path)
        // Keep temporarily unreadable entries in their original order even
        // when another capture is added or removed during this launch.
        let retained = Set(live).union(unreadablePaths)
        var paths = (storage.defaults.stringArray(forKey: storage.storeKey) ?? []).filter { retained.contains($0) }
        paths.append(contentsOf: live.filter { !paths.contains($0) })
        storage.defaults.set(paths, forKey: storage.storeKey)
    }

    private func restore() {
        let paths = storage.defaults.stringArray(forKey: storage.storeKey) ?? []
        guard storage.isAvailable else { unreadablePaths = Set(paths); return }
        for path in paths {
            let url = URL(fileURLWithPath: path)
            guard !items.contains(where: { $0.url == url }) else { continue }
            switch storage.readResult(url) {
            case let .valid(data):
                if let thumb = makeThumbnail(data) { items.append(Pegged(url: url, thumb: thumb)) }
            case .unavailable:
                unreadablePaths.insert(path)
            case .invalid:
                continue
            }
        }
        enforceCapacity()
        save()
        if unreadablePaths.isEmpty {
            storage.cleanOrphans(keeping: items.filter { !$0.falling }.map(\.url))
        }
    }

    // MARK: Helpers

    private func play(_ name: String, volume: Float) {
        guard soundOn, let sound = NSSound(named: name)?.copy() as? NSSound else { return }
        sound.volume = volume
        sound.play()
    }

    private func pngData(_ url: URL) -> Data? {
        if url.pathExtension.lowercased() == "png" { return try? Data(contentsOf: url) }
        guard let tiff = NSImage(contentsOf: url)?.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}

func makeThumbnail(_ url: URL, maxPixels: Int = 480) -> NSImage? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return makeThumbnail(data, maxPixels: maxPixels)
}

func makeThumbnail(_ data: Data, maxPixels: Int = 480) -> NSImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixels,
    ]
    guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
}
