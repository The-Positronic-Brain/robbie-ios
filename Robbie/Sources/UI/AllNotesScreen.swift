import RobbieKit
import SwiftUI

/// Every note, spoken and written: searched, narrowed and paged.
struct AllNotesScreen: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router

    private var query: NotesQuery {
        let ids = model.viewFilter.map { [$0] } ?? model.spaces.map(\.id)
        return NotesQuery(spaceIds: ids, kind: model.allNotes.kind, text: model.allNotes.text)
    }

    var body: some View {
        let listed = withSent(model.allNotes.page, model.local, query)
        let unsent = notSentYet(model.local, query, everySpace: model.viewFilter == nil)
        VStack(alignment: .leading, spacing: 0) {
            SearchField()
            filters
            if model.allNotes.loading {
                ProgressView().frame(maxWidth: .infinity)
            }
            summary(listed, total: listed.total + unsent.count)
            list(listed, unsent)
        }
        .background(Theme.background)
        .navigationTitle("All notes")
        .navigationBarTitleDisplayMode(.inline)
        .robbieSnackbar()
        .task { model.openAllNotes() }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                kindChip(nil, "All")
                kindChip(noteKindAudio, "Voice")
                kindChip(noteKindText, "Written")
                SpaceFilterChip()
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
        }
    }

    private func kindChip(_ kind: String?, _ label: String) -> some View {
        let selected = model.allNotes.kind == kind
        return Button { model.filterNotesByKind(kind) } label: {
            Text(label)
                .font(RobbieFont.labelLarge)
                .foregroundStyle(selected ? Theme.onPrimaryContainer : Theme.onSurface)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(selected ? Theme.primaryContainer : .clear, in: Capsule())
                .overlay(Capsule().stroke(Theme.outlineVariant, lineWidth: selected ? 0 : 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func summary(_ listed: NotesPage, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(total == 1 ? "1 note" : "\(total) notes")
                .font(RobbieFont.labelLarge)
                .foregroundStyle(Theme.onSurfaceVariant)
                .padding(.vertical, 4)
            if listed.source == .cache {
                Text("Offline. Showing and searching only the notes saved on this phone.")
                    .font(RobbieFont.bodyMedium)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
    }

    private func list(_ listed: NotesPage, _ unsent: [LocalNote]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if listed.source == .oldServer { OldServerNotice() }
                notSent(unsent)
                if listed.items.isEmpty && unsent.isEmpty && !model.allNotes.loading {
                    empty(listed)
                }
                rows(listed.items)
                footer
            }
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await reload() }
    }

    private func reload() async {
        model.reloadNotes(pulled: true)
        repeat {
            do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
        } while model.allNotes.refreshing
    }

    @ViewBuilder private func notSent(_ unsent: [LocalNote]) -> some View {
        if !unsent.isEmpty {
            Text("Not sent yet")
                .font(RobbieFont.titleSmall)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(unsent.enumerated()), id: \.element.rowId) { index, local in
                NoteRow(
                    note: local.item, last: index == unsent.count - 1, preview: true, status: "On this phone",
                    // A recording still here has nothing to open yet.
                    onTap: local.item.kind == noteKindText ? { router.open(.note(local.rowId)) } : nil
                )
                rename(local)
            }
        }
    }

    /// A recording has no screen to rename it from until it is sent.
    @ViewBuilder private func rename(_ local: LocalNote) -> some View {
        if let note = model.queued.first(where: { $0.id == local.rowId }), model.mayRename(note) {
            Button("Rename") { model.askRenameRecording(note.id) }
                .font(RobbieFont.labelLarge)
                .buttonStyle(.borderless)
                .frame(minHeight: 44)
                .padding(.leading, 72)
                .accessibilityLabel("Rename \(local.item.title ?? untitledNote)")
        }
    }

    private func empty(_ listed: NotesPage) -> some View {
        let text = model.allNotes.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let narrowed = !text.isEmpty || model.allNotes.kind != nil || model.viewFilter != nil
        let detail = listed.source == .cache ? "Nothing saved on this phone matches."
            : narrowed ? "Try other words or fewer filters." : "What you say or write appears here."
        return KindEmptyState(
            shape: .hexagon, color: GraphColors.evidence, icon: .fileText,
            title: narrowed ? "Nothing found" : "No notes yet", detail: detail
        )
    }

    private func rows(_ items: [NoteListItem]) -> some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, note in
            let group = noteGroup(note.capturedAt)
            VStack(spacing: 0) {
                if index == 0 || noteGroup(items[index - 1].capturedAt) != group {
                    DayMarker(day: group, first: index == 0)
                }
                NoteRow(note: note, last: index == items.count - 1, preview: true) {
                    router.open(.note(note.id))
                }
            }
            .onAppear {
                if index >= items.count - 8 && !model.allNotes.moreFailed { model.loadMoreNotes() }
            }
        }
    }

    @ViewBuilder private var footer: some View {
        if model.allNotes.loadingMore {
            ProgressView().padding(.horizontal, 20).padding(.vertical, 12)
        }
        if model.allNotes.moreFailed {
            Button("Could not load more. Try again") { model.loadMoreNotes() }
                .frame(maxWidth: .infinity, minHeight: 48)
        }
    }
}

private struct SearchField: View {
    @Environment(RobbieModel.self) var model

    var body: some View {
        HStack(spacing: 8) {
            LucideIcon(.search, size: 20).foregroundStyle(Theme.onSurfaceVariant)
            TextField(
                "Search notes",
                text: Binding(get: { model.allNotes.text }, set: { model.searchNotes($0) })
            )
            .autocorrectionDisabled()
            .submitLabel(.search)
            if !model.allNotes.text.isEmpty {
                Button { model.searchNotes("") } label: {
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
        .padding(.top, 8)
    }
}
