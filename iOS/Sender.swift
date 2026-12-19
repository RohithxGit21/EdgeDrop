import PhotosUI
import SwiftUI
import UIKit

struct Photo: Identifiable {
    let id = UUID()
    let preview: UIImage    // upright, max 600 px: for the grid and the effects
    let art: Art
    let data: Data          // original bytes: this is what gets sent
    let ext: String
}

@Observable
final class Sender {
    let link = PeerLink(advertise: false)
    var photos: [Photo] = []
    var progress: [UUID: Double] = [:]
    var result: [UUID: Bool] = [:]
    var picker = EffectPicker()
    @ObservationIgnored private var watchers: [UUID: NSKeyValueObservation] = [:]

    var connectedMac: String? { link.connected.first }

    func sendPhoto(_ photo: Photo, transfer: UUID, effect: Effect) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(transfer.uuidString).\(photo.ext)")
        guard (try? photo.data.write(to: url)) != nil else { return finish(photo.id, transfer: transfer, ok: false) }
        sendFile(url, sourceID: photo.id, transfer: transfer, effect: effect,
                 filename: "IMG_\(transfer.uuidString.prefix(6)).\(photo.ext)", deleteAfter: true)
    }

    /// Sends a file and tracks its progress under `sourceID` (the photo or tab that shows the ring).
    func sendFile(_ url: URL, sourceID: UUID, transfer: UUID, effect: Effect, filename: String, deleteAfter: Bool) {
        let name = ResourceName.make(id: transfer, effect: effect, filename: filename)
        progress[sourceID] = 0
        result[sourceID] = nil
        let p = link.sendFile(url, name: name) { [weak self] error in
            if deleteAfter { try? FileManager.default.removeItem(at: url) }
            self?.finish(sourceID, transfer: transfer, ok: error == nil)
        }
        watchers[transfer] = p?.observe(\.fractionCompleted) { [weak self] p, _ in
            let f = p.fractionCompleted
            DispatchQueue.main.async { if self?.progress[sourceID] != nil { self?.progress[sourceID] = f } }
        }
    }

    func finish(_ id: UUID, transfer: UUID, ok: Bool) {
        watchers[transfer] = nil
        progress[id] = nil
        result[id] = ok
        UINotificationFeedbackGenerator().notificationOccurred(ok ? .success : .error)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            if self?.progress[id] == nil { self?.result[id] = nil }
        }
    }

    @MainActor
    func load(_ items: [PhotosPickerItem]) async {
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { continue }
            let preview = image.normalized(maxSide: 600)
            let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
            photos.append(Photo(preview: preview, art: Art(preview), data: data, ext: ext))
        }
    }
}

extension UIImage {
    /// Redraws upright (EXIF orientation applied) and no larger than `maxSide`.
    func normalized(maxSide: CGFloat) -> UIImage {
        let scale = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}
