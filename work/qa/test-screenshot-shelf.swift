import AppKit
import ImageIO
import UniformTypeIdentifiers
import Darwin

@main
struct ScreenshotShelfTests {
    @MainActor static func main() throws {
        let fm = FileManager.default
        // Keep fixtures beside the test executable in the task's QA directory.
        // macOS normalizes /private/var back to the /var symlink, which is not
        // an admissible production shelf path.
        let qaDirectory = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let root = qaDirectory.appendingPathComponent("bro-shelf-qa-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        var checks = 0
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            precondition(condition(), message)
            checks += 1
        }
        func expectFailure(_ message: String, _ body: () throws -> Void) {
            do { try body(); preconditionFailure(message) } catch { checks += 1 }
        }
        func png(_ seed: UInt8) -> Data {
            var pixels = [UInt8](repeating: 255, count: 16 * 16 * 4)
            for i in stride(from: 0, to: pixels.count, by: 4) { pixels[i] = seed; pixels[i + 1] = 255 - seed }
            let provider = CGDataProvider(data: Data(pixels) as CFData)!
            let image = CGImage(width: 16, height: 16, bitsPerComponent: 8, bitsPerPixel: 32,
                                bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
            let output = NSMutableData()
            let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, image, nil)
            precondition(CGImageDestinationFinalize(destination))
            return output as Data
        }
        let args = CommandLine.arguments
        if args.count == 4 && (args[1] == "--persist-write" || args[1] == "--persist-read") {
            let defaults = UserDefaults(suiteName: args[3])!
            let store = BroShelfStorage(directory: URL(fileURLWithPath: args[2]), defaults: defaults)
            let line = Line(storage: store, animate: false)
            if args[1] == "--persist-write" {
                for seed in 60...71 {
                    let url = try store.add(png(UInt8(seed)))
                    expect(line.hang(url, quietly: true) != nil, "persist writer adds valid PNG")
                }
                expect(defaults.synchronize(), "persist writer flushes isolated suite")
            } else {
                expect(line.liveCount == 12, "a fresh process restores all 12 saved paths")
                expect(line.items.last.flatMap { store.read($0.url) } == png(71), "fresh process restores exact last bytes")
            }
            print("PASS \(args[1]) isolated UserDefaults suite; \(checks) checks")
            return
        }
        let directory = root.appendingPathComponent("Screenshots", isDirectory: true)
        let first = png(10)
        let shelf = TCScreenshotShelf(directoryURL: directory, monitor: false)
        expect(shelf.count == 0 && shelf.latestPNG == nil, "empty startup")
        expect(!shelf.interactionBusy, "windowless init starts no interaction")
        try shelf.addPNG(first)
        expect(shelf.count == 1 && shelf.latestPNG == first, "valid success persisted")
        let source = shelf.URLs[0]
        expect(fm.fileExists(atPath: source.path), "reported success exists on disk")
        let mode = (try fm.attributesOfItem(atPath: source.path)[.posixPermissions] as! NSNumber).intValue
        let folderMode = (try fm.attributesOfItem(atPath: directory.path)[.posixPermissions] as! NSNumber).intValue
        expect(mode == 0o600 && folderMode == 0o700, "private file and directory modes")
        expectFailure("invalid data must fail") { try shelf.addPNG(Data("not PNG".utf8)) }
        expectFailure("truncated PNG must fail") { try shelf.addPNG(Data(first.prefix(30))) }
        expect(shelf.count == 1 && shelf.latestPNG == first, "invalid captures keep last screenshot")
        // A cancelled capture does not call addPNG; hiding and revealing changes no data.
        shelf.captureActive = true
        shelf.toggle()
        shelf.captureActive = false
        expect(shelf.count == 1 && shelf.URLs.first == source, "cancel/hide retains cached image")
        let copy = root.appendingPathComponent("user-saved.png")
        try fm.copyItem(at: source, to: copy)
        expect((try? Data(contentsOf: copy)) == first, "file URL copy preserves payload")
        shelf.invalidate()
        expectFailure("invalidate rejects late capture") { try shelf.addPNG(png(11)) }
        let restored = TCScreenshotShelf(directoryURL: directory, monitor: false)
        expect(restored.count == 1 && restored.latestPNG == first, "in-memory QA index restores across facade recreation")
        for seed in 11...23 { try restored.addPNG(png(UInt8(seed))) }
        try restored.addPNG(png(23))
        expect(restored.count == 12, "same content from separate capture is an independent item")
        expect(restored.count == 12, "upstream maximum of 12 enforced")
        expect(!fm.fileExists(atPath: source.path), "only evicted local cache removed")
        expect(fm.fileExists(atPath: copy.path), "exported user copy survives eviction")
        let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        expect(files.count == 12, "capacity does not leak orphan PNG files")
        let bad = restored.URLs[0]
        try Data("damaged".utf8).write(to: bad)
        let attack = restored.URLs[1]
        try fm.removeItem(at: attack)
        try fm.createSymbolicLink(at: attack, withDestinationURL: copy)
        restored.invalidate()
        let recovered = TCScreenshotShelf(directoryURL: directory, monitor: false)
        expect(recovered.count == 10, "restore ignores corrupt and symbolic-link paths")
        expect((try? Data(contentsOf: copy)) == first, "recovery never changes external source")
        expect(fm.fileExists(atPath: attack.path), "recovery does not follow or remove symlink")
        recovered.invalidate()

        // Low-level malicious persisted paths are rejected even when preferences are tampered.
        let suiteName = "bro-shelf-qa-\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        defer { testDefaults.removePersistentDomain(forName: suiteName) }
        let isolated = root.appendingPathComponent("isolated")
        let store = BroShelfStorage(directory: isolated, defaults: testDefaults)
        defer { testDefaults.removeObject(forKey: store.storeKey) }
        let own = try store.add(png(41))
        testDefaults.set([copy.path, own.path], forKey: store.storeKey)
        let line = Line(storage: store, animate: false)
        expect(line.liveCount == 1 && line.items.first?.url == own, "external persisted path ignored")
        expect(!store.isOwned(copy), "foreign source rejected")
        let traversal = URL(fileURLWithPath: isolated.path + "/../user-saved.png")
        expect(!store.isOwned(traversal), "path traversal rejected")
        let hardlink = isolated.appendingPathComponent("bro-\(UUID().uuidString).png")
        try fm.linkItem(at: copy, to: hardlink)
        expect(!store.isOwned(hardlink) && store.read(hardlink) == nil, "hardlink source rejected")
        expectFailure("foreign removal must fail") { try store.remove(copy) }
        if let id = line.items.first?.id { line.discard(id, quietly: true) }
        expect(line.liveCount == 0 && !fm.fileExists(atPath: own.path), "cross removes local cached copy")
        expect(fm.fileExists(atPath: copy.path), "cross preserves user file")

        // Revoking the directory after initialization must never report success.
        let blockedDirectory = root.appendingPathComponent("blocked")
        let blocked = TCScreenshotShelf(directoryURL: blockedDirectory, monitor: false)
        try fm.removeItem(at: blockedDirectory)
        try Data("file".utf8).write(to: blockedDirectory)
        expectFailure("write failure must be surfaced") { try blocked.addPNG(first) }
        expect(blocked.count == 0, "failed write not hung")
        blocked.invalidate()
        let linkedDirectory = root.appendingPathComponent("linked")
        try fm.createSymbolicLink(at: linkedDirectory, withDestinationURL: isolated)
        let linked = TCScreenshotShelf(directoryURL: linkedDirectory, monitor: false)
        expectFailure("symlink directory rejected") { try linked.addPNG(first) }
        expect(linked.count == 0, "symlink directory remains empty")
        linked.invalidate()

        // A temporarily unreadable entry must survive every index save, and
        // orphan cleanup must wait until all indexed entries were inspected.
        let transientDirectory = root.appendingPathComponent("transient")
        let transientStore = BroShelfStorage(directory: transientDirectory, defaults: testDefaults)
        let inaccessible = try transientStore.add(png(50))
        let readable = try transientStore.add(png(51))
        let orphan = try transientStore.add(png(52))
        testDefaults.set([inaccessible.path, readable.path], forKey: transientStore.storeKey)
        expect(chmod(inaccessible.path, 0) == 0, "fixture denies one file read")
        defer { _ = chmod(inaccessible.path, 0o600) }
        let partial = Line(storage: transientStore, animate: false)
        expect(partial.liveCount == 1, "unreadable file does not prevent other items restoring")
        expect(testDefaults.stringArray(forKey: transientStore.storeKey) == [inaccessible.path, readable.path], "temporarily unreadable index retained")
        expect(fm.fileExists(atPath: orphan.path), "partial restore skips orphan cleanup")
        let fresh = try transientStore.add(png(53))
        expect(partial.hang(fresh, quietly: true) != nil, "new capture remains available during partial restore")
        expect(testDefaults.stringArray(forKey: transientStore.storeKey) == [inaccessible.path, readable.path, fresh.path], "later save retains unreadable path and order")
        expect(chmod(inaccessible.path, 0o600) == 0, "fixture restores file read")
        let complete = Line(storage: transientStore, animate: false)
        expect(complete.liveCount == 3, "next restore recovers transient entry")
        expect(!fm.fileExists(atPath: orphan.path), "complete restore cleans only genuine orphan")

        // A whole-directory failure must not replace the durable index by [].
        let parkedDirectory = root.appendingPathComponent("transient-parked")
        let originalIndex = testDefaults.stringArray(forKey: transientStore.storeKey)
        try fm.moveItem(at: transientDirectory, to: parkedDirectory)
        try Data("temporarily inaccessible directory".utf8).write(to: transientDirectory)
        let unavailableStore = BroShelfStorage(directory: transientDirectory, defaults: testDefaults)
        let unavailable = Line(storage: unavailableStore, animate: false)
        expect(unavailable.liveCount == 0, "unavailable directory restores no phantom items")
        expect(testDefaults.stringArray(forKey: transientStore.storeKey) == originalIndex, "unavailable directory preserves full persisted index")
        try fm.removeItem(at: transientDirectory)
        try fm.moveItem(at: parkedDirectory, to: transientDirectory)
        let availableAgain = Line(storage: BroShelfStorage(directory: transientDirectory, defaults: testDefaults), animate: false)
        expect(availableAgain.liveCount == 3, "directory recovery restores all retained entries")

        // Capacity must terminate when eviction cannot remove the oldest file.
        let evictionDirectory = root.appendingPathComponent("eviction")
        let evictionStore = BroShelfStorage(directory: evictionDirectory, defaults: testDefaults)
        let evictionLine = Line(storage: evictionStore, animate: false)
        for seed in 80...81 {
            let url = try evictionStore.add(png(UInt8(seed)))
            expect(evictionLine.hang(url, quietly: true) != nil, "capacity fixture adds PNG")
        }
        var removalErrors = 0
        evictionLine.statusHandler = { _ in removalErrors += 1 }
        expect(chmod(evictionDirectory.path, 0o500) == 0, "fixture denies eviction write")
        defer { _ = chmod(evictionDirectory.path, 0o700) }
        evictionLine.maxItems = 1
        expect(evictionLine.liveCount == 2 && removalErrors == 1, "failed eviction terminates without dropping index")
        expect(chmod(evictionDirectory.path, 0o700) == 0, "fixture restores eviction write")
        evictionLine.maxItems = 1
        expect(evictionLine.liveCount == 1, "capacity recovers after write access restored")
        expect(BroShelfStorage.maximumPixels == 64 * 1024 * 1024 && BroShelfStorage.maximumPNGBytes == 256 * 1024 * 1024 && BroShelfStorage.maximumBytes == 256 * 1024 * 1024, "decoded pixels and encoded/cache byte caps agree")

        let processDirectory = root.appendingPathComponent("process-persistence")
        for mode in ["--persist-write", "--persist-read"] {
            let child = Process()
            child.executableURL = URL(fileURLWithPath: args[0])
            child.arguments = [mode, processDirectory.path, suiteName]
            try child.run()
            child.waitUntilExit()
            expect(child.terminationReason == .exit && child.terminationStatus == 0, "independent process \(mode) passes")
        }
        print("Screenshot shelf: \(checks) checks passed (synthetic PNG, isolated storage, monitor:NO plus independent process persistence).")
    }
}
