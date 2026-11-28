import AppKit
import Combine
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import CryptoKit
import Darwin
import Carbon

/// Bro integration of Tendedero's MIT-licensed AppDelegate panel/hover state
/// machine. Visuals, layout, gestures and animations remain in vendor/tendedero.
@MainActor
@objc(TCScreenshotShelf)
public final class TCScreenshotShelf: NSObject {
    @objc public var actionHandler: ((String, Data) -> Void)?
    @objc public var statusHandler: ((String) -> Void)?
    @objc public var captureActive = false {
        didSet {
            guard captureActive != oldValue else { return }
            if captureActive {
                hotZoneSince = nil
                setRevealed(false)
                panel?.orderOut(nil)
                isPresent = false
                CaptureFlight.cancelAll()
            }
            refresh()
        }
    }
    @objc public var latestPNG: Data? { line.items.last(where: { !$0.falling }).flatMap { storage.read($0.url) } }
    @objc public var count: Int { line.liveCount }
    @objc public var URLs: [URL] { line.items.filter { !$0.falling }.map(\.url) }
    @objc public var interactionBusy: Bool { Markup.shared.isEditing || GrabView.isDragging || line.pressedID != nil }

    private let storage: BroShelfStorage
    private let line: Line
    private let monitor: Bool
    private var panel: LinePanel?
    private var cancellables = Set<AnyCancellable>()
    private var mouseTimer: Timer?
    private var mouseTimerInterval: TimeInterval = 0
    private var hotKey: HotKey?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var isPresent = false
    private var isRevealed = false
    private var pinned = false
    private var peekUntil = Date.distantPast
    private var hotZoneSince: Date?
    private var menuBarSuppressed = false
    private var clickMonitors: [Any] = []
    private var awaySince: Date?
    private var wanted = false
    private var keepOpen = false
    private var capacityUpdatePending = false
    private var invalidated = false

    @objc public override convenience init() {
        self.init(directoryURL: BroShelfStorage.defaultDirectory, monitor: true)
    }

