import RobbieKit
import SwiftUI

/**
 What the brain believes (§3.4), and the one place on the phone to take something back.
 Withdrawing keeps the claim and marks it; what rested on it is flagged, not withdrawn with it.
 */
struct KnownScreen: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router
    @State var words = ""
    @State var withdrawing: Belief?

    private var beliefs: [Belief]? {
        model.known?.filter { inView($0.spaceId, filter: model.viewFilter) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                Text(
                    "Everything you have accepted and not taken back. Withdraw what is wrong, outdated "
                        + "or repeated; it is kept and marked, not erased."
                )
                .font(RobbieFont.bodyMedium)
                .foregroundStyle(Theme.onSurfaceVariant)
                .padding(.vertical, 8)
                SpaceFilterChip()
                if beliefs?.isEmpty == false { filterField }
                if let error = model.error { ErrorBanner(text: error) }
                content
                truncation
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Theme.background)
        .refreshable {
            model.loadKnown()
            await waitWhile { model.loadingKnown }
        }
        .navigationTitle("What I know")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            // How the claims hang together lives one step from the list of them.
            ToolbarItem(placement: .primaryAction) {
                Button { router.open(.graph) } label: { LucideIcon(.share2, size: 22) }
                    .accessibilityLabel("Belief map")
            }
        }
        .robbieSnackbar()
        .onAppear { model.loadKnown() }
        #if DEBUG
        .task(id: beliefs?.count) { if DemoLaunch.startsWithdrawing { withdrawing = beliefs?.first } }
        #endif
        .sheet(item: $withdrawing) { belief in
            WithdrawSheet(statement: spokenVoices(belief.statement)) { model.withdrawBelief(belief, reason: $0) }
        }
    }

    private var filterField: some View {
        HStack(spacing: 8) {
            LucideIcon(.search, size: 20).foregroundStyle(Theme.onSurfaceVariant)
            TextField("Filter what you know", text: $words)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .overlay(Capsule().stroke(Theme.outline, lineWidth: 1))
    }

    @ViewBuilder private var content: some View {
        if let beliefs {
            let shown = beliefs.filter { containsFolded(spokenVoices($0.statement), words) }
            if beliefs.isEmpty {
                KindEmptyState(
                    shape: .roundedSquare, color: GraphColors.claim, icon: .quote, title: "Nothing accepted yet",
                    detail: "Claims you accept in Review appear here, and stay until you withdraw them."
                )
            } else if shown.isEmpty {
                KindEmptyState(
                    shape: .roundedSquare, color: GraphColors.claim, icon: .search, title: "Nothing matches",
                    detail: "No accepted claim contains \"\(words.trimmingCharacters(in: .whitespacesAndNewlines))\"."
                )
            } else {
                list(shown, total: beliefs.count)
            }
        } else if model.loadingKnown {
            ProgressView().frame(maxWidth: .infinity).padding(48)
        } else {
            KindEmptyState(
                shape: .roundedSquare, color: GraphColors.claim, icon: .bookOpen, title: "Not loaded",
                detail: "This phone could not reach the brain. Pull down to try again.",
                action: "Try again", onAction: { model.loadKnown() }
            )
        }
    }

    @ViewBuilder private func list(_ shown: [Belief], total: Int) -> some View {
        let blank = words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ListHeading(
            text: blank ? "Believed" : "Matching", trailing: blank ? "\(shown.count)" : "\(shown.count) of \(total)"
        )
        .padding(.horizontal, -16)
        let waiting = queuedWithdrawals(model.queuedCommands)
        ForEach(shown) { belief in
            BeliefCard(belief: belief, queued: waiting.contains(belief.id)) { withdrawing = belief }
        }
    }

    @ViewBuilder private var truncation: some View {
        if model.knownTruncated {
            Text(
                model.knownMissesRecent
                    // An older Brain Server ignores the order this app asks for.
                    ? "Showing 500 of your accepted claims, but not the most recent: this Brain Server is "
                        + "older than this app. Update it to see the latest here."
                    : "Showing the 500 most recent. Older accepted claims are not listed here."
            )
            .font(RobbieFont.bodySmall)
            .foregroundStyle(Theme.onSurfaceVariant)
            .padding(.vertical, 8)
        }
    }
}

