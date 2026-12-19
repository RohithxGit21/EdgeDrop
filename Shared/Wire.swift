import Foundation

/// The six signature effects. The iPhone picks one per transfer; both devices play it.
enum Effect: String, CaseIterable, Codable {
    case warp, particles, liquid, paperFold, pixel, portal
}

enum EffectPhase: Equatable { case flying, landed, failed }

/// Small live messages sent while the finger drags. The photo itself goes as an MC resource.
struct Wire: Codable {
    enum Kind: String, Codable { case start, move, end, hello }
    var kind: Kind
    var id: UUID
    var effect: Effect? = nil
    var thumb: Data? = nil      // small JPEG so the Mac can show a ghost before the file lands
    var aspect: Double? = nil   // width / height
    var y: Double? = nil        // finger height, 0 = top, 1 = bottom
    var peek: Double? = nil     // how far the card is past the phone's right edge, 0...1
    var committed: Bool? = nil
    var url: String? = nil      // web page to open on the Mac (sent with .end)
    var time: Double? = nil     // video position in seconds when thrown (sent with .end)
    var proof: Data? = nil      // .hello: the Mac proves it holds the pairing key
    var key: Data? = nil        // .hello during pairing: the new shared key
    var challenge: String? = nil  // .hello from the Mac: the iPhone must answer it with the key
    var assignedID: String? = nil // .hello during pairing: the iPhone's ID, chosen by the Mac
}

/// Resource names carry "id|effect|filename" so the Mac still knows the effect if a live message was lost.
enum ResourceName {
    static func make(id: UUID, effect: Effect, filename: String) -> String {
        "\(id.uuidString)|\(effect.rawValue)|\(filename)"
    }

    static func parse(_ name: String) -> (id: UUID, effect: Effect, filename: String)? {
        let parts = name.split(separator: "|", maxSplits: 2).map(String.init)
        guard parts.count == 3, let id = UUID(uuidString: parts[0]) else { return nil }
        // The sender chooses this name: keep only a plain file name so it can't write outside our folder.
        var file = (parts[2] as NSString).lastPathComponent
        if file.isEmpty || file.hasPrefix(".") || file.contains("/") { file = "\(id.uuidString).jpg" }
        return (id, Effect(rawValue: parts[1]) ?? .warp, file)
    }
}

/// Adds a text fragment (`#:~:text=`) so the browser scrolls to the words the phone was showing.
func textFragmentURL(_ url: String, snippet: String) -> String {
    let words = snippet.split(whereSeparator: \.isWhitespace).prefix(6).joined(separator: " ")
    let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
    guard !words.isEmpty, let encoded = words.addingPercentEncoding(withAllowedCharacters: safe) else { return url }
    let base = url.components(separatedBy: ":~:")[0]   // drop an older directive
    return base + (base.contains("#") ? ":~:text=" : "#:~:text=") + encoded
}
