import SwiftUI

#if os(iOS)
import UIKit
typealias PlatformImage = UIImage
let deviceName = UIDevice.current.name
extension Image { init(platform: UIImage) { self.init(uiImage: platform) } }
extension UIImage { var cg: CGImage? { cgImage } }
#else
import AppKit
typealias PlatformImage = NSImage
let deviceName = Host.current().localizedName ?? "Mac"
extension Image { init(platform: NSImage) { self.init(nsImage: platform) } }
extension NSImage { var cg: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) } }
#endif

/// A photo ready for effects: the image plus a tiny n×n color grid that the
/// particle and pixel effects draw from (sampling the real image every frame would be slow).
struct Art {
    static let n = 48
    let image: Image
    let colors: [Color]   // row-major, top row first

    init(_ platform: PlatformImage) {
        image = Image(platform: platform)
        let n = Art.n
        var px = [UInt8](repeating: 0, count: n * n * 4)
        if let cg = platform.cg {
            px.withUnsafeMutableBytes { buf in
                let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8,
                                    bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            }
        }
        colors = stride(from: 0, to: px.count, by: 4).map {
            Color(red: Double(px[$0]) / 255, green: Double(px[$0 + 1]) / 255, blue: Double(px[$0 + 2]) / 255)
        }
    }

    func color(_ x: Int, _ y: Int) -> Color { colors[y * Art.n + x] }

    var card: some View {
        image.resizable().scaledToFill()
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
