import AppKit
import SwiftUI

@main
struct EdgeDropMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var app

    var body: some Scene {
        MenuBarExtra("EdgeDrop", systemImage: "iphone.and.arrow.forward") {
            let link = app.receiver.link
            let peers = link.connected
            Text(!peers.isEmpty ? "Connected: " + peers.joined(separator: ", ") : link.isPaired ? "Waiting for iPhone…" : "Not paired yet")
            if let code = link.pairingCode {
                Text("Pairing code: \(Trust.display(code))")
            }
            Button("Pair iPhone…") { link.startPairing() }
            Button("Forget Paired iPhones") { link.forgetPhones() }
                .disabled(!link.isPaired)
            Divider()
            Button("Open Received Folder") {
                try? FileManager.default.createDirectory(at: Receiver.folder, withIntermediateDirectories: true)
                NSWorkspace.shared.open(Receiver.folder)
            }
            Divider()
            Button("Quit EdgeDrop") { NSApp.terminate(nil) }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let receiver = Receiver()
    private var panel: NSPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // shortcut: covers the main screen as it was at launch; follow screen changes if you use several displays.
        let frame = NSScreen.main?.frame ?? .zero
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true   // clicks go straight through to your apps
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: OverlayView(receiver: receiver))
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        self.panel = panel
    }
}

struct OverlayView: View {
    let receiver: Receiver

    var body: some View {
        GeometryReader { geo in
            ZStack {
                EdgeGlow(active: receiver.transfers.contains { !$0.committed })
                    .frame(width: 36, height: geo.size.height)
                    .position(x: geo.size.width - 18, y: geo.size.height / 2)
                ForEach(Array(receiver.transfers.enumerated()), id: \.element.id) { index, transfer in
                    TransferCard(tr: transfer, screen: geo.size, slot: index)
                }
                if let code = receiver.link.pairingCode {
                    PairingCard(code: code)
                        .position(x: geo.size.width - 190, y: 110)
                        .transition(.scale.combined(with: .opacity))
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// Big pairing code in the top-right corner, since the menu closes as soon as you click.
private struct PairingCard: View {
    let code: String

    var body: some View {
        VStack(spacing: 6) {
            Text("EdgeDrop pairing code").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            Text(Trust.display(code))
                .font(.system(size: 32, weight: .bold, design: .monospaced))
                .kerning(2)
                .textSelection(.enabled)
            Text("Type it on your iPhone. Expires in 2 minutes.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .cyan.opacity(0.5), radius: 20)
        .accessibilityElement(children: .combine)
    }
}

/// Shimmer on the right edge while a photo is being dragged on the phone.
private struct EdgeGlow: View {
    let active: Bool

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            LinearGradient(colors: [.clear, .cyan.opacity(0.35 + 0.25 * sin(t * 6)), .white.opacity(0.8)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .opacity(active ? 1 : 0)
        .animation(.easeInOut(duration: 0.3), value: active)
    }
}

private struct TransferCard: View {
    let tr: Receiver.Transfer
    let screen: CGSize
    let slot: Int

    var body: some View {
        let w: CGFloat = 260
        let h = min(max(w / tr.aspect, 160), 360)
        let margin: CGFloat = 40
        let y = min(max(tr.y * screen.height, h / 2 + margin), screen.height - h / 2 - margin)
        Group {
            if tr.committed, let art = tr.art {
                EffectView(effect: tr.effect, art: art, progress: tr.progress, phase: tr.phase, size: CGSize(width: w, height: h))
                    .animation(.easeOut(duration: 0.35), value: tr.progress)
            } else if let art = tr.art {
                art.card.frame(width: w, height: h).opacity(0.55).blur(radius: 3)   // ghost following the finger
            } else {
                RoundedRectangle(cornerRadius: 14).fill(.ultraThinMaterial).frame(width: w, height: h)
            }
        }
        .scaleEffect(tr.gone ? 0.08 : 1)
        .opacity(tr.gone ? 0 : 1)
        .position(position(w: w, y: y, margin: margin))
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: tr.peek)
        .animation(.spring(response: 0.5, dampingFraction: 0.7), value: tr.committed)
        .animation(.easeIn(duration: 0.6), value: tr.gone)
    }

    private func position(w: CGFloat, y: CGFloat, margin: CGFloat) -> CGPoint {
        if tr.gone { return CGPoint(x: screen.width - 40, y: screen.height - 20) }   // toward Downloads in the Dock
        if tr.committed { return CGPoint(x: screen.width - w / 2 - margin - CGFloat(slot) * 28, y: y) }
        // Before release: show exactly as much as has left the phone.
        return CGPoint(x: screen.width + w / 2 - w * tr.peek, y: y)
    }
}
