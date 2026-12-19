import SwiftUI
import WebKit

/// A small browser. Flick the corner card and the page opens on the Mac at the same spot.
struct WebTab: View {
    let thrower: Thrower
    @State private var web = WebModel()

    var body: some View {
        NavigationStack {
            WebView(web: web)
                .ignoresSafeArea(edges: .bottom)
                .safeAreaInset(edge: .top) {
                    HStack {
                        Button { web.view.goBack() } label: { Image(systemName: "chevron.left") }
                        TextField("Search or enter website", text: $web.address)
                            .textFieldStyle(.roundedBorder)
                            .keyboardType(.webSearch)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit { web.go() }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 6)
                    .background(.bar)
                }
                .overlay(alignment: .bottomTrailing) {
                    ThrowHandle(art: web.art, progress: nil)
                        .overlay { if let ok = thrower.sender.result[web.id] { ResultBadge(ok: ok) } }
                        .opacity(thrower.drag?.item.sourceID == web.id ? 0.3 : 1)
                        .throwable(thrower) { web.throwable() }
                }
                .navigationTitle("Web")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarLeading) { StatusPill(mac: thrower.sender.connectedMac) } }
        }
        // Keep the card picture and the "same spot" link fresh while you scroll.
        .onReceive(Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()) { _ in web.refresh() }
    }
}

@Observable
final class WebModel: NSObject, WKNavigationDelegate {
    let id = UUID()
    @ObservationIgnored let view = WKWebView()
    var address = ""
    var art: Art?
    @ObservationIgnored private var preview: UIImage?
    @ObservationIgnored private var spotURL: URL?

    /// Finds the first line of text near the top of the screen, so the Mac can jump to it.
    private static let spotJS = """
    (() => {
      for (let y = 40; y < innerHeight; y += 30) {
        const r = document.caretRangeFromPoint(innerWidth / 2, y);
        const n = r && r.startContainer;
        if (n && n.nodeType === 3) {
          const words = n.textContent.trim().split(/\\s+/).filter(w => w.length);
          if (words.length >= 4) return words.slice(0, 6).join(' ');
        }
      }
      return '';
    })()
    """

    override init() {
        super.init()
        view.navigationDelegate = self
        view.allowsBackForwardNavigationGestures = true
        address = "https://en.wikipedia.org"
        go()
    }

    func go() {
        let text = address.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        var url: URL?
        if text.contains(" ") || !text.contains(".") {
            var search = URLComponents(string: "https://www.google.com/search")!
            search.queryItems = [URLQueryItem(name: "q", value: text)]
            url = search.url
        } else {
            url = URL(string: text.contains("://") ? text : "https://" + text)
        }
        if let url { view.load(URLRequest(url: url)) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        address = webView.url?.absoluteString ?? address
        refresh()
    }

    func refresh() {
        guard view.window != nil, view.url != nil else { return }   // only while the Web tab is on screen
        view.takeSnapshot(with: nil) { [weak self] image, _ in
            guard let image else { return }
            let small = image.normalized(maxSide: 500)
            self?.preview = small
            self?.art = Art(small)
        }
        view.evaluateJavaScript(Self.spotJS) { [weak self] result, _ in
            guard let self, let url = view.url else { return }
            spotURL = URL(string: textFragmentURL(url.absoluteString, snippet: result as? String ?? ""))
        }
    }

    func throwable() -> Throwable? {
        guard let art, let preview, let url = spotURL ?? view.url else { return nil }
        return Throwable(sourceID: id, art: art, preview: preview, payload: .page(url))
    }
}

private struct WebView: UIViewRepresentable {
    let web: WebModel
    func makeUIView(context: Context) -> WKWebView { web.view }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
