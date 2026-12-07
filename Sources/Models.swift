import Foundation

// A perfume as it appears in a list (search, wardrobe, notes)
struct PerfumeRef: Codable, Hashable, Identifiable {
    let name: String
    let url: String
    let image: String
    let brand: String
    var id: String { perfumeID(url) }
}

struct SearchResult: Codable, Hashable, Identifiable {
    let name: String
    let url: String
    var id: String { url }
}

struct Accord: Codable, Hashable {
    let name: String
    let weight: Double   // 0–100, how long the bar is on Fragrantica
}

struct PerfumeDetails: Codable {
    let name: String
    let image: String
    let fallbackImage: String
    let accords: [Accord]
    let top: [String]
    let middle: [String]
    let base: [String]
    let other: [String]
    var allNotes: [String] { top + middle + base + other }
    var hasNotes: Bool { !allNotes.isEmpty }
}

// One shelf of your wardrobe: "Perfumes I Have", "for test", …
struct Shelf: Codable, Identifiable {
    let title: String
    let items: [PerfumeRef]
    var id: String { title }

    var displayTitle: String {
        let t = title.replacingOccurrences(of: "Perfumes I ", with: "I ")
        return t.prefix(1).uppercased() + t.dropFirst()
    }
}

// Your private note on a perfume
struct MyNote: Codable, Identifiable {
    let url: String
    let name: String
    let brand: String
    let date: String     // ISO date from Fragrantica
    let text: String
    let image: String
    var id: String { perfumeID(url) }
    var ref: PerfumeRef { PerfumeRef(name: name, url: url, image: image, brand: brand) }
}

struct NotesPage: Codable {
    let done: Bool
    let notes: [MyNote]
}

struct Stage: Codable {
    let stage: String
}

// "…/The-One-for-Men-Eau-de-Parfum-31909.html" → "31909"
func perfumeID(_ url: String) -> String {
    guard let r = url.range(of: #"-\d+\.html"#, options: .regularExpression) else { return url }
    return String(url[r].dropFirst().dropLast(5))
}

func shortDate(_ iso: String) -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    guard let d = f.date(from: iso) ?? ISO8601DateFormatter().date(from: iso) else {
        return String(iso.prefix(10))
    }
    return d.formatted(date: .abbreviated, time: .omitted)
}
