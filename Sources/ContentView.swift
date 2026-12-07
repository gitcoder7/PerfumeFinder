import SwiftUI
import WebKit

struct SearchResult: Codable, Hashable, Identifiable {
    let name: String
    let url: String
    var id: String { url }
}

struct PerfumeDetails: Codable {
    let name: String
    let image: String
    let fallbackImage: String
    let top: [String]
    let middle: [String]
    let base: [String]
    let other: [String]
    var hasNotes: Bool { !(top + middle + base + other).isEmpty }
}

// Hidden browser that loads Fragrantica pages and reads data off them
@MainActor
final class Fetcher: ObservableObject {
    let webView = WKWebView()
    @Published var showBrowser = false

    // Runs JavaScript on the page once per second until it returns usable data
    private func run<T: Decodable>(_ js: String, _ args: [String: Any],
                                   until done: (T) -> Bool) async -> T? {
        for _ in 0..<20 {
            if Task.isCancelled { return nil }   // a newer search replaced this one
            if let json = try? await webView.callAsyncJavaScript(
                    js, arguments: args, contentWorld: .page) as? String,
               let value = try? JSONDecoder().decode(T.self, from: Data(json.utf8)),
               done(value) {
                return value
            }
            try? await Task.sleep(for: .seconds(1))
        }
        return nil
    }

    func search(_ query: String) async -> [SearchResult] {
        var c = URLComponents(string: "https://www.fragrantica.com/search/")!
        c.queryItems = [URLQueryItem(name: "query", value: query)]
        webView.load(URLRequest(url: c.url!))
        return await run(Self.searchJS, ["q": query.lowercased()]) {
            (r: [SearchResult]) in !r.isEmpty
        } ?? []
    }

    func details(_ url: String) async -> PerfumeDetails? {
        guard let u = URL(string: url) else { return nil }
        webView.load(URLRequest(url: u))
        return await run(Self.detailsJS, ["must": u.lastPathComponent]) {
            (d: PerfumeDetails) in d.hasNotes
        }
    }

    static let searchJS = """
    if (!location.pathname.startsWith('/search')) return 'null';
    // Ignore the previous search page while the new one is still loading
    const shown = (new URLSearchParams(location.search).get('query') || '').toLowerCase().trim();
    if (shown && shown !== q.trim()) return 'null';
    const words = q.split(/\\s+/).filter(w => w.length > 2);
    const seen = new Set(), out = [];
    for (const a of document.querySelectorAll('a[href*="/perfume/"]')) {
      const url = a.href.split('#')[0];
      const name = a.innerText.replace(/\\s+/g, ' ').trim();
      if (!/-\\d+\\.html$/.test(url) || !name || seen.has(url)) continue;
      const lower = name.toLowerCase();
      if (words.length && !words.some(w => lower.includes(w))) continue;
      seen.add(url); out.push({ name, url });
    }
    return JSON.stringify(out.slice(0, 30));
    """

    static let detailsJS = """
    if (!location.href.includes(must)) return 'null';
    const clean = s => (s || '').replace(/\\s+/g, ' ').trim();
    const noteNames = root => [...new Set(
      [...root.querySelectorAll('a[href*="/notes/"]')]
        .map(a => clean(a.innerText) || clean(a.querySelector('img')?.alt)
                  || clean(a.parentElement.innerText))
        .filter(Boolean))];
    const section = label => {
      const h = [...document.querySelectorAll('h4')]
        .find(e => clean(e.innerText).toLowerCase() === label);
      return h?.nextElementSibling ? noteNames(h.nextElementSibling) : [];
    };
    const top = section('top notes'), middle = section('middle notes'),
          base = section('base notes');
    const other = (top.length + middle.length + base.length) ? []
      : noteNames(document.querySelector('#pyramid') || document.body);
    const meta = p => document.querySelector(`meta[property="${p}"]`)?.content || '';
    // og:image is a wide "share card"; look for the real bottle photo instead
    const id = (location.pathname.match(/-(\\d+)\\.html$/) || [])[1] || '';
    const pics = [...document.querySelectorAll('img')]
      .map(i => i.currentSrc || i.src || '')
      .filter(s => /mdimg\\/perfume/.test(s) && id && s.includes('.' + id + '.'));
    const bottle = pics.find(s => s.includes('375x500')) || pics[0]
      || (id ? `https://fimgs.net/mdimg/perfume/375x500.${id}.jpg` : '');
    return JSON.stringify({
      name: clean(document.querySelector('h1')?.innerText) || meta('og:title'),
      image: bottle || meta('og:image'), fallbackImage: meta('og:image'),
      top, middle, base, other
    });
    """
}