    @objc(initWithDirectoryURL:monitor:)
    public init(directoryURL: URL, monitor: Bool) {
        self.monitor = monitor
        storage = BroShelfStorage(directory: directoryURL, defaults: monitor ? .standard : BroShelfMemoryDefaults.shared)
        line = Line(storage: storage, animate: monitor)
        super.init()
        line.actionHandler = { [weak self] action, png in
            guard let self, !self.captureActive, !self.invalidated else { return }
            self.setRevealed(false)
            self.actionHandler?(action, png)
        }
        line.statusHandler = { [weak self] in self?.statusHandler?($0) }
        guard monitor else { return }
        let host = NSHostingView(rootView: LineView(line: line))
        host.sizingOptions = []
        panel = LinePanel(content: host)
        panel?.placeOnScreen()
        updateCapacity()
        watchMenuBarClicks()
        hotKey = HotKey(keyCode: kVK_ANSI_T, modifiers: controlKey | optionKey) { [weak self] in
            self?.toggle()
        }
        if hotKey?.registrationStatus != noErr {
            DispatchQueue.main.async { [weak self] in self?.statusHandler?("收纳快捷键 ⌃⌥T 被占用，可从菜单打开。") }
        }
        Markup.shared.onSaved = { [weak self] url in self?.line.reloadThumbnail(for: url) }
        line.onFall = { [weak self] item in self?.fall(item) }
        line.$items.receive(on: RunLoop.main).sink { [weak self] _ in self?.itemsChanged() }.store(in: &cancellables)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refresh()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.refresh() }
                }
            }
            observers.append((workspace, token))
        }
        let center = NotificationCenter.default
        let token = center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.panel?.placeOnScreen()
                self?.updateCapacity()
                self?.refresh()
            }
        }
        observers.append((center, token))
        wanted = line.liveCount > 0
        refresh()
    }

    /// Objective-C gets BOOL addPNG:error:. Success means a validated local
    /// copy is durable and represented on the line; a failed write never hangs.
    @objc(addPNG:error:)
    public func addPNG(_ png: Data) throws {
        guard !invalidated else { throw BroShelfStorage.error("截图收纳已经关闭。") }
        try BroShelfStorage.validatePNG(png)
        let url = try storage.add(png)
        if monitor {
            panel?.placeOnScreen()
            updateCapacity()
        }
        guard line.hang(url, quietly: !monitor) != nil else {
            try? storage.remove(url)
            throw BroShelfStorage.error("截图未能加入收纳。")
        }
        if line.liveCount > line.maxItems || storage.byteCount(URLs) > BroShelfStorage.maximumBytes {
            if let item = line.items.first(where: { $0.url == url }) { line.discard(item.id, quietly: true) }
            throw BroShelfStorage.error("截图收纳空间不足，请移除部分截图后重试。")
        }
        // Eviction can keep the count unchanged. Every successful capture,
        // including one added to a full line, still gets its own short peek.
        if monitor {
            wanted = true
            refresh()
            reveal(peekFor: 2.5)
        }
    }

    @objc public func invalidate() {
        guard !invalidated else { return }
        invalidated = true
        stopMouseTracking()
        hotKey = nil
        for token in clickMonitors { NSEvent.removeMonitor(token) }
        clickMonitors.removeAll()
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        cancellables.removeAll()
        panel?.orderOut(nil)
        panel = nil
        line.actionHandler = nil
        line.statusHandler = nil
        line.onFall = nil
        if monitor {
            CaptureFlight.cancelAll()
            Markup.shared.onSaved = { _ in }
            Markup.shared.invalidate()
        }
    }

    private func itemsChanged() {
        guard !invalidated, panel != nil else { return }
        if line.liveCount == 0 && !keepOpen {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                guard let self, self.line.liveCount == 0, !self.keepOpen else { return }
                self.wanted = false
                self.refresh()
            }
        }
    }

    private func fall(_ item: Pegged) {
        guard !captureActive, isPresent, isRevealed, !item.flying, let screen = panel?.screen,
              let card = cardFrame(for: item.id),
              let image = item.thumb.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        CaptureFlight.fall(image: image, card: card, tilt: CGFloat(item.tilt), on: screen)
    }

    private func cardFrame(for id: UUID) -> CGRect? {
        guard let panel, let index = line.items.firstIndex(where: { $0.id == id }) else { return nil }
        let width = panel.frame.width
        let x = Layout.x(index: index, count: line.items.count, width: width)
        let viewTop = Layout.ropeY(x: x, width: width) - Layout.pinAbove
        let cardTop = viewTop + PeggedView.cardOffsetBelowTop
        let size = PeggedView.cardSize(for: line.items[index].thumb.size)
        return CGRect(x: panel.frame.minX + x - size.width / 2,
                      y: panel.frame.maxY - cardTop - size.height,
                      width: size.width, height: size.height)
    }

    private func refresh() {
        guard monitor, !invalidated, let panel else { return }
        let screen = panel.screen ?? LinePanel.screenUnderPointer()
        let blocked = captureActive || screen.map(Self.fullScreenIsActive(on:)) == true
        if wanted && !blocked { present() } else { dismiss() }
        if wanted && !captureActive { startMouseTracking() } else { stopMouseTracking() }
    }

    /// Public AppKit/window-server hints only. Spaces exclusions on LinePanel
    /// remain the primary protection; a borderless full-screen app is also
    /// suppressed conservatively when it covers the complete target display.
    static func fullScreenIsActive(on screen: NSScreen) -> Bool {
        if NSApp?.currentSystemPresentationOptions.contains(.fullScreen) == true { return true }
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier,
              let main = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let target = CGRect(x: screen.frame.minX, y: main.frame.maxY - screen.frame.maxY,
                            width: screen.frame.width, height: screen.frame.height)
        return windows.contains { info in
            guard (info[kCGWindowOwnerPID as String] as? Int32) == pid,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let value = info[kCGWindowBounds as String],
                  CFGetTypeID(value as CFTypeRef) == CFDictionaryGetTypeID(),
                  let rect = CGRect(dictionaryRepresentation: value as! CFDictionary) else { return false }
            return rect.minX <= target.minX + 1 && rect.minY <= target.minY + 1 &&
                rect.maxX >= target.maxX - 1 && rect.maxY >= target.maxY - 1
        }
    }

    private func present() {
        guard !isPresent, !captureActive else { return }
        isPresent = true
        panel?.alphaValue = 1
        panel?.orderFrontRegardless()
    }

    private func dismiss() {
        guard isPresent else { return }
        isPresent = false
        setRevealed(false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, !self.isPresent else { return }
            self.panel?.orderOut(nil)
        }
    }

    private func reveal(pinned: Bool = false, peekFor seconds: TimeInterval = 0) {
        guard isPresent else { return }
        if pinned { self.pinned = true }
        if seconds > 0 { peekUntil = Date().addingTimeInterval(seconds) }
        awaySince = nil
        setRevealed(true)
    }

    private func setRevealed(_ on: Bool) {
        guard on != isRevealed else { return }
        isRevealed = on
        line.revealed = on
        if !on {
            pinned = false
            peekUntil = .distantPast
            panel?.ignoresMouseEvents = true
        }
        if mouseTimer != nil { startMouseTracking() }
    }

    @objc public func toggle() {
        guard monitor, !invalidated, !captureActive else { return }
        if isRevealed {
            setRevealed(false)
            if line.liveCount == 0 {
                keepOpen = false
                wanted = false
                refresh()
            }
        } else {
            keepOpen = true
            wanted = true
            panel?.placeOnScreen()
            updateCapacity()
            refresh()
            reveal(pinned: true)
        }
    }

    private func startMouseTracking() {
        let desired: TimeInterval = isRevealed ? (1.0 / 30.0) : 0.1
        if mouseTimer != nil && mouseTimerInterval == desired { return }
        mouseTimer?.invalidate()
        let timer = Timer(timeInterval: desired, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        mouseTimer = timer
        mouseTimerInterval = desired
    }

    private func stopMouseTracking() {
        mouseTimer?.invalidate()
        mouseTimer = nil
        mouseTimerInterval = 0
        panel?.ignoresMouseEvents = true
    }

    private static let revealDelay: TimeInterval = 0.25
    static func menuBarBand(of screen: NSScreen) -> NSRect {
        var h = screen.frame.maxY - screen.visibleFrame.maxY
        if h < 1 { h = max(NSStatusBar.system.thickness, screen.safeAreaInsets.top) }
        return NSRect(x: screen.frame.minX, y: screen.frame.maxY - h, width: screen.frame.width, height: h)
    }

    private func watchMenuBarClicks() {
        let handler: (NSEvent?) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let p = NSEvent.mouseLocation
                guard NSScreen.screens.contains(where: { NSMouseInRect(p, Self.menuBarBand(of: $0), false) }) else { return }
                self.menuBarSuppressed = true
                self.hotZoneSince = nil
                if self.isRevealed {
                    self.pinned = false
                    self.setRevealed(false)
                }
            }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: handler) { clickMonitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { event in handler(event); return event }) { clickMonitors.append(local) }
    }
    private static let retractDelay: TimeInterval = 0.5

    private func tick() {
        guard !captureActive, !invalidated, let panel else { return }
        if capacityUpdatePending && !interactionBusy { updateCapacity() }
        let mouse = NSEvent.mouseLocation
        let now = Date()
        let screenUnderPointer = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
        let inMenuBar = screenUnderPointer.map { NSMouseInRect(mouse, Self.menuBarBand(of: $0), false) } ?? false
        if !inMenuBar { menuBarSuppressed = false }
        guard isRevealed else {
            if let screen = screenUnderPointer, inMenuBar, !menuBarSuppressed {
                let since = hotZoneSince ?? now
                hotZoneSince = since
                if now.timeIntervalSince(since) >= Self.revealDelay {
                    hotZoneSince = nil
                    guard !Self.fullScreenIsActive(on: screen) else { return }
                    if panel.screen != screen { panel.placeOnScreen(); updateCapacity() }
                    refresh()
                    reveal()
                }
            } else { hotZoneSince = nil }
            return
        }
        updateMousePassThrough(mouse)
        var zone = panel.frame
        if let screen = panel.screen { zone.size.height = screen.frame.maxY - zone.minY }
        let inside = NSMouseInRect(mouse, zone, false)
        if inside && pinned { pinned = false }
        let busy = pinned || GrabView.isDragging || line.pressedID != nil || now < peekUntil
        if inside || busy { awaySince = nil } else {
            let since = awaySince ?? now
            awaySince = since
            if now.timeIntervalSince(since) >= Self.retractDelay { awaySince = nil; setRevealed(false) }
        }
    }

    private func updateMousePassThrough(_ mouse: NSPoint) {
        guard !GrabView.isDragging, let panel else { return }
        let local = panel.convertPoint(fromScreen: mouse)
        let flipped = CGPoint(x: local.x, y: panel.frame.height - local.y)
        let overPhoto = line.hitRects.values.contains { $0.insetBy(dx: -4, dy: -4).contains(flipped) }
        if panel.ignoresMouseEvents == overPhoto { panel.ignoresMouseEvents = !overPhoto }
    }

    private func updateCapacity() {
        guard let panel else { return }
        guard !interactionBusy else { capacityUpdatePending = true; return }
        capacityUpdatePending = false
        line.maxItems = max(3, min(12, Int((panel.frame.width - 200) / Layout.spacing)))
    }
}