private struct BeliefCard: View {
    var belief: Belief
    var queued: Bool
    var onWithdraw: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ClaimGlyph(standing: queued ? .withdrawn : .held, size: 40)
            VStack(alignment: .leading, spacing: 6) {
                Text(spokenVoices(belief.statement)).font(RobbieFont.bodyLarge)
                SpaceTag(spaceId: belief.spaceId)
                FlowLayout {
                    // Memory Gold: a person accepted this, the one thing gold means.
                    Pill(label: "Accepted by you", color: Theme.humanAuthority)
                    Text(describe(belief)).font(RobbieFont.labelMedium).foregroundStyle(Theme.onSurfaceVariant)
                }
                if queued {
                    Text("Withdrawn — on this phone, waiting to send")
                        .font(RobbieFont.labelMedium)
                        .foregroundStyle(Theme.primary)
                } else {
                    Button("Withdraw", action: onWithdraw)
                        .buttonStyle(OutlinedButtonStyle())
                        .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .card()
    }
}

/**
 The server requires a reason, and it is what a later reader sees next to the withdrawn claim,
 so it is asked for. The common ones are one tap away.
 */
struct WithdrawSheet: View {
    @Environment(\.dismiss) var dismiss
    var statement: String
    var onConfirm: (String) -> Void
    @State var chosen = "It was wrong"
    @State var other = ""

    private static let another = "Another reason"
    let reasons = ["It was wrong", "It no longer holds", "It is a duplicate", WithdrawSheet.another]

    private var reason: String {
        chosen == Self.another ? other.trimmingCharacters(in: .whitespacesAndNewlines) : chosen
    }

    var body: some View {
        NavigationStack {
            FittedSheet {
                VStack(alignment: .leading, spacing: 4) {
                    Text("“\(statement)”").font(RobbieFont.bodyMedium)
                    Text(
                        "It is kept and marked withdrawn. Claims that rested on it are flagged for you to "
                            + "re-read, not withdrawn with it."
                    )
                    .font(RobbieFont.bodySmall)
                    .foregroundStyle(Theme.onSurfaceVariant)
                    ForEach(reasons, id: \.self) { option($0) }
                    if chosen == Self.another {
                        LabelledField(label: "Reason", placeholder: "", text: $other)
                    }
                }
                .padding(20)
            }
            .navigationTitle("Withdraw this claim?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Withdraw") {
                        onConfirm(reason)
                        dismiss()
                    }
                    .disabled(reason.isEmpty)
                }
            }
        }
        #if DEBUG
        // The reason in one's own words is the field to picture.
        .onAppear { if DemoLaunch.startsWithdrawing { chosen = Self.another } }
        #endif
    }

    private func option(_ text: String) -> some View {
        Button { chosen = text } label: {
            HStack(spacing: 8) {
                Image(systemName: chosen == text ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(chosen == text ? Theme.primary : Theme.onSurfaceVariant)
                Text(text).foregroundStyle(Theme.onSurface)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen == text ? .isSelected : [])
    }
}

private func describe(_ belief: Belief) -> String {
    let sensitivity = belief.sensitivity.flatMap { $0 == "internal" ? nil : $0 }
    let when = belief.acceptedAt.map { relativeLabel($0) }.flatMap { $0.isEmpty ? nil : $0 }
    return [belief.claimType, sensitivity, when].compactMap { $0 }.joined(separator: " · ")
}

/// Claim ids with a withdrawal still on this phone, so it is not offered twice.
private func queuedWithdrawals(_ commands: [PendingCommand]) -> Set<String> {
    Set(commands.filter { $0.state == .pending && $0.commandType == "claim.retract" }.compactMap(\.decidedClaimId))
}