struct WebViewBox: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ v: WKWebView, context: Context) {}
}

struct ContentView: View {
    @StateObject private var fetcher = Fetcher()
    @State private var query = ""
    @State private var results: [SearchResult] = []
    @State private var loading = false
    @State private var searchTask: Task<Void, Never>?

    // Starts a search after a short pause; any search still running is cancelled
    private func startSearch(delay: Duration) {
        searchTask?.cancel()
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 3 else {
            if q.isEmpty { results = [] }
            loading = false
            return
        }
        searchTask = Task {
            try? await Task.sleep(for: delay)
            if Task.isCancelled { return }
            loading = true
            let found = await fetcher.search(q)
            if Task.isCancelled { return }
            results = found
            loading = false
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            NavigationStack {
                List(results) { r in
                    NavigationLink(r.name) { DetailView(url: r.url) }
                }
                .overlay {
                    if loading && results.isEmpty { ProgressView("Searching…") }
                }
                .navigationTitle("Perfumes")
                .searchable(text: $query, prompt: "Search Fragrantica")
                .onChange(of: query) { _, _ in startSearch(delay: .milliseconds(700)) }
                .onSubmit(of: .search) { startSearch(delay: .zero) }
                .toolbar {
                    if loading && !results.isEmpty { ProgressView() }
                    BrowserToggle()
                }
            }
            // The browser must be on screen to work; it's nearly invisible unless toggled
            WebViewBox(webView: fetcher.webView)
                .frame(height: fetcher.showBrowser ? 300 : 1)
                .opacity(fetcher.showBrowser ? 1 : 0.01)
        }
        .environmentObject(fetcher)
    }
}

struct BrowserToggle: View {
    @EnvironmentObject var fetcher: Fetcher
    var body: some View {
        Button { fetcher.showBrowser.toggle() } label: { Image(systemName: "globe") }
    }
}

struct DetailView: View {
    let url: String
    @EnvironmentObject var fetcher: Fetcher
    @State private var details: PerfumeDetails?
    @State private var failed = false

    var body: some View {
        ScrollView {
            if let d = details {
                VStack(alignment: .leading, spacing: 20) {
                    bottle(d)
                        .frame(maxWidth: .infinity)
                        .frame(height: 320)
                    Text(d.name)
                        .font(.title3.bold())
                        .frame(maxWidth: .infinity, alignment: .center)
                        .multilineTextAlignment(.center)
                    notes("Top notes", d.top)
                    notes("Heart notes", d.middle)
                    notes("Base notes", d.base)
                    notes("Notes", d.other)
                }
                .padding()
            } else if failed {
                Text("Couldn't read the page. Tap the globe to see what it shows.")
                    .padding()
            } else {
                ProgressView("Loading…").padding(.top, 40)
            }
        }
        .toolbar { BrowserToggle() }
        .task {
            details = await fetcher.details(url)
            failed = details == nil
        }
    }

    // Bottle photo; if it fails to load, falls back to the page's share image
    @ViewBuilder func bottle(_ d: PerfumeDetails) -> some View {
        AsyncImage(url: URL(string: d.image)) { phase in
            if let img = phase.image {
                img.resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            } else if phase.error != nil {
                AsyncImage(url: URL(string: d.fallbackImage)) {
                    $0.resizable().scaledToFit()
                } placeholder: { ProgressView() }
            } else {
                ProgressView()
            }
        }
    }

    @ViewBuilder func notes(_ title: String, _ list: [String]) -> some View {
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title.uppercased())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                FlowLayout(spacing: 8) {
                    ForEach(list, id: \.self) { note in
                        Text(note)
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color.secondary.opacity(0.15), in: Capsule())
                    }
                }
            }
        }
    }
}

// Lays out note "chips" left to right, wrapping onto new lines
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0; y += rowHeight + spacing; rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                       subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX; y += rowHeight + spacing; rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
