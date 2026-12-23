import RobbieKit
import SwiftUI

/**
 The review queue (§3.4): the phone's half of "models propose, a person accepts". Claims held but
 in doubt come first, then proposals. A decision is queued, so one made without signal is kept
 and sent in order, and a claim with a decision still here shows that instead of the buttons.
 */
struct ReviewScreen: View {
    @Environment(AppServices.self) var services
    @Environment(RobbieModel.self) var model
    @State var withdrawing: ReviewClaim?

    private var confirming: Binding<Bool> {
        Binding(get: { withdrawing != nil }, set: { if !$0 { withdrawing = nil } })
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                Text(
                    "Agents propose; you decide. Nothing here is believed until you accept it, "
                        + "and nothing stops being believed until you say so."
                )
                .font(RobbieFont.bodyMedium)
                .foregroundStyle(Theme.onSurfaceVariant)
                .padding(.vertical, 8)
                banner
                content
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .background(Theme.background)
        .refreshable {
            model.loadReview()
            await waitWhile { model.loadingReview }
        }
        .navigationTitle("Review")
        .navigationBarTitleDisplayMode(.large)
        .robbieSnackbar()
        .onAppear { model.loadReview() }
        .onChange(of: services.networkReturns) { model.loadReview() }
        // Withdrawing flags whatever rested on the claim, which a stray tap should not do.
        .alert("Withdraw this claim?", isPresented: confirming, presenting: withdrawing) { claim in
            Button("Withdraw", role: .destructive) { model.withdrawClaim(claim) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(
                "It is kept and marked withdrawn. Claims that rested on it are flagged for you to re-read, "
                    + "not withdrawn with it."
            )
        }
    }

    @ViewBuilder private var banner: some View {
        if let words = model.error {
            // A newer proposal may only be known once the queue has been read again.
            let replaced = words == proposalReplaced && model.queuedCommands.contains {
                $0.refusedReason == words && refusedAccept($0, review: model.review).reason == newerProposalWaiting
            }
            ErrorBanner(text: replaced ? newerProposalWaiting : words)
        }
    }

    @ViewBuilder private var content: some View {
        if let claims = model.review {
            if claims.isEmpty {
                KindEmptyState(
                    shape: .roundedSquare, color: GraphColors.evidence, icon: .check, title: "Nothing waiting on you",
                    detail: "When an agent proposes a claim, or a correction casts doubt on something "
                        + "already accepted, it appears here.",
                    outline: .solid
                )
            }
            group("Held, but in doubt", claims.filter(\.inDoubt), GraphColors.doubt)
            group("Proposed", claims.filter { !$0.inDoubt }, GraphColors.claim)
        } else if model.loadingReview {
            ProgressView().frame(maxWidth: .infinity).padding(48)
        } else {
            KindEmptyState(
                shape: .roundedSquare, color: GraphColors.claim, icon: .quote, title: "The review queue is not loaded",
                detail: "This phone could not reach the brain. Pull down to try again.",
                action: "Try again", onAction: { model.loadReview() }
            )
        }
    }

    @ViewBuilder private func group(_ title: String, _ claims: [ReviewClaim], _ color: Color) -> some View {
        if !claims.isEmpty {
            // The heading brings its own margin, which the list already has.
            ListHeading(text: title, trailing: "\(claims.count)", color: color).padding(.horizontal, -16)
            let waiting = queuedClaimDecisions(model.queuedCommands)
            ForEach(claims) { claim in
                ClaimCard(claim: claim, queued: waiting[claim.id]) { withdrawing = claim }
            }
        }
    }
}

private struct ClaimCard: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router
    @Environment(\.horizontalSizeClass) var width
    var claim: ReviewClaim
    var queued: String?
    var onWithdraw: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let old = claim.correctionOf { comparison(spokenVoices(old.statement)) }
            summary
            // Outside the summary, which is read as one thing: this has a button of its own.
            if !claim.inDoubt, let line = namelessLine(claim.statement) { nameless(line) }
            if let queued {
                Text("\(queued) — on this phone, waiting to send")
                    .font(RobbieFont.labelMedium)
                    .foregroundStyle(Theme.primary)
            } else if claim.correctionOf != nil {
                replaceChoices
            } else {
                choices
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(border: claim.inDoubt ? GraphColors.doubt : Theme.outlineVariant, width: claim.inDoubt ? 1.5 : 1)
    }

