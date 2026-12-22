import RobbieKit
import SwiftUI

/**
 Where saying something starts: one tap on the orb, in the thumb's reach. Where it goes and who
 speaks are always in sight above it; neither has to be touched first.
 */
struct CaptureDock: View {
    @Environment(RobbieModel.self) var model
    @Environment(Router.self) var router
    @Environment(AppServices.self) var services

    private var recording: Bool { services.recording.recording }

    private var destination: Space? {
        guard recording else { return model.destination }
        return model.spaces.first { $0.id == model.capture.state.spaceId }
    }

    var body: some View {
        VStack(spacing: 6) {
            if recording { RecordingFields() }
            chips
                .padding(.top, 4)
            actions
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28)
                .fill(Theme.dock)
                .shadow(color: .black.opacity(0.18), radius: 10, y: -2)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    /// Side by side, or one under the other where large text leaves no room.
    private var chips: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { chipItems }
            VStack(spacing: 6) { chipItems }
        }
    }

    @ViewBuilder private var chipItems: some View {
        @Bindable var controller = services.recording
        DestinationChip(destination: destination, locked: recording)
        VoicesChip(several: $controller.diarize)
    }

    private var actions: some View {
        HStack {
            DockAction(icon: .penLine, label: "Write", description: "Write a note") { router.open(.write) }
                .disabled(recording)
            Spacer()
            RecordOrb(recording: recording, level: services.recording.level) { services.recording.toggle() }
            Spacer()
            DockAction(icon: .search, label: "Search", description: "Search your notes") { router.open(.search) }
                .disabled(recording)
        }
    }
}

private struct RecordingFields: View {
    @Environment(AppServices.self) var services

    var body: some View {
        @Bindable var controller = services.recording
        VStack(spacing: 8) {
            HStack(spacing: 16) {
                Text(formatDuration(controller.elapsedMs))
                    .font(.largeTitle.weight(.bold).monospacedDigit())
                    .foregroundStyle(Theme.recording)
                    .accessibilityLabel("Recording, \(formatDuration(controller.elapsedMs))")
                LevelBars(history: controller.history)
                    .frame(height: 40)
            }
            TextField("What is this about? (optional)", text: $controller.title)
                .padding(10)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.outline, lineWidth: 1))
                .submitLabel(.done)
        }
    }
}

/// Who speaks: a switch drawn as a chip. Off after every recording, since telling speakers apart
/// costs the server about double.
private struct VoicesChip: View {
    @Binding var several: Bool

    var body: some View {
        Button { several.toggle() } label: {
            HStack(spacing: 8) {
                LucideIcon(several ? .users : .user, size: 18)
                Text(several ? "Several voices" : "One voice").font(RobbieFont.labelLarge)
            }
            .foregroundStyle(several ? Theme.onPrimary : Theme.onSurface)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .background(Capsule().fill(several ? Theme.primary : Color.clear))
            .overlay(Capsule().stroke(several ? Theme.primary : Theme.outline, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle("Several people speaking", isOn: $several) }
    }
}

private struct DockAction: View {
    @Environment(\.isEnabled) var enabled
    var icon: Lucide
    var label: String
    var description: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                LucideIcon(icon, size: 24)
                Text(label).font(RobbieFont.labelLarge).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(Theme.onSurface.opacity(enabled ? 1 : 0.38))
            .frame(width: 76)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(description)
    }
}

/**
 The app's signature. Three nodes in the map's colours on an orbit around it: a note, a claim,
 someone. While recording the orbit turns and breathes with the microphone level; with motion
 reduced it holds still and the level shows as bars alone.
 */
private struct RecordOrb: View {
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    var recording: Bool
    var level: Double
    var onToggle: () -> Void
    /// The nodes fan out onto the orbit once, on arrival.
    @State var arrived = Date.now
    /// An idle home screen draws nothing frame by frame.
    @State var settled = false

    var body: some View {
        Button(action: onToggle) {
            ZStack {
                orbit
                disc
            }
            .frame(width: 116, height: 116)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(recording ? "Stop recording" : "Record a voice note")
    }

    private var orbit: some View {
        TimelineView(.animation(paused: reduceMotion || (!recording && settled))) { timeline in
            Canvas { context, size in draw(context, size, at: timeline.date) }
        }
        .accessibilityHidden(true)
        .task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            settled = true
        }
    }

    private var disc: some View {
        ZStack {
            RoundedRectangle(cornerRadius: recording ? 24 : 38)
                .fill(recording ? Theme.recording : Theme.primary)
                .frame(width: 76, height: 76)
            if recording {
                RoundedRectangle(cornerRadius: 4).fill(.white).frame(width: 22, height: 22)
            } else {
                Lucide.mic.image.resizable().scaledToFit().frame(width: 32, height: 32)
                    .foregroundStyle(Theme.onPrimary)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: recording)
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, at date: Date) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let linear = reduceMotion ? 1 : min(max((date.timeIntervalSince(arrived) - 0.15) / 0.7, 0), 1)
        let arrival = 1 - pow(1 - linear, 3)
        let breath = recording ? level : 0
        let radius = CGFloat((46 + 6 * breath) * (0.6 + 0.4 * arrival))
        let ring = Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius))
        let ringColor = recording ? Theme.recording.opacity(0.18 + 0.3 * breath) : Theme.outlineVariant
        context.stroke(ring, with: .color(ringColor), lineWidth: 1.5)
        let turn = recording && !reduceMotion
            ? date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6) * 60 : 0
        let nodes: [(NodeShape, Color, Double)] = [
            (.hexagon, GraphColors.evidence, -150),
            (.roundedSquare, GraphColors.claim, -30),
            (.circle, GraphColors.entity, 90),
        ]
        for (shape, color, degrees) in nodes {
            let a = (degrees * arrival + turn) * .pi / 180
            let p = CGPoint(x: c.x + radius * CGFloat(cos(a)), y: c.y + radius * CGFloat(sin(a)))
            let halo = CGRect(x: p.x - 7.5, y: p.y - 7.5, width: 15, height: 15)
            context.fill(Path(ellipseIn: halo), with: .color(Theme.dock))
            context.fill(nodePath(shape, center: p, radius: 5.5), with: .color(color.opacity(arrival)))
        }
    }
}

/// The last few seconds of microphone level, newest on the right.
private struct LevelBars: View {
    var history: [Double]

    var body: some View {
        Canvas { context, size in
            let bars = 48
            let gap: CGFloat = 2
            let width = max((size.width - gap * CGFloat(bars - 1)) / CGFloat(bars), 1)
            let offset = bars - history.count
            for i in 0..<bars {
                let value = i >= offset ? history[i - offset] : 0
                let height = max(size.height * CGFloat(0.08 + 0.92 * value), 2)
                let x = CGFloat(i) * (width + gap) + width / 2
                var line = Path()
                line.move(to: CGPoint(x: x, y: size.height / 2 - height / 2))
                line.addLine(to: CGPoint(x: x, y: size.height / 2 + height / 2))
                context.stroke(
                    line, with: .color(Theme.recording.opacity(i < offset ? 0.25 : 1)),
                    style: StrokeStyle(lineWidth: width, lineCap: .round)
                )
            }
        }
        .accessibilityHidden(true)
    }
}
