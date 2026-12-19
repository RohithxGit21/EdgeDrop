import AVFoundation
import SwiftUI
import UIKit

/// Anything that can be flung off the right edge to the Mac.
struct Throwable {
    enum Payload {
        case photo(Photo)
        case page(URL)                  // already points at the spot that was on screen
        case video(URL, AVPlayer)       // the player gives the second to continue from
    }

    let sourceID: UUID
    let art: Art
    let preview: UIImage
    let payload: Payload

    var aspect: Double { Double(preview.size.width / max(preview.size.height, 1)) }
}

/// Owns the drag-to-send flow for every tab: the live card, the leaving effect, and what gets sent.
@Observable
final class Thrower {
    struct Drag {
        let item: Throwable
        let transfer: UUID
        let effect: Effect
        let start: CGPoint
        var location: CGPoint
    }

    struct Leaving: Identifiable {
        let id: UUID
        let effect: Effect
        let art: Art
        let size: CGSize
        let y: CGFloat
        var progress: Double
    }

    let sender = Sender()
    var drag: Drag?
    var leaving: [Leaving] = []
    var banner: String?
    var screen: CGSize = .zero

    func begin(_ item: Throwable, at point: CGPoint) {
        let d = Drag(item: item, transfer: UUID(), effect: sender.picker.next(), start: point, location: point)
        drag = d
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let thumb = item.preview.normalized(maxSide: 320).jpegData(compressionQuality: 0.6)
        sender.link.send(Wire(kind: .start, id: d.transfer, effect: d.effect, thumb: thumb, aspect: item.aspect), reliable: true)
    }

    func move(to point: CGPoint) {
        guard drag != nil else { return }
        drag?.location = point
        guard let d = drag else { return }
        sender.link.send(Wire(kind: .move, id: d.transfer, y: point.y / max(screen.height, 1), peek: peek(d)), reliable: false)
    }

    func end(predicted: CGPoint) {
        guard let d = drag else { return }
        let wantsSend = peek(d) > 0.35 || predicted.x > screen.width + 60
        let commit = wantsSend && sender.connectedMac != nil

        guard commit else {
            sender.link.send(Wire(kind: .end, id: d.transfer, committed: false), reliable: true)
            if wantsSend { show(sender.link.isPaired ? "No Mac nearby. Open EdgeDrop on your Mac." : "Pair with your Mac first: tap Pair at the top left.") }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { drag?.location = d.start }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                if self?.drag?.transfer == d.transfer { self?.drag = nil }
            }
            return
        }

        drag = nil
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        // .end goes first so the Mac knows the link / start time before any file bytes arrive.
        switch d.item.payload {
        case .photo(let photo):
            sender.link.send(Wire(kind: .end, id: d.transfer, committed: true), reliable: true)
            sender.sendPhoto(photo, transfer: d.transfer, effect: d.effect)
        case .page(let url):
            sender.link.send(Wire(kind: .end, id: d.transfer, committed: true, url: url.absoluteString), reliable: true)
            sender.finish(d.item.sourceID, transfer: d.transfer, ok: true)
        case .video(let url, let player):
            let seconds = player.currentTime().seconds
            player.pause()
            sender.link.send(Wire(kind: .end, id: d.transfer, committed: true, time: seconds.isFinite ? seconds : 0), reliable: true)
            sender.sendFile(url, sourceID: d.item.sourceID, transfer: d.transfer, effect: d.effect,
                            filename: "VID_\(d.transfer.uuidString.prefix(6)).\(url.pathExtension)", deleteAfter: false)
        }

        // Play the same effect backwards as it leaves the phone.
        leaving.append(Leaving(id: d.transfer, effect: d.effect, art: d.item.art, size: cardSize(d.item),
                               y: d.location.y, progress: 1))
        DispatchQueue.main.async { [weak self] in
            withAnimation(.easeIn(duration: 0.55)) {
                if let i = self?.leaving.firstIndex(where: { $0.id == d.transfer }) { self?.leaving[i].progress = 0 }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.leaving.removeAll { $0.id == d.transfer }
        }
    }

    func cardSize(_ item: Throwable) -> CGSize {
        let w: CGFloat = 170
        return CGSize(width: w, height: min(max(w / item.aspect, 120), 240))
    }

    /// How far the card hangs past the right edge, 0...1. The Mac shows the same fraction coming in.
    private func peek(_ d: Drag) -> Double {
        let w = cardSize(d.item).width
        return min(max((d.location.x + w / 2 - screen.width) / w, 0), 1)
    }