    private var summary: some View {
        HStack(alignment: .top, spacing: 10) {
            if claim.correctionOf == nil {
                ClaimGlyph(standing: claim.inDoubt ? .inDoubt : .proposed, size: 40)
            }
            VStack(alignment: .leading, spacing: 4) {
                if claim.correctionOf == nil { Text(spokenVoices(claim.statement)).font(RobbieFont.bodyLarge) }
                SpaceTag(spaceId: claim.spaceId)
                Text(describe(claim)).font(RobbieFont.labelMedium).foregroundStyle(Theme.onSurfaceVariant)
                warnings
                ForEach(claim.replaces, id: \.claimId) { old in
                    Text("Replaces: \(spokenVoices(old.statement))")
                        .font(RobbieFont.bodySmall)
                        .foregroundStyle(Theme.onSurfaceVariant)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// An invitation: accepting without a name stays possible.
    private func nameless(_ line: String) -> some View {
        FlowLayout {
            Text(line)
                .font(RobbieFont.bodySmall)
                .foregroundStyle(Theme.onSurfaceVariant)
                .frame(minHeight: 44)
            // An older server does not say which note a proposal came from.
            if let note = claim.evidenceId {
                Button("Name voices") { router.nameVoices(of: note) }
                    .font(RobbieFont.labelLarge)
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
            }
        }
    }

    @ViewBuilder private var warnings: some View {
        if claim.inDoubt, let reason = claim.needsReviewReason {
            Text(reason).font(RobbieFont.bodySmall).foregroundStyle(GraphColors.doubt)
        }
        if let notice = sourceCorrectedNotice(claim.sourceCorrected, accepted: claim.inDoubt) {
            Text(notice).font(RobbieFont.bodySmall).foregroundStyle(GraphColors.doubt)
        }
    }

    /// Two choices drawn alike: replacing is never what happens by not choosing.
    private var replaceChoices: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Replace the old one") { model.acceptClaim(claim, replaceOld: true) }
                .buttonStyle(OutlinedButtonStyle())
            Button("Keep both") { model.acceptClaim(claim, replaceOld: false) }
                .buttonStyle(OutlinedButtonStyle())
            Text(
                "Keeping both marks the older one for a second look."
                    + (claim.supportCount == 0 ? " Accepting records it on your word." : "")
            )
            .font(RobbieFont.bodySmall)
            .foregroundStyle(Theme.onSurfaceVariant)
            Button("Withdraw the new wording", action: onWithdraw)
                .buttonStyle(.borderless)
                .frame(minHeight: 48)
        }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout {
                Button(claim.inDoubt ? "Still holds" : claim.supportCount > 0 ? "Accept" : "Accept on my word") {
                    model.acceptClaim(claim, replaceOld: false)
                }
                .buttonStyle(FilledButtonStyle())
                .fixedSize()
                Button("Withdraw", action: onWithdraw)
                    .buttonStyle(OutlinedButtonStyle())
                    .fixedSize()
            }
            // §11.3: said before they tap, not after.
            if !claim.inDoubt && claim.supportCount == 0 {
                Text("No evidence is attached, so accepting records it on your word rather than on a source.")
                    .font(RobbieFont.bodySmall)
                    .foregroundStyle(Theme.onSurfaceVariant)
            }
        }
    }

    /// The accepted claim and the new wording of it, side by side where there is room for both.
    private func comparison(_ accepted: String) -> some View {
        let layout = width == .regular
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
        return layout {
            wording("Accepted now", accepted, .held)
            wording("Proposed new wording", spokenVoices(claim.statement), .proposed)
        }
    }

    private func wording(_ label: String, _ statement: String, _ standing: ClaimStanding) -> some View {
        HStack(alignment: .top, spacing: 8) {
            ClaimGlyph(standing: standing, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(RobbieFont.labelMedium).foregroundStyle(Theme.onSurfaceVariant)
                Text(statement).font(RobbieFont.bodyLarge)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

private func describe(_ claim: ReviewClaim) -> String {
    var parts: [String] = []
    if let type = claim.claimType { parts.append(type) }
    let count = claim.supportCount
    parts.append(count == 0 ? "no evidence" : count == 1 ? "1 source" : "\(count) sources")
    switch claim.sourceType {
    case "model": parts.append(claim.modelId.map { "proposed by \($0)" } ?? "proposed by a model")
    case "user", "device": parts.append("proposed by you")
    default:
        if let source = claim.sourceType { parts.append("from \(source)") }
    }
    parts.append(relativeLabel(claim.needsReviewSince ?? claim.createdAt))
    return parts.joined(separator: " · ")
}

/// Claim id to what this phone is still holding for it.
private func queuedClaimDecisions(_ commands: [PendingCommand]) -> [String: String] {
    var labels: [String: String] = [:]
    for command in commands where command.state == .pending {
        let label: String
        switch command.commandType {
        case "claim.accept": label = "Accepted"
        case "claim.retract": label = "Withdrawn"
        default: continue
        }
        if let id = command.decidedClaimId { labels[id] = label }
        if let id = command.replacedClaimId { labels[id] = "Being replaced" }
    }
    return labels
}
