import AppKit
import AVKit
import ImageIO
import Observation
import UniformTypeIdentifiers

/// Tracks every incoming transfer: saves photos and videos to ~/Downloads/EdgeDrop,
/// opens thrown web pages, and plays thrown videos from the second they left the phone.
@Observable
final class Receiver {
    struct Transfer: Identifiable {
        let id: UUID
        var effect: Effect
        var art: Art?
        var aspect = 4.0 / 3.0
        var y = 0.5
        var peek = 0.0
        var committed = false
        var progress = 0.0
        var phase = EffectPhase.flying
        var gone = false          // flying off toward the Downloads corner
        var time = 0.0            // video start position from the phone
    }

    private enum Saved { case image(NSImage), movie(URL) }

    static let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("EdgeDrop", isDirectory: true)

    var transfers: [Transfer] = []
    let link = PeerLink(advertise: true)
    @ObservationIgnored private var watchers: [UUID: NSKeyValueObservation] = [:]
    @ObservationIgnored private var playerWindows: [NSWindow] = []

    init() {
        link.onMessage = { [weak self] in self?.handle($0) }
        link.onIncoming = { [weak self] in self?.incoming($0, $1) }
        link.onReceived = { [weak self] in self?.received($0, $1, $2) }
    }

    private func handle(_ w: Wire) {
        switch w.kind {
        case .hello:
            return   // handled inside PeerLink
        case .start:
            let i = slot(w.id, effect: w.effect)
            if let e = w.effect { transfers[i].effect = e }
            if let d = w.thumb, let img = NSImage(data: d) { transfers[i].art = Art(img) }
            if let a = w.aspect, a > 0 { transfers[i].aspect = a }
            // Clear a ghost whose phone vanished mid-drag.
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
                if self?.transfers.first(where: { $0.id == w.id })?.committed == false { self?.remove(w.id, after: 0) }
            }
        case .move:
            update(w.id) {
                $0.y = w.y ?? $0.y
                $0.peek = w.peek ?? $0.peek
            }
        case .end:
            if w.committed == true {
                update(w.id) {
                    $0.committed = true
                    $0.time = w.time ?? $0.time
                }
                if let url = w.url { openPage(w.id, url) }
            } else {
                update(w.id) { $0.peek = 0 }   // finger pulled back: slide the ghost out
                remove(w.id, after: 0.4)
            }
        }
    }

    private func incoming(_ name: String, _ progress: Progress) {
        guard let r = ResourceName.parse(name) else { return }
        let i = slot(r.id, effect: r.effect)
        transfers[i].committed = true
        watchers[r.id] = progress.observe(\.fractionCompleted) { [weak self] p, _ in
            let f = p.fractionCompleted
            DispatchQueue.main.async { self?.update(r.id) { $0.progress = f } }
        }
    }

    private func received(_ name: String, _ temp: URL?, _ error: Error?) {
        guard let r = ResourceName.parse(name) else {
            if let temp { try? FileManager.default.removeItem(at: temp) }
            return
        }
        watchers[r.id] = nil
        guard error == nil, let temp, let saved = save(temp, as: r.filename) else {
            update(r.id) { $0.phase = .failed }
            remove(r.id, after: 1.0)
            return
        }
        update(r.id) {
            if case .image(let image) = saved { $0.art = Art(image) }
            $0.progress = 1
            $0.phase = .landed
        }
        if case .movie(let url) = saved, let t = transfers.first(where: { $0.id == r.id }) {
            play(url, from: t.time, aspect: t.aspect)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in self?.update(r.id) { $0.gone = true } }
        remove(r.id, after: 2.2)
    }

    /// A thrown web page: no bytes to wait for, so run the effect on a short clock, then open it.
    private func openPage(_ id: UUID, _ string: String) {
        // Only web links: a custom scheme from the phone could launch other apps.
        guard let url = URL(string: string), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            update(id) { $0.phase = .failed }
            remove(id, after: 1.0)
            return
        }
        for (i, p) in [0.35, 0.7, 1.0].enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3 * Double(i)) { [weak self] in
                self?.update(id) { $0.progress = p }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            self?.update(id) { $0.phase = .landed }
            NSWorkspace.shared.open(url)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in self?.update(id) { $0.gone = true } }
        remove(id, after: 2.4)
    }

    /// Opens a floating player that continues from where the phone stopped.
    private func play(_ url: URL, from seconds: Double, aspect: Double) {
        let player = AVPlayer(url: url)
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .floating
        let width: CGFloat = 960
        let height = min(max(width / CGFloat(aspect), 300), 900)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = url.lastPathComponent
        window.contentView = view
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.center()
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self, weak window] _ in
            player.pause()   // otherwise audio keeps playing after the window closes
            self?.playerWindows.removeAll { $0 === window }
        }
        playerWindows.append(window)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        player.play()
    }

    /// Moves the file into the EdgeDrop folder. Deletes it and returns nil unless it's an image or a video.
    private func save(_ temp: URL, as filename: String) -> Saved? {
        defer { try? FileManager.default.removeItem(at: temp) }   // no-op once moved
        var filename = filename
        let isMovie = UTType(filenameExtension: (filename as NSString).pathExtension)?.conforms(to: .movie) == true
        var image: NSImage?
        if !isMovie {
            guard let data = try? Data(contentsOf: temp), let img = NSImage(data: data), img.isValid,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }),
                  let ext = type.preferredFilenameExtension else { return nil }
            // The extension comes from the bytes we decoded, not the sender, so an image can't be saved as .html or .command.
            filename = (filename as NSString).deletingPathExtension + "." + ext
            image = img
        }
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        var dest = Self.folder.appendingPathComponent(filename)
        if fm.fileExists(atPath: dest.path) {
            dest = Self.folder.appendingPathComponent(String(UUID().uuidString.prefix(6)) + "-" + filename)
        }
        guard (try? fm.moveItem(at: temp, to: dest)) != nil else { return nil }
        // Mark it as downloaded from elsewhere, so Gatekeeper checks it like a browser download.
        var values = URLResourceValues()
        values.quarantineProperties = [kLSQuarantineAgentNameKey as String: "EdgeDrop",
                                       kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String]
        try? dest.setResourceValues(values)
        return image.map(Saved.image) ?? .movie(dest)
    }

    private func slot(_ id: UUID, effect: Effect?) -> Int {
        if let i = transfers.firstIndex(where: { $0.id == id }) { return i }
        transfers.append(Transfer(id: id, effect: effect ?? .warp))
        return transfers.count - 1
    }

    private func update(_ id: UUID, _ change: (inout Transfer) -> Void) {
        if let i = transfers.firstIndex(where: { $0.id == id }) { change(&transfers[i]) }
    }

    private func remove(_ id: UUID, after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.transfers.removeAll { $0.id == id }
            self?.watchers[id] = nil
        }
    }
}
