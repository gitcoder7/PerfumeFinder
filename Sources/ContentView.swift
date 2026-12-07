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
    return JSON.stringify({
      name: clean(document.querySelector('h1')?.innerText) || meta('og:title'),
      image: meta('og:image'), top, middle, base, other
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

    var body: some View {
        VStack(spacing: 0) {
            NavigationStack {
                List(results) { r in
                    NavigationLink(r.name) { DetailView(url: r.url) }
                }
                .overlay { if loading { ProgressView("Searching…") } }
                .navigationTitle("Perfumes")
                .searchable(text: $query, prompt: "Search Fragrantica")
                .onSubmit(of: .search) {
                    Task {
                        loading = true
                        results = await fetcher.search(query)
                        loading = false
                    }
                }
                .toolbar { BrowserToggle() }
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
                VStack(alignment: .leading, spacing: 16) {
                    AsyncImage(url: URL(string: d.image)) { $0.resizable().scaledToFit() }
                        placeholder: { ProgressView() }
                        .frame(maxWidth: .infinity, maxHeight: 300)
                    Text(d.name).font(.title2.bold())
                    notes("Top", d.top)
                    notes("Heart", d.middle)
                    notes("Base", d.base)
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

    @ViewBuilder func notes(_ title: String, _ list: [String]) -> some View {
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(list.joined(separator: " · "))
            }
        }
    }
}
