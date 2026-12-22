import RobbieKit
import SwiftUI

/// Search what has been captured (§12.1). Every result quotes the passage that matched.
struct SearchScreen: View {
    @Environment(RobbieModel.self) var model
    @State var text = ""
    @FocusState var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            field
            if model.searching {
                ProgressView().progressViewStyle(.linear).padding(.horizontal, 16).padding(.vertical, 8)
            }
            results
        }
        .background(Theme.background)
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.large)
        .robbieSnackbar()
        .onAppear {
            text = model.searchQuery
            if !model.searched { typing = true }
        }
    }

    private var field: some View {
        HStack(spacing: 8) {
            LucideIcon(.search, size: 20).foregroundStyle(Theme.onSurfaceVariant)
            TextField("What are you looking for?", text: $text)
                .submitLabel(.search)
                .focused($typing)
                .onSubmit { model.search(text) }
            if !text.isEmpty {
                Button { text = "" } label: {
                    LucideIcon(.x, size: 20).frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .overlay(Capsule().stroke(Theme.outline, lineWidth: 1))
        .padding(.horizontal, 16)
    }

    private var results: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if let error = model.error { ErrorBanner(text: error) }
                if !model.searchDegraded.isEmpty {
                    // The server searched less than asked: a thin result must not read as "not in your notes".
                    Text("Searched by words only: " + model.searchDegraded.joined(separator: "; "))
                        .font(RobbieFont.bodySmall)
                        .foregroundStyle(Theme.onSurfaceVariant)
                }
                empty
                hits
            }
            .padding(EdgeInsets(top: 8, leading: 16, bottom: 24, trailing: 16))
        }
        .scrollDismissesKeyboard(.immediately)
    }

    @ViewBuilder private var empty: some View {
        if !model.searching && model.searchHits.isEmpty {
            if !model.searched {
                KindEmptyState(
                    shape: .hexagon, color: GraphColors.evidence, icon: .search, title: "Search everything you said",
                    detail: "Words and meaning, across your notes. A note still on its way, or still being "
                        + "transcribed, is not searchable yet."
                )
            } else if model.error == nil {
                KindEmptyState(
                    shape: .hexagon, color: GraphColors.evidence, icon: .fileX, title: "Nothing found",
                    detail: "No note matched \"\(model.searchQuery)\". Try other words, or fewer of them."
                )
            }
        }
    }

    @ViewBuilder private var hits: some View {
        let found = model.searchHits
        if !found.isEmpty {
            Text(found.count == 1 ? "1 note" : "\(found.count) notes")
                .font(RobbieFont.labelLarge)
                .foregroundStyle(Theme.onSurfaceVariant)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(found) { HitCard(hit: $0) }
        }
    }
}

/// A result: the note's hexagon, its title (quieter when derived) and the passages that matched.
private struct HitCard: View {
    @Environment(Router.self) var router
    var hit: SearchHit

    private var meta: String {
        var parts: [String] = []
        if let at = hit.createdAt {
            parts.append("\(dayLabel(at)) \(timeLabel(at))".trimmingCharacters(in: .whitespaces))
        }
        parts.append(sourceLabel(hit.sourceType))
        return parts.joined(separator: " · ")
    }

    var body: some View {
        Button { router.open(.note(hit.evidenceId)) } label: {
            HStack(alignment: .top, spacing: 12) {
                NodeGlyph(shape: .hexagon, color: GraphColors.evidence, icon: .audioLines, size: 36, filled: true)
                words
            }
            .padding(14)
            .card()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Open note")
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 6) {
            NoteTitle(
                title: hit.title.flatMap { $0.isEmpty ? nil : $0 }, auto: hit.titleIsAuto, font: RobbieFont.titleSmall
            )
            SpaceTag(spaceId: hit.spaceId)
            ForEach(Array(hit.citations.prefix(2).enumerated()), id: \.offset) { quote($0.element.snippet) }
            Text(meta).font(RobbieFont.labelMedium).foregroundStyle(Theme.onSurfaceVariant)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func quote(_ snippet: String) -> some View {
        Text(highlighted(snippet.trimmingCharacters(in: .whitespacesAndNewlines)))
            .font(RobbieFont.bodyMedium)
            .foregroundStyle(Theme.onSurface)
            .lineLimit(4)
            .padding(.leading, 11)
            .overlay(alignment: .leading) {
                Capsule().fill(GraphColors.evidence.opacity(0.6)).frame(width: 3)
            }
    }
}

/// Where a piece of evidence came from, in words. Shared with the map.
func sourceLabel(_ sourceType: String?) -> String {
    switch sourceType {
    case "device": return "from a device"
    case "user": return "written by you"
    case "import": return "imported"
    case "connector": return "from a connector"
    case "model": return "written by a model"
    default: return "source unknown"
    }
}

/// The server's highlights as emphasis; everything else exactly as it was written.
private func highlighted(_ snippet: String) -> AttributedString {
    var text = AttributedString()
    for part in snippetParts(snippet) {
        var piece = AttributedString(part.text)
        if part.matched { piece.inlinePresentationIntent = .stronglyEmphasized }
        text += piece
    }
    return text
}
