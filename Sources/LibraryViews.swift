import SwiftUI

// Shown when there's nothing from your account yet
struct AccountEmpty: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        ContentUnavailableView {
            Label(model.syncing ? "Reading your account…" : "Nothing here yet",
                  systemImage: model.syncing ? "arrow.triangle.2.circlepath" : "person.crop.circle")
        } description: {
            Text(model.syncing
                 ? "This takes about half a minute the first time."
                 : model.syncProblem ?? "Tap the globe, sign in to Fragrantica, then tap Done.")
        }
    }
}

struct SyncStatus: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if model.syncing { ProgressView() }
    }
}

// MARK: Wardrobe

struct WardrobeTab: View {
    @EnvironmentObject var model: AppModel
    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if model.shelves.isEmpty {
                    AccountEmpty().padding(.top, 60)
                }
                LazyVStack(alignment: .leading, spacing: 28) {
                    ForEach(model.shelves) { shelf in
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(shelf.displayTitle).font(.title3.bold())
                                Text("\(shelf.items.count)").foregroundStyle(.secondary)
                            }
                            LazyVGrid(columns: columns, spacing: 18) {
                                ForEach(shelf.items) { p in
                                    NavigationLink {
                                        DetailView(url: p.url, name: p.name)
                                    } label: {
                                        BottleTile(perfume: p, hasNote: model.note(for: p.url) != nil)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Wardrobe")
            .refreshable { await model.syncAccount() }
            .toolbar {
                SyncStatus()
                BrowserToggle()
            }
        }
    }
}

struct BottleTile: View {
    let perfume: PerfumeRef
    let hasNote: Bool

    var body: some View {
        VStack(spacing: 6) {
            AsyncImage(url: URL(string: perfume.image)) { $0.resizable().scaledToFit() }
                placeholder: { RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.1)) }
                .frame(height: 110)
                .overlay(alignment: .topTrailing) {
                    if hasNote {
                        Image(systemName: "note.text")
                            .font(.caption2)
                            .padding(4)
                            .background(.orange.opacity(0.85), in: Circle())
                            .foregroundStyle(.white)
                    }
                }
            Text(perfume.name)
                .font(.caption)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
    }
}

// MARK: Notes

struct NotesTab: View {
    @EnvironmentObject var model: AppModel
    @State private var filter = ""

    private var shown: [MyNote] {
        guard !filter.isEmpty else { return model.notes }
        return model.notes.filter {
            "\($0.name) \($0.brand) \($0.text)".localizedCaseInsensitiveContains(filter)
        }
    }

    var body: some View {
        NavigationStack {
            List(shown) { note in
                NavigationLink {
                    DetailView(url: note.url, name: note.name)
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Thumb(url: note.image)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(note.name).font(.subheadline.bold())
                            Text([note.brand, shortDate(note.date)].filter { !$0.isEmpty }
                                    .joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                            Text(note.text).font(.subheadline).lineLimit(3)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .overlay { if model.notes.isEmpty { AccountEmpty() } }
            .navigationTitle("My notes")
            .searchable(text: $filter, prompt: "Search your notes")
            .refreshable { await model.syncAccount() }
            .toolbar {
                SyncStatus()
                BrowserToggle()
            }
        }
    }
}

// MARK: Compare

struct CompareTab: View {
    @EnvironmentObject var model: AppModel
    @State private var picked: [PerfumeRef] = []
    @State private var filter = ""

    private var candidates: [PerfumeRef] {
        let all = model.allPerfumes
        guard !filter.isEmpty else { return all }
        return all.filter { "\($0.name) \($0.brand)".localizedCaseInsensitiveContains(filter) }
    }

    private func isPicked(_ p: PerfumeRef) -> Bool { picked.contains { $0.id == p.id } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(candidates) { p in
                        Button {
                            if isPicked(p) { picked.removeAll { $0.id == p.id } }
                            else if picked.count < 3 { picked.append(p) }
                        } label: {
                            HStack(spacing: 12) {
                                Thumb(url: p.image, size: 36)
                                Text(p.name).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: isPicked(p) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isPicked(p) ? Color.accentColor : Color.secondary)
                            }
                        }
                        .disabled(!isPicked(p) && picked.count >= 3)
                    }
                } header: {
                    Text("Pick 2 or 3 perfumes")
                }
            }
            .overlay { if model.allPerfumes.isEmpty { AccountEmpty() } }
            .searchable(text: $filter, prompt: "Find in your wardrobe and notes")
            .navigationTitle("Compare")
            .safeAreaInset(edge: .bottom) {
                if picked.count >= 2 {
                    NavigationLink {
                        CompareView(perfumes: picked)
                    } label: {
                        Text("Compare \(picked.count)")
                            .bold()
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.accentColor, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .padding()
                }
            }
            .toolbar {
                if !picked.isEmpty { Button("Clear") { picked = [] } }
            }
        }
    }
}

struct CompareView: View {
    let perfumes: [PerfumeRef]
    @EnvironmentObject var model: AppModel
    @State private var loaded: [String: PerfumeDetails] = [:]
    @State private var loading = true

    // Notes that appear in at least two of the perfumes
    private var shared: Set<String> {
        var count: [String: Int] = [:]
        for p in perfumes {
            for n in Set(loaded[p.id]?.allNotes ?? []) { count[n, default: 0] += 1 }
        }
        return Set(count.filter { $0.value >= 2 }.keys)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                row { p in
                    VStack(spacing: 8) {
                        Thumb(url: loaded[p.id]?.image ?? p.image, size: 90)
                        Text(p.name).font(.caption.bold()).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                }

                if !shared.isEmpty {
                    NoteChips(title: "In common", notes: shared.sorted(), highlight: shared)
                }

                section("My notes") { p in
                    Text(model.note(for: p.url)?.text ?? "—").font(.footnote)
                }
                if perfumes.contains(where: { !(loaded[$0.id]?.accords.isEmpty ?? true) }) {
                    section("Main accords") { p in AccordBars(accords: Array((loaded[p.id]?.accords ?? []).prefix(6))) }
                }
                noteRow("Top", \.top)
                noteRow("Heart", \.middle)
                noteRow("Base", \.base)
                noteRow("Notes", \.other)
            }
            .padding()
        }
        .overlay {
            if loading && loaded.count < perfumes.count {
                ProgressView("Loading \(loaded.count + 1) of \(perfumes.count)…")
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .navigationTitle("Compare")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            for p in perfumes {
                if let d = await model.loadDetails(p.url) { loaded[p.id] = d }
            }
            loading = false
        }
    }

    // One cell per perfume, side by side
    private func row<C: View>(@ViewBuilder _ cell: @escaping (PerfumeRef) -> C) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(perfumes) { p in
                cell(p).frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    private func section<C: View>(_ title: String,
                                  @ViewBuilder _ cell: @escaping (PerfumeRef) -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(title)
            row(cell)
        }
    }

    @ViewBuilder
    private func noteRow(_ title: String, _ key: KeyPath<PerfumeDetails, [String]>) -> some View {
        if perfumes.contains(where: { !(loaded[$0.id]?[keyPath: key].isEmpty ?? true) }) {
            section(title) { p in
                VStack(alignment: .leading, spacing: 4) {
                    let list = loaded[p.id]?[keyPath: key] ?? []
                    if list.isEmpty { Text("—").font(.footnote).foregroundStyle(.secondary) }
                    ForEach(list, id: \.self) { n in
                        Text(n)
                            .font(.footnote)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(shared.contains(n) ? Color.teal.opacity(0.35) : Color.clear,
                                        in: Capsule())
                    }
                }
            }
        }
    }
}