    private func show(_ text: String) {
        withAnimation(.spring) { banner = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in withAnimation { self?.banner = nil } }
    }
}

extension View {
    /// Hold, then drag or flick off the right edge to send what `make` returns.
    /// The short hold keeps normal swipes free for scrolling.
    func throwable(_ thrower: Thrower, _ make: @escaping () -> Throwable?) -> some View {
        gesture(
            LongPressGesture(minimumDuration: 0.15)
                .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
                .onChanged { value in
                    guard case .second(true, let g?) = value else { return }
                    if thrower.drag == nil {
                        guard let item = make() else { return }
                        thrower.begin(item, at: g.startLocation)
                    }
                    thrower.move(to: g.location)
                }
                .onEnded { value in
                    guard case .second(true, let g?) = value else { return }
                    thrower.end(predicted: g.predictedEndLocation)
                }
        )
    }
}

/// The dragged card, edge glow, leaving effects and banner, drawn above every tab in screen coordinates.
struct ThrowOverlay: View {
    let thrower: Thrower

    var body: some View {
        let screen = thrower.screen
        ZStack {
            if let d = thrower.drag {
                let near = min(max((d.location.x - screen.width * 0.6) / (screen.width * 0.4), 0), 1)
                LinearGradient(colors: [.clear, .cyan.opacity(0.7 * near)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 60, height: screen.height)
                    .position(x: screen.width - 30, y: screen.height / 2)
                let size = thrower.cardSize(d.item)
                d.item.art.card
                    .frame(width: size.width, height: size.height)
                    .shadow(color: .cyan.opacity(0.4 + 0.4 * near), radius: 20)
                    .scaleEffect(1.08)
                    .rotationEffect(.degrees(min(max(Double(d.location.x - d.start.x) / 25, -12), 12)))
                    .position(d.location)
            }
            ForEach(thrower.leaving) { l in
                EffectView(effect: l.effect, art: l.art, progress: l.progress, phase: .flying, size: l.size)
                    .position(x: screen.width - l.size.width / 2, y: l.y)
            }
            if let banner = thrower.banner {
                Text(banner)
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.thinMaterial, in: Capsule())
                    .position(x: screen.width / 2, y: 110)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .allowsHitTesting(false)
    }
}

/// Small card in the corner of the Web and Video tabs: hold it and flick it right.
struct ThrowHandle: View {
    let art: Art?
    let progress: Double?

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let art { art.card } else { RoundedRectangle(cornerRadius: 14).fill(.quaternary) }
            }
            .frame(width: 90, height: 120)
            .overlay { if let progress { ProgressRing(progress: progress) } }
            .shadow(color: .cyan.opacity(0.5), radius: 12)
            Text("Hold & flick →")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.trailing, 12)
        .padding(.bottom, 12)
        .accessibilityLabel("Hold and flick right to send to Mac")
    }
}

struct ProgressRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: 40, height: 40)
                .animation(.easeOut, value: progress)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Connection status, and the place to pair or unpair.
struct StatusPill: View {
    let link: PeerLink
    @State private var asking = false
    @State private var code = ""

    var body: some View {
        Group {
            if let mac = link.connected.first {
                Menu {
                    Button("Unpair \(mac)", role: .destructive) { link.unpair() }
                } label: {
                    Label(mac, systemImage: "laptopcomputer").foregroundStyle(.green)
                }
            } else if link.isPairing {
                Label("Pairing…", systemImage: "lock.rotation").foregroundStyle(.secondary)
            } else if link.isPaired {
                Menu {
                    Button("Pair with a different Mac") { code = ""; asking = true }
                    Button("Unpair", role: .destructive) { link.unpair() }
                } label: {
                    Label("Looking for Mac…", systemImage: "antenna.radiowaves.left.and.right").foregroundStyle(.secondary)
                }
            } else {
                Button { code = ""; asking = true } label: {
                    Label(link.pairingFailed ? "Code didn't work. Pair again" : "Pair with Mac", systemImage: "lock.open")
                }
            }
        }
        .font(.caption.weight(.semibold))
        .alert("Pair with your Mac", isPresented: $asking) {
            TextField("XXXX-XXXX-XXXX", text: $code)
                .keyboardType(.asciiCapable)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
            Button("Pair") { link.pair(code: code) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("On your Mac, click the EdgeDrop icon in the menu bar and choose Pair iPhone. Type the code it shows.")
        }
    }
}
