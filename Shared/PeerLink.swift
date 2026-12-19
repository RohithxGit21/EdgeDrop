import CryptoKit
import Foundation
import MultipeerConnectivity
import Observation

/// Direct iPhone↔Mac link over Bluetooth / peer-to-peer Wi-Fi. The Mac advertises, the iPhone browses.
/// Only paired devices are accepted (see Trust.swift); everything from anyone else is dropped.
/// All state changes happen on the main queue.
@Observable
final class PeerLink: NSObject {
    static let serviceType = "edgedrop"   // must match NSBonjourServices in both Info.plists

    var connected: [String] = []   // paired peers that proved themselves on this connection
    var isPaired = false           // iPhone: has a Mac. Mac: has at least one iPhone.
    var pairingCode: String?       // Mac: the code on screen while pairing
    var isPairing = false          // iPhone: waiting for a code to be accepted
    var pairingFailed = false      // iPhone: the last code didn't work

    @ObservationIgnored var onMessage: ((Wire) -> Void)?
    @ObservationIgnored var onIncoming: ((String, Progress) -> Void)?
    @ObservationIgnored var onReceived: ((String, URL?, Error?) -> Void)?

    @ObservationIgnored private let isMac: Bool
    @ObservationIgnored private let me = MCPeerID(displayName: deviceName)
    @ObservationIgnored private lazy var session: MCSession = {
        let s = MCSession(peer: me, securityIdentity: nil, encryptionPreference: .required)
        s.delegate = self
        return s
    }()
    @ObservationIgnored private var advertiser: MCNearbyServiceAdvertiser?
    @ObservationIgnored private var browser: MCNearbyServiceBrowser?
    @ObservationIgnored private var trusted: Set<MCPeerID> = []

    // Mac side
    @ObservationIgnored private var macTrust = MacTrust()
    @ObservationIgnored private var accepted: [MCPeerID: (phone: String, nonce: String, pairing: Bool, key: SymmetricKey)] = [:]
    @ObservationIgnored private var seenNonces: [String: Date] = [:]
    @ObservationIgnored private var failedTries = 0
    @ObservationIgnored private var awaiting: [MCPeerID: (phone: String, key: SymmetricKey, challenge: String, newKey: Data?)] = [:]

    // iPhone side
    @ObservationIgnored private var phoneTrust = PhoneTrust()
    @ObservationIgnored private var pendingCode: String?
    @ObservationIgnored private var invited: [MCPeerID: (nonce: String, key: SymmetricKey, pairing: Bool, mac: String)] = [:]

    init(advertise: Bool) {
        isMac = advertise
        super.init()
        if advertise {
            macTrust = Keychain.load(MacTrust.self, "mac") ?? { let t = MacTrust(); Keychain.save(t, "mac"); return t }()
            isPaired = !macTrust.phones.isEmpty
            let a = MCNearbyServiceAdvertiser(peer: me, discoveryInfo: ["id": macTrust.id], serviceType: Self.serviceType)
            a.delegate = self
            a.startAdvertisingPeer()
            advertiser = a
        } else {
            phoneTrust = Keychain.load(PhoneTrust.self, "phone") ?? { let t = PhoneTrust(); Keychain.save(t, "phone"); return t }()
            isPaired = phoneTrust.key != nil
            let b = MCNearbyServiceBrowser(peer: me, serviceType: Self.serviceType)
            b.delegate = self
            b.startBrowsingForPeers()
            browser = b
        }
    }

    // MARK: Sending (paired peers only)

    func send(_ wire: Wire, reliable: Bool) {
        let peers = session.connectedPeers.filter(trusted.contains)
        guard !peers.isEmpty, let data = try? JSONEncoder().encode(wire) else { return }
        try? session.send(data, toPeers: peers, with: reliable ? .reliable : .unreliable)
    }

    /// Sends a file; `done` runs on main. Returns the Progress that drives the effects.
    func sendFile(_ url: URL, name: String, done: @escaping (Error?) -> Void) -> Progress? {
        guard let peer = session.connectedPeers.first(where: trusted.contains) else {
            done(URLError(.notConnectedToInternet))
            return nil
        }
        return session.sendResource(at: url, withName: name, toPeer: peer) { error in
            DispatchQueue.main.async { done(error) }
        }
    }

