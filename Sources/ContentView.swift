import SwiftUI
import WebKit

struct ContentView: View {
    @StateObject private var model = AppModel()

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                SearchTab()
                    .tabItem { Label("Search", systemImage: "magnifyingglass") }
                WardrobeTab()
                    .tabItem { Label("Wardrobe", systemImage: "square.grid.2x2") }
                NotesTab()
                    .tabItem { Label("Notes", systemImage: "note.text") }
                CompareTab()
                    .tabItem { Label("Compare", systemImage: "rectangle.split.3x1") }
            }
            // The hidden browser must be on screen to work; it's 1 point tall and invisible.
            // While you use the full-screen browser it lives there instead.
            if !model.showBrowser {
                WebViewBox(webView: model.fetcher.webView)
                    .frame(height: 1)
                    .opacity(0.01)
                    .allowsHitTesting(false)
            }
        }
        .environmentObject(model)
        .fullScreenCover(isPresented: $model.showBrowser) {
            BrowserScreen().environmentObject(model)
        }
        .task { await model.syncIfStale() }
    }
}

struct WebViewBox: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ v: WKWebView, context: Context) {}
}

// Full-screen Fragrantica, for signing in or doing things the app can't
struct BrowserScreen: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            WebViewBox(webView: model.fetcher.webView)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Fragrantica")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { model.showBrowser = false }
                    }
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button { model.fetcher.webView.goBack() } label: {
                            Image(systemName: "chevron.left")
                        }
                        Spacer()
                        Button("My profile") {
                            model.fetcher.webView.load(URLRequest(url: model.profileURL))
                        }
                        Spacer()
                        Button { model.fetcher.webView.reload() } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
        }
    }
}

struct BrowserToggle: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        Button { model.openBrowser() } label: { Image(systemName: "globe") }
    }
}

// MARK: Search

struct SearchTab: View {
    @EnvironmentObject var model: AppModel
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
            let found = await model.fetcher.search(q)
            if Task.isCancelled { return }
            results = found
            loading = false
        }
    }

    var body: some View {
        NavigationStack {
            List(results) { r in
                NavigationLink(r.name) { DetailView(url: r.url, name: r.name) }
            }
            .overlay {
                if loading && results.isEmpty {
                    ProgressView(model.syncing ? "Updating your account first…" : "Searching…")
                }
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
    }
}
