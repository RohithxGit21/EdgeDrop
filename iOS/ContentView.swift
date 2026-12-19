import PhotosUI
import SwiftUI

@main
struct EdgeDropApp: App {
    var body: some Scene {
        WindowGroup { RootView() }
    }
}

struct RootView: View {
    @State private var thrower = Thrower()

    var body: some View {
        GeometryReader { geo in
            TabView {
                PhotosTab(thrower: thrower)
                    .tabItem { Label("Photos", systemImage: "photo.on.rectangle") }
                WebTab(thrower: thrower)
                    .tabItem { Label("Web", systemImage: "safari") }
                VideoTab(thrower: thrower)
                    .tabItem { Label("Video", systemImage: "play.rectangle") }
            }
            .overlay { ThrowOverlay(thrower: thrower) }
            .onAppear { thrower.screen = geo.size }
            .onChange(of: geo.size) { _, size in thrower.screen = size }
        }
        .ignoresSafeArea()   // so this view's coordinates match the gesture's .global ones
    }
}

struct PhotosTab: View {
    let thrower: Thrower
    @State private var items: [PhotosPickerItem] = []

    var body: some View {
        let sender = thrower.sender
        NavigationStack {
            ScrollView {
                if sender.photos.isEmpty {
                    ContentUnavailableView("No photos yet", systemImage: "photo.on.rectangle",
                                           description: Text("Tap + to add photos. Then hold one and fling it off the right edge."))
                        .padding(.top, 120)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 105), spacing: 6)], spacing: 6) {
                    ForEach(sender.photos) { photo in
                        Cell(photo: photo, progress: sender.progress[photo.id], result: sender.result[photo.id],
                             lifted: thrower.drag?.item.sourceID == photo.id)
                            .throwable(thrower) {
                                Throwable(sourceID: photo.id, art: photo.art, preview: photo.preview, payload: .photo(photo))
                            }
                    }
                }
                .padding(6)
            }
            .navigationTitle("EdgeDrop")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { StatusPill(mac: sender.connectedMac) }
                ToolbarItem(placement: .topBarTrailing) {
                    PhotosPicker(selection: $items, maxSelectionCount: 30, matching: .images) {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .onChange(of: items) { _, picked in
            guard !picked.isEmpty else { return }
            Task {
                await sender.load(picked)
                items = []
            }
        }
    }
}

private struct Cell: View {
    let photo: Photo
    let progress: Double?
    let result: Bool?
    let lifted: Bool

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { Image(uiImage: photo.preview).resizable().scaledToFill() }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .opacity(lifted ? 0.3 : 1)
            .overlay {
                if let progress {
                    ProgressRing(progress: progress)
                } else if let result {
                    ResultBadge(ok: result)
                }
            }
            .animation(.spring, value: result)
    }
}

struct ResultBadge: View {
    let ok: Bool

    var body: some View {
        Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
            .font(.system(size: 36))
            .foregroundStyle(.white, ok ? .green : .red)
            .transition(.scale.combined(with: .opacity))
    }
}