    // MARK: Pairing

    /// Mac: show a new one-time code for 2 minutes.
    func startPairing() {
        let code = Trust.newCode()
        pairingCode = code
        failedTries = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
            if self?.pairingCode == code { self?.pairingCode = nil }
        }
    }

    /// Mac: forget every paired iPhone and drop current connections.
    func forgetPhones() {
        macTrust.phones = [:]
        Keychain.save(macTrust, "mac")
        isPaired = false
        resetConnections()
    }

    /// iPhone: try the code shown on the Mac.
    func pair(code: String) {
        guard let digits = Trust.normalize(code) else { pairingFailed = true; return }
        pendingCode = digits
        isPairing = true
        pairingFailed = false
        resetConnections()
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, self.pendingCode == digits else { return }
            self.pendingCode = nil
            self.isPairing = false
            self.pairingFailed = true
            self.resetConnections()   // go back to the Mac we already had, if any
        }
    }

    /// iPhone: forget the paired Mac.
    func unpair() {
        phoneTrust.mac = nil
        phoneTrust.key = nil
        Keychain.save(phoneTrust, "phone")
        isPaired = false
        resetConnections()
    }

    private func resetConnections() {
        session.disconnect()
        trusted = []
        accepted = [:]
        awaiting = [:]
        invited = [:]
        updateConnected()
        if let b = browser {
            b.stopBrowsingForPeers()
            b.startBrowsingForPeers()
        }
    }

    private func updateConnected() {
        connected = session.connectedPeers.filter(trusted.contains).map(\.displayName)
    }

    // MARK: Mac: checking invitations

    private func acceptInvite(_ context: Data?, from peer: MCPeerID) -> Bool {
        guard let context, let invite = try? JSONDecoder().decode(Trust.Invite.self, from: context) else { return false }
        let now = Date()
        seenNonces = seenNonces.filter { now.timeIntervalSince($0.value) < Double(Trust.maxAge * 2) }
        guard seenNonces[invite.nonce] == nil else { return false }   // replayed invite

        let key: SymmetricKey
        if invite.pairing {
            guard let code = pairingCode else { return false }
            key = Trust.codeKey(code)
        } else {
            guard let stored = macTrust.phones[invite.phone] else { return false }
            key = SymmetricKey(data: stored)
        }
        guard Trust.check(invite, mac: macTrust.id, key: key, now: now) else {
            if invite.pairing {
                failedTries += 1
                if failedTries >= 5 { pairingCode = nil }   // stop anyone guessing codes
            }
            return false
        }
        seenNonces[invite.nonce] = now
        if invite.pairing { pairingCode = nil }   // one pairing per code
        accepted[peer] = (invite.phone, invite.nonce, invite.pairing, key)
        return true
    }

    /// Mac: once connected, prove ourselves and challenge the iPhone. When pairing, also hand over
    /// a new key and an iPhone ID that we choose, so nobody can overwrite another iPhone's key.
    private func sendHello(to peer: MCPeerID) {
        guard let a = accepted.removeValue(forKey: peer) else { return }
        var hello = Wire(kind: .hello, id: UUID())
        hello.proof = Trust.helloProof(key: a.key, mac: macTrust.id, nonce: a.nonce)
        hello.challenge = UUID().uuidString
        var phone = a.phone, key = a.key, newKey: Data?
        if a.pairing {
            newKey = Trust.newKey()
            phone = UUID().uuidString
            key = SymmetricKey(data: newKey!)
            hello.key = newKey          // travels inside the encrypted session
            hello.assignedID = phone
        }
        awaiting[peer] = (phone, key, hello.challenge!, newKey)
        guard let data = try? JSONEncoder().encode(hello) else { return }
        try? session.send(data, toPeers: [peer], with: .reliable)
    }

    /// Mac: the iPhone answered the challenge. Only now is it trusted (and, when pairing, saved).
    private func checkAnswer(_ wire: Wire, from peer: MCPeerID) {
        guard let w = awaiting.removeValue(forKey: peer), let proof = wire.proof,
              Trust.checkAnswer(proof, key: w.key, phone: w.phone, challenge: w.challenge) else { return }
        if let newKey = w.newKey {
            macTrust.phones[w.phone] = newKey
            Keychain.save(macTrust, "mac")
            isPaired = true
        }
        trusted.insert(peer)
        updateConnected()
    }

    // MARK: iPhone: checking the Mac's hello

    private func checkHello(_ wire: Wire, from peer: MCPeerID) {
        guard let sent = invited[peer], let proof = wire.proof, let challenge = wire.challenge,
              Trust.checkHello(proof, key: sent.key, mac: sent.mac, nonce: sent.nonce) else { return }
        if sent.pairing {
            guard let key = wire.key, key.count == 32, let id = wire.assignedID else { return }
            phoneTrust = PhoneTrust(id: id, mac: sent.mac, key: key)
            Keychain.save(phoneTrust, "phone")
            pendingCode = nil
            isPairing = false
            pairingFailed = false
            isPaired = true
        }
        guard let key = phoneTrust.key else { return }
        var reply = Wire(kind: .hello, id: UUID())
        reply.proof = Trust.answer(key: SymmetricKey(data: key), phone: phoneTrust.id, challenge: challenge)
        guard let data = try? JSONEncoder().encode(reply) else { return }
        try? session.send(data, toPeers: [peer], with: .reliable)
        trusted.insert(peer)
        updateConnected()
    }
}