/// Private-file boundary added for the Bro integration. The original Line
/// persists an array of file paths; this restricts every path to generated
/// names in Bro's own directory and opens files without following symlinks.
final class BroShelfStorage {
    static let maximumBytes = 256 * 1024 * 1024
    static let maximumPNGBytes = 256 * 1024 * 1024
    static let maximumPixels = 64 * 1024 * 1024
    static let defaultDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("local.yichen.TencentCapture/Screenshots", isDirectory: true)
    let directory: URL
    let defaults: UserDefaults
    let storeKey: String
    private var descriptor: Int32 = -1
    private var initializationError: Error?

    init(directory: URL, defaults: UserDefaults) {
        self.directory = directory.standardizedFileURL
        self.defaults = defaults
        storeKey = "broShelf.pegged." + SHA256.hash(data: Data(self.directory.path.utf8)).map { String(format: "%02x", $0) }.joined()
        do {
            guard directory.isFileURL, directory.path == directory.standardizedFileURL.path else { throw Self.error("收纳目录路径无效。") }
            try Self.prepareDirectory(self.directory)
            descriptor = Darwin.open(self.directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard descriptor >= 0 else { throw Self.posixError() }
            guard fchmod(descriptor, 0o700) == 0 else { throw Self.posixError() }
        } catch { initializationError = error }
    }
    deinit { if descriptor >= 0 { Darwin.close(descriptor) } }
    static func error(_ message: String) -> NSError { NSError(domain: "BroScreenshotShelf", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    private static func posixError() -> NSError { NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }

    private static func prepareDirectory(_ url: URL) throws {
        var current = URL(fileURLWithPath: "/", isDirectory: true)
        for part in url.pathComponents.dropFirst() {
            guard part != ".", part != ".." else { throw error("收纳目录路径无效。") }
            current.appendPathComponent(part, isDirectory: true)
            var info = stat()
            if lstat(current.path, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFDIR else { throw error("收纳目录不能使用符号链接。") }
            } else {
                guard errno == ENOENT, mkdir(current.path, 0o700) == 0 else { throw posixError() }
            }
        }
    }

    private func checkDirectory() throws {
        if let initializationError { throw initializationError }
        guard descriptor >= 0 else { throw Self.error("收纳目录不可用。") }
        var actual = stat(), opened = stat()
        guard lstat(directory.path, &actual) == 0, fstat(descriptor, &opened) == 0,
              actual.st_mode & S_IFMT == S_IFDIR,
              actual.st_dev == opened.st_dev, actual.st_ino == opened.st_ino,
              directory.resolvingSymlinksInPath().path == directory.path else { throw Self.error("收纳目录已变化，请重启后重试。") }
    }

    var isAvailable: Bool { (try? checkDirectory()) != nil }

    private func name(_ url: URL) -> String? {
        guard url.isFileURL, url.path == url.standardizedFileURL.path,
              url.deletingLastPathComponent().path == directory.path else { return nil }
        let name = url.lastPathComponent
        guard name.hasPrefix("bro-"), name.hasSuffix(".png"), name.count == 44,
              UUID(uuidString: String(name.dropFirst(4).dropLast(4))) != nil else { return nil }
        return name
    }
    func isOwned(_ url: URL) -> Bool {
        guard (try? checkDirectory()) != nil, let name = name(url) else { return false }
        var info = stat()
        return fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 && info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1
    }
    static func validatePNG(_ data: Data) throws {
        let signature: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
        guard data.count > 8, data.count <= maximumPNGBytes, Array(data.prefix(8)) == signature,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0,
              width <= maximumPixels / height,
              makeThumbnail(data) != nil else { throw error("截图数据不是完整有效的 PNG，或尺寸过大。") }
    }
    enum ReadResult {
        case valid(Data)
        case invalid
        case unavailable
    }
    func read(_ url: URL) -> Data? {
        if case let .valid(data) = readResult(url) { return data }
        return nil
    }
    /// Missing, damaged and foreign files may leave the index. A transient
    /// access/I/O failure must retain it so the next launch can recover.
    func readResult(_ url: URL) -> ReadResult {
        guard let name = name(url) else { return .invalid }
        guard isAvailable else { return .unavailable }
        let fd = openat(descriptor, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return errno == ENOENT || errno == ELOOP ? .invalid : .unavailable }
        defer { Darwin.close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { return .unavailable }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_size > 0, info.st_size <= Self.maximumPNGBytes else { return .invalid }
        var data = Data(count: Int(info.st_size))
        let success = data.withUnsafeMutableBytes { bytes -> Bool in
            var offset = 0
            while offset < bytes.count {
                let amount = Darwin.read(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if amount < 0 && errno == EINTR { continue }
                guard amount > 0 else { return false }
                offset += amount
            }
            return true
        }
        guard success else { return .unavailable }
        guard (try? Self.validatePNG(data)) != nil else { return .invalid }
        return .valid(data)
    }
    func add(_ png: Data) throws -> URL {
        let url = directory.appendingPathComponent("bro-\(UUID().uuidString).png")
        try write(png, to: url, replacing: false)
        return url
    }
    func replace(_ url: URL, png: Data) throws { try write(png, to: url, replacing: true) }
    private func write(_ png: Data, to url: URL, replacing: Bool) throws {
        try checkDirectory()
        try Self.validatePNG(png)
        guard let name = name(url), !replacing || isOwned(url) else { throw Self.error("收纳文件路径无效。") }
        var existing = stat()
        if !replacing && fstatat(descriptor, name, &existing, AT_SYMLINK_NOFOLLOW) == 0 { throw Self.error("收纳文件已存在。") }
        let temporary = ".bro-\(UUID().uuidString).tmp"
        let fd = openat(descriptor, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Self.posixError() }
        defer { Darwin.close(fd); unlinkat(descriptor, temporary, 0) }
        try png.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let amount = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if amount < 0 && errno == EINTR { continue }
                guard amount > 0 else { throw Self.posixError() }
                offset += amount
            }
        }
        guard fsync(fd) == 0 else { throw Self.posixError() }
        try checkDirectory()
        guard !replacing || isOwned(url) else { throw Self.error("收纳文件已变化。") }
        guard renameat(descriptor, temporary, descriptor, name) == 0 else { throw Self.posixError() }
        _ = fsync(descriptor)
    }
    func remove(_ url: URL) throws {
        try checkDirectory()
        guard let name = name(url), isOwned(url) else { throw Self.error("仅可移除本地收纳副本。") }
        guard unlinkat(descriptor, name, 0) == 0 else { throw Self.posixError() }
    }
    func byteCount(_ urls: [URL]) -> Int {
        urls.reduce(0) { total, url in
            guard let name = name(url), isOwned(url) else { return total }
            var info = stat()
            guard fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return total }
            return total + Int(info.st_size)
        }
    }
    func cleanOrphans(keeping urls: [URL]) {
        guard (try? checkDirectory()) != nil,
              let candidates = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        let keep = Set(urls)
        for url in candidates where !keep.contains(url) && isOwned(url) { try? remove(url) }
    }
}

/// monitor:NO is an isolated, windowless QA mode. Its upstream path-list
/// persistence survives facade recreation without writing real preferences.
private final class BroShelfMemoryDefaults: UserDefaults {
    static let shared = BroShelfMemoryDefaults()
    private var values: [String: Any] = [:]
    override func stringArray(forKey defaultName: String) -> [String]? { values[defaultName] as? [String] }
    override func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
}
