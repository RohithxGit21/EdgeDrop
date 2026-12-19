import Foundation
import MultipeerConnectivity
import Observation

/// Direct iPhone↔Mac link over Bluetooth / peer-to-peer Wi-Fi. The Mac advertises, the iPhone browses.
@Observable
final class PeerLink: NSObject {
    static let serviceType = "edgedrop"   // must match NSBonjourServices in both Info.plists

    var connected: [String] = []
    @ObservationIgnored var onMessage: ((Wire) -> Void)?
    @ObservationIgnored var onIncoming: ((String, Progress) -> Void)?
    @ObservationIgnored var onReceived: ((String, URL?, Error?) -> Void)?

    @ObservationIgnored private let me = MCPeerID(displayName: deviceName)
    @ObservationIgnored private lazy var session: MCSession = {
        let s = MCSession(peer: me, securityIdentity: nil, encryptionPreference: .required)
        s.delegate = self
        return s
    }()
    @ObservationIgnored private var advertiser: MCNearbyServiceAdvertiser?
    @ObservationIgnored private var browser: MCNearbyServiceBrowser?

    init(advertise: Bool) {
        super.init()
        if advertise {
            let a = MCNearbyServiceAdvertiser(peer: me, discoveryInfo: nil, serviceType: Self.serviceType)
            a.delegate = self
            a.startAdvertisingPeer()
            advertiser = a
        } else {
            let b = MCNearbyServiceBrowser(peer: me, serviceType: Self.serviceType)
            b.delegate = self
            b.startBrowsingForPeers()
            browser = b
        }
    }

    func send(_ wire: Wire, reliable: Bool) {
        guard !session.connectedPeers.isEmpty, let data = try? JSONEncoder().encode(wire) else { return }
        try? session.send(data, toPeers: session.connectedPeers, with: reliable ? .reliable : .unreliable)
    }

    /// Sends a file; `done` runs on main. Returns the Progress that drives the effects.
    func sendFile(_ url: URL, name: String, done: @escaping (Error?) -> Void) -> Progress? {
        guard let peer = session.connectedPeers.first else {
            done(URLError(.notConnectedToInternet))
            return nil
        }
        return session.sendResource(at: url, withName: name, toPeer: peer) { error in
            DispatchQueue.main.async { done(error) }
        }
    }
}

extension PeerLink: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        let names = session.connectedPeers.map(\.displayName)
        DispatchQueue.main.async {
            self.connected = names
            // foundPeer won't fire again for a peer we already saw: restart browsing to reconnect.
            if state == .notConnected, let b = self.browser {
                b.stopBrowsingForPeers()
                b.startBrowsingForPeers()
            }
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data) else { return }
        DispatchQueue.main.async { self.onMessage?(wire) }
    }

    func session(_ session: MCSession, didStartReceivingResourceWithName name: String,
                 fromPeer peerID: MCPeerID, with progress: Progress) {
        DispatchQueue.main.async { self.onIncoming?(name, progress) }
    }

    func session(_ session: MCSession, didFinishReceivingResourceWithName name: String,
                 fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {
        // MC deletes localURL when this returns, so move it now, before hopping to main.
        var kept: URL?
        if let localURL {
            let dst = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            if (try? FileManager.default.moveItem(at: localURL, to: dst)) != nil { kept = dst }
        }
        DispatchQueue.main.async { self.onReceived?(name, kept, error) }
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
}

extension PeerLink: MCNearbyServiceAdvertiserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        // shortcut: accepts any nearby EdgeDrop iPhone; add a pairing code before giving the app to others.
        invitationHandler(true, session)
    }
}

extension PeerLink: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        browser.invitePeer(peerID, to: session, withContext: nil, timeout: 10)
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
}