extension PeerLink: MCSessionDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async {
            switch state {
            case .connected:
                if self.isMac { self.sendHello(to: peerID) }
            case .notConnected:
                self.trusted.remove(peerID)
                self.accepted[peerID] = nil
                self.awaiting[peerID] = nil
                self.invited[peerID] = nil
                // foundPeer won't fire again for a peer we already saw: restart browsing to reconnect.
                if let b = self.browser {
                    b.stopBrowsingForPeers()
                    b.startBrowsingForPeers()
                }
            default:
                break
            }
            self.updateConnected()
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: data) else { return }
        DispatchQueue.main.async {
            if wire.kind == .hello {
                if self.isMac { self.checkAnswer(wire, from: peerID) } else { self.checkHello(wire, from: peerID) }
            } else if self.trusted.contains(peerID) {
                self.onMessage?(wire)
            }
        }
    }

    func session(_ session: MCSession, didStartReceivingResourceWithName name: String,
                 fromPeer peerID: MCPeerID, with progress: Progress) {
        DispatchQueue.main.async {
            if self.trusted.contains(peerID) { self.onIncoming?(name, progress) }
        }
    }

    func session(_ session: MCSession, didFinishReceivingResourceWithName name: String,
                 fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {
        // MC deletes localURL when this returns, so move it now, before hopping to main.
        var kept: URL?
        if let localURL {
            let dst = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            if (try? FileManager.default.moveItem(at: localURL, to: dst)) != nil { kept = dst }
        }
        DispatchQueue.main.async {
            guard self.trusted.contains(peerID) else {
                if let kept { try? FileManager.default.removeItem(at: kept) }
                return
            }
            self.onReceived?(name, kept, error)
        }
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
}

extension PeerLink: MCNearbyServiceAdvertiserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        DispatchQueue.main.async {
            let ok = self.acceptInvite(context, from: peerID)
            invitationHandler(ok, ok ? self.session : nil)
        }
    }
}

extension PeerLink: MCNearbyServiceBrowserDelegate {
    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        DispatchQueue.main.async {
            guard let macID = info?["id"] else { return }
            let key: SymmetricKey
            let pairing: Bool
            if let code = self.pendingCode {
                key = Trust.codeKey(code)
                pairing = true
            } else if self.phoneTrust.mac == macID, let stored = self.phoneTrust.key {
                key = SymmetricKey(data: stored)
                pairing = false
            } else {
                return   // not our Mac
            }
            let invite = Trust.makeInvite(phone: self.phoneTrust.id, mac: macID, key: key, pairing: pairing)
            self.invited[peerID] = (invite.nonce, key, pairing, macID)
            browser.invitePeer(peerID, to: self.session, withContext: try? JSONEncoder().encode(invite), timeout: 10)
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
}
