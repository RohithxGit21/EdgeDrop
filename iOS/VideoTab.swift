import AVKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Plays a video from Photos. Flick the corner card and it keeps playing on the Mac from the same second.
struct VideoTab: View {
    let thrower: Thrower
    @State private var video = VideoModel()
    @State private var item: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            Group {
                if let player = video.player {
                    VideoPlayer(player: player)
                } else if video.loading {
                    ProgressView("Loading video…")
                } else {
                    ContentUnavailableView("No video yet", systemImage: "play.rectangle",
                                           description: Text("Tap + to pick a video. While it plays, hold the corner card and flick it right."))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if video.player != nil {
                    ThrowHandle(art: video.art, progress: thrower.sender.progress[video.id])
                        .overlay { if let ok = thrower.sender.result[video.id] { ResultBadge(ok: ok) } }
                        .opacity(thrower.drag?.item.sourceID == video.id ? 0.3 : 1)
                        .throwable(thrower) { video.throwable() }
                        .padding(.bottom, 60)   // clear the player controls
                }
            }
            .navigationTitle("Video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { StatusPill(mac: thrower.sender.connectedMac) }
                ToolbarItem(placement: .topBarTrailing) {
                    PhotosPicker(selection: $item, matching: .videos) { Image(systemName: "plus") }
                }
            }
        }
        .onChange(of: item) { _, picked in
            guard let picked else { return }
            Task {
                await video.load(picked)
                item = nil
            }
        }
    }
}

@Observable
final class VideoModel {
    let id = UUID()
    var player: AVPlayer?
    var art: Art?
    var loading = false
    @ObservationIgnored private var url: URL?
    @ObservationIgnored private var preview: UIImage?
    @ObservationIgnored private var observer: Any?

    @MainActor
    func load(_ item: PhotosPickerItem) async {
        loading = true
        defer { loading = false }
        guard let movie = try? await item.loadTransferable(type: Movie.self) else { return }
        if let observer, let player { player.removeTimeObserver(observer) }
        if let url { try? FileManager.default.removeItem(at: url) }   // the previous copy

        let player = AVPlayer(url: movie.url)
        url = movie.url
        self.player = player
        await snapshot()
        // Refresh the card picture once a second so it always shows the current frame.
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 600), queue: .main) { [weak self] _ in
            Task { await self?.snapshot() }
        }
        player.play()
    }

    @MainActor
    func snapshot() async {
        guard let url, let player else { return }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        guard let (cg, _) = try? await generator.image(at: player.currentTime()) else { return }
        let image = UIImage(cgImage: cg)
        preview = image
        art = Art(image)
    }

    func throwable() -> Throwable? {
        guard let art, let preview, let url, let player else { return nil }
        return Throwable(sourceID: id, art: art, preview: preview, payload: .video(url, player))
    }
}

/// A video file copied out of the photo library into our temp folder.
struct Movie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return Movie(url: copy)
        }
    }
}
