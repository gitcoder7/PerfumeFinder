import SwiftUI

// Holds your wardrobe, notes and perfume details, and keeps a copy on the phone
@MainActor
final class AppModel: ObservableObject {
    let fetcher = Fetcher()
    let username = "nikg07"   // your Fragrantica username

    @Published var shelves: [Shelf] = []
    @Published var notes: [MyNote] = []
    @Published var details: [String: PerfumeDetails] = [:]
    @Published var syncing = false
    @Published var syncProblem: String?
    @Published var showBrowser = false {
        didSet {   // after you close the browser (e.g. you just signed in), refresh
            if oldValue && !showBrowser { Task { await syncAccount() } }
        }
    }
    private var lastSync: Date?

    var profileURL: URL { URL(string: "https://www.fragrantica.com/@\(username)")! }

    init() {
        load()
        fetcher.isBlocked = { [weak self] in self?.showBrowser ?? false }
    }

    // MARK: Account

    func syncIfStale() async {
        if let lastSync, Date().timeIntervalSince(lastSync) < 6 * 3600 { return }
        await syncAccount()
    }

    func syncAccount() async {
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        let w = await fetcher.wardrobe(user: username)
        let n = await fetcher.notes(user: username)
        if let w { shelves = w }
        if let n { notes = n }
        syncProblem = (w == nil && n == nil)
            ? "Couldn't read your account. Tap the globe, sign in to Fragrantica, then tap Done."
            : nil
        if w != nil || n != nil { lastSync = Date() }
        save()
    }

    func note(for url: String) -> MyNote? {
        let id = perfumeID(url)
        return notes.first { $0.id == id }
    }

    // Every perfume from your wardrobe and notes, for the Compare picker
    var allPerfumes: [PerfumeRef] {
        var seen = Set<String>(), out: [PerfumeRef] = []
        for p in shelves.flatMap(\.items) + notes.map(\.ref) where !seen.contains(p.id) {
            seen.insert(p.id)
            out.append(p)
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Perfumes

    func loadDetails(_ url: String, force: Bool = false) async -> PerfumeDetails? {
        let id = perfumeID(url)
        if !force, let d = details[id] { return d }
        guard let d = await fetcher.details(url) else { return details[id] }
        details[id] = d
        save()
        return d
    }

    func saveNote(url: String, name: String, text: String) async -> Bool {
        guard await fetcher.saveNote(url: url, text: text) else { return false }
        let id = perfumeID(url)
        let old = note(for: url)
        notes.removeAll { $0.id == id }
        if !text.isEmpty {
            let image = old?.image ?? details[id]?.image ?? ""
            notes.insert(MyNote(url: url, name: old?.name ?? name, brand: old?.brand ?? "",
                                date: ISO8601DateFormatter().string(from: Date()),
                                text: text, image: image), at: 0)
        }
        save()
        return true
    }

    func openBrowser(_ url: URL? = nil) {
        if let url {
            fetcher.webView.load(URLRequest(url: url))
        } else if fetcher.webView.url == nil {
            fetcher.webView.load(URLRequest(url: URL(string: "https://www.fragrantica.com/")!))
        }
        showBrowser = true
    }

    // MARK: Saved copy on the phone

    private struct Cache: Codable {
        var shelves: [Shelf]
        var notes: [MyNote]
        var details: [String: PerfumeDetails]
        var lastSync: Date?
    }

    private var cacheURL: URL { URL.documentsDirectory.appending(path: "cache.json") }

    private func load() {
        guard let data = try? Data(contentsOf: cacheURL),
              let c = try? JSONDecoder().decode(Cache.self, from: data) else { return }
        shelves = c.shelves
        notes = c.notes
        details = c.details
        lastSync = c.lastSync
    }

    private func save() {
        let c = Cache(shelves: shelves, notes: notes, details: details, lastSync: lastSync)
        try? JSONEncoder().encode(c).write(to: cacheURL)
    }
}
