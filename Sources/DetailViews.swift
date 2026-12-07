import SwiftUI

struct DetailView: View {
    let url: String
    let name: String
    @EnvironmentObject var model: AppModel
    @State private var details: PerfumeDetails?
    @State private var failed = false
    @State private var editing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let d = details {
                    BottleImage(primary: d.image, fallback: d.fallbackImage)
                        .frame(maxWidth: .infinity)
                        .frame(height: 300)
                    Text(d.name)
                        .font(.title3.bold())
                        .frame(maxWidth: .infinity, alignment: .center)
                        .multilineTextAlignment(.center)
                } else if failed {
                    Text("Couldn't read the page. Pull down to try again, or open it on Fragrantica.")
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView("Loading…").frame(maxWidth: .infinity).padding(.top, 40)
                }

                MyNoteCard(note: model.note(for: url)) { editing = true }

                if let d = details {
                    if !d.accords.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionLabel("Main accords")
                            AccordBars(accords: d.accords)
                        }
                    }
                    NoteChips(title: "Top notes", notes: d.top)
                    NoteChips(title: "Heart notes", notes: d.middle)
                    NoteChips(title: "Base notes", notes: d.base)
                    NoteChips(title: "Notes", notes: d.other)
                }

                Button {
                    model.openBrowser(URL(string: url))
                } label: {
                    Label("Open on Fragrantica", systemImage: "safari")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .padding()
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { BrowserToggle() }
        .refreshable {
            if let d = await model.loadDetails(url, force: true) { details = d }
        }
        .sheet(isPresented: $editing) {
            NoteEditor(url: url, name: details?.name ?? name)
        }
        .task {
            details = model.details[perfumeID(url)]
            if details == nil {
                details = await model.loadDetails(url)
                failed = details == nil
            }
        }
    }
}

// Your private note, with an edit button
struct MyNoteCard: View {
    let note: MyNote?
    let edit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionLabel("My note")
                Spacer()
                Button(note == nil ? "Add note" : "Edit", action: edit)
                    .font(.subheadline.weight(.semibold))
            }
            if let note {
                Text(note.text)
                Text(shortDate(note.date)).font(.caption).foregroundStyle(.secondary)
            } else {
                Text("No note yet").foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct NoteEditor: View {
    let url: String
    let name: String
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var saving = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: $text)
                    .frame(minHeight: 160)
                    .padding(8)
                    .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                Text("\(text.count)/255")
                    .font(.caption)
                    .foregroundStyle(text.count > 255 ? Color.red : Color.secondary)
                if saving {
                    Text("Saving on Fragrantica… this takes a few seconds.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if failed {
                    Text("Couldn't save it on Fragrantica. You can do it on the website instead.")
                        .font(.footnote).foregroundStyle(.red)
                    Button("Open on Fragrantica") {
                        dismiss()
                        Task {
                            try? await Task.sleep(for: .milliseconds(600))
                            model.openBrowser(URL(string: url))
                        }
                    }
                }
                Spacer()
            }
            .padding()
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Save") {
                            Task {
                                saving = true
                                failed = false
                                let ok = await model.saveNote(url: url, name: name, text: text)
                                saving = false
                                if ok { dismiss() } else { failed = true }
                            }
                        }
                        .disabled(text.count > 255)
                    }
                }
            }
            .onAppear { text = model.note(for: url)?.text ?? "" }
        }
    }
}

// MARK: Small building blocks

struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
    }
}

// Bottle photo; if it fails to load, falls back to the page's share image
struct BottleImage: View {
    let primary: String
    let fallback: String

    var body: some View {
        AsyncImage(url: URL(string: primary)) { phase in
            if let img = phase.image {
                img.resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            } else if phase.error != nil {
                AsyncImage(url: URL(string: fallback)) {
                    $0.resizable().scaledToFit()
                } placeholder: { ProgressView() }
            } else {
                ProgressView()
            }
        }
    }
}

struct Thumb: View {
    let url: String
    var size: CGFloat = 44

    var body: some View {
        AsyncImage(url: URL(string: url)) { $0.resizable().scaledToFit() }
            placeholder: { Color.secondary.opacity(0.1) }
            .frame(width: size, height: size * 1.2)
    }
}

struct NoteChips: View {
    let title: String
    let notes: [String]
    var highlight: Set<String> = []

    var body: some View {
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(title)
                FlowLayout(spacing: 8) {
                    ForEach(notes, id: \.self) { note in
                        Text(note)
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(highlight.contains(note)
                                        ? Color.teal.opacity(0.35) : Color.secondary.opacity(0.15),
                                        in: Capsule())
                    }
                }
            }
        }
    }
}

struct AccordBars: View {
    let accords: [Accord]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(accords, id: \.name) { a in
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(accordColor(a.name).gradient)
                            .frame(width: max(40, geo.size.width * min(a.weight, 100) / 100))
                        Text(a.name)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.black.opacity(0.8))
                            .lineLimit(1)
                            .padding(.leading, 8)
                    }
                }
                .frame(height: 20)
            }
        }
    }
}

func accordColor(_ name: String) -> Color {
    let n = name.lowercased()
    let table: [(String, Color)] = [
        ("citrus", .yellow), ("fresh spicy", .green), ("warm spicy", .orange),
        ("vanilla", Color(red: 0.95, green: 0.85, blue: 0.65)), ("sweet", .pink),
        ("amber", Color(red: 0.95, green: 0.6, blue: 0.3)), ("woody", .brown),
        ("aromatic", .teal), ("floral", .pink), ("fruity", .red), ("leather", .brown),
        ("powdery", Color(red: 0.9, green: 0.8, blue: 0.9)), ("fresh", .cyan),
        ("green", .green), ("aquatic", .blue), ("marine", .blue), ("tobacco", .brown),
        ("smoky", .gray), ("musky", Color(red: 0.85, green: 0.8, blue: 0.85)),
        ("earthy", .brown), ("balsamic", .orange), ("lavender", .purple),
        ("coffee", .brown), ("oud", .brown), ("patchouli", .brown), ("cinnamon", .orange)
    ]
    return table.first { n.contains($0.0) }?.1.opacity(0.8) ?? Color.teal.opacity(0.6)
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
