import RobbieKit
import SwiftUI

/// The interruption budget, and this phone's own credential (§5.1, §7.5).
struct SettingsScreen: View {
    @Environment(AppServices.self) var services
    @Environment(RobbieModel.self) var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if !services.notificationsAllowed { NotificationCard() }
                SectionLabel(text: "When Robbie may interrupt you").padding(.top, 16)
                AttentionSettings()
                RereadSettings()
                Divider().padding(.vertical, 8)
                PhoneSettings()
                DeviceList()
                Text("Robbie — The Positronic Brain")
                    .font(RobbieFont.labelSmall)
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .padding(.vertical, 24)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.background)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .robbieSnackbar()
        .task {
            model.loadPreferences()
            model.loadDevices()
            model.loadRereadSupport()
            await services.refreshNotificationPermission()
        }
    }
}

private struct NotificationCard: View {
    @Environment(AppServices.self) var services

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("This phone is not allowed to notify you").font(RobbieFont.titleSmall)
            Text("Transcripts and failed recordings will still arrive in the inbox, but nothing will reach you until you look.")
                .font(RobbieFont.bodyMedium)
            Button("Allow notifications") { Task { await services.requestNotificationPermission() } }
                .buttonStyle(OutlinedButtonStyle())
        }
        .padding(16)
        .background(Theme.surfaceVariant, in: RoundedRectangle(cornerRadius: 12))
        .padding(.top, 12)
    }
}

private struct SettingToggle: View {
    var title: String
    var detail: String
    var isOn: Binding<Bool>

    var body: some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(RobbieFont.titleSmall)
                Text(detail).font(RobbieFont.bodySmall).foregroundStyle(Theme.onSurfaceVariant)
            }
        }
        .padding(.vertical, 8)
    }
}

private struct Chip: View {
    var label: String
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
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
}

private struct AttentionSettings: View {
    @Environment(RobbieModel.self) var model

    private var current: AttentionPreferences {
        model.preferences ?? AttentionPreferences(timeZone: TimeZone.current.identifier)
    }

    private func save(_ change: (inout AttentionPreferences) -> Void) {
        var next = current
        change(&next)
        if next != current { model.savePreferences(next) }
    }

    var body: some View {
        quietToggle
        quietDetails
        limit
        priority
    }

    private var quietToggle: some View {
        let now = current
        let detail: String
        if let from = now.quietFrom, let to = now.quietTo {
            detail = "Held from \(from) to \(to), \(now.timeZone) time"
        } else {
            detail = "Off — anything worth saying reaches you at any hour"
        }
        let on = Binding(
            get: { current.quietFrom != nil },
            set: { value in
                save {
                    $0.quietFrom = value ? "23:00" : nil
                    $0.quietTo = value ? "07:00" : nil
                    // "Not at night" is about the person's night, and only the phone knows it.
                    if value { $0.timeZone = TimeZone.current.identifier }
                }
            }
        )
        return SettingToggle(title: "Quiet hours", detail: detail, isOn: on)
    }

    @ViewBuilder private var quietDetails: some View {
        if let from = current.quietFrom, let to = current.quietTo {
            HourPicker(label: "From", value: from) { hour in save { $0.quietFrom = hour } }
            HourPicker(label: "Until", value: to) { hour in save { $0.quietTo = hour } }
            SettingToggle(
                title: "Let urgent through anyway",
                detail: "Almost nothing is marked urgent. Turning this off makes quiet hours absolute.",
                isOn: Binding(
                    get: { current.urgentOverridesQuiet },
                    set: { value in save { $0.urgentOverridesQuiet = value } }
                )
            )
        }
    }

    private var limit: some View {
        let most = current.maxInterruptionsPerHour
        return VStack(alignment: .leading, spacing: 6) {
            Text(most == 0 ? "Never interrupt — everything goes to the inbox" : "At most \(most) an hour")
                .font(RobbieFont.titleSmall)
            Text("Beyond this, notifications still arrive in the inbox — they just stop reaching you out loud.")
                .font(RobbieFont.bodySmall)
                .foregroundStyle(Theme.onSurfaceVariant)
            HStack(spacing: 8) {
                ForEach([0, 2, 4, 8], id: \.self) { value in
                    Chip(label: value == 0 ? "Never" : "\(value)", selected: most == value) {
                        save { $0.maxInterruptionsPerHour = value }
                    }
                }
            }
        }
        .padding(.vertical, 8)
    }

    private var priority: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Interrupt me about").font(RobbieFont.titleSmall)
            Text("Anything below this is filed quietly.")
                .font(RobbieFont.bodySmall)
                .foregroundStyle(Theme.onSurfaceVariant)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { priorities }
                VStack(alignment: .leading, spacing: 8) { priorities }
            }
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder private var priorities: some View {
        ForEach(["low", "normal", "high"], id: \.self) { value in
            let label = value == "low" ? "Everything" : value == "normal" ? "Ordinary and up" : "Only problems"
            Chip(label: label, selected: current.minPriority == value) { save { $0.minPriority = value } }
        }
    }
}

/// Whole hours only: a time picker invites 22:47, a precision nobody means.
private struct HourPicker: View {
    var label: String
    var value: String
    var onChange: (String) -> Void
    /// Sent when the finger lifts, so a drag is one request.
    @State var dragged: Double?

    private var hour: Double {
        dragged ?? Double(value.split(separator: ":").first.flatMap { Int($0) } ?? 0)
    }

    private var words: String { String(format: "%02d:00", Int(hour)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(label) \(words)").font(RobbieFont.bodyMedium)
            Slider(
                value: Binding(get: { hour }, set: { dragged = $0 }), in: 0...23, step: 1,
                onEditingChanged: { editing in if !editing { commit() } }
            )
            .accessibilityLabel(label)
            .accessibilityValue(words)
        }
        .padding(.vertical, 4)
        // VoiceOver moves a slider without ever "editing" it.
        .task(id: dragged) {
            guard dragged != nil else { return }
            do { try await Task.sleep(nanoseconds: 800_000_000) } catch { return }
            commit()
        }
    }

    private func commit() {
        guard dragged != nil else { return }
        let next = words
        dragged = nil
        if next != value { onChange(next) }
    }
}

private struct RereadSettings: View {
    @Environment(RobbieModel.self) var model

    var body: some View {
        let writable = model.spaces.writable()
        if model.reread.supported && !writable.isEmpty {
            SectionLabel(text: "Corrected notes").padding(.top, 16)
            Text("Checks the proposals made from notes you have corrected, and reads those notes again. It may take a while.")
                .font(RobbieFont.bodyMedium)
                .foregroundStyle(Theme.onSurfaceVariant)
            ForEach(writable, id: \.id) { space in button(space, several: writable.count > 1) }
        }
    }

    @ViewBuilder private func button(_ space: Space, several: Bool) -> some View {
        let words = model.reread.running == space.id
            ? "Working. This may take a while."
            : "Refresh proposals from corrected notes" + (several ? " in \(space.label)" : "")
        Button(words) { model.rereadCorrected(space.id) }
            .buttonStyle(OutlinedButtonStyle())
            .disabled(model.reread.running != nil)
        if model.reread.reportFor == space.id, let report = model.reread.report {
            Text(report).font(RobbieFont.bodySmall)
        }
    }
}

private struct PhoneSettings: View {
    @Environment(AppServices.self) var services
    @Environment(RobbieModel.self) var model
    @State var confirming = false

    private var warning: String {
        "This phone's key is deleted, it stops being signed in, and what it remembers is erased."
            + unpairWarnings(model.unsentItems, recording: services.recording.recording)
    }

    var body: some View {
        SectionLabel(text: "This phone").padding(.top, 8)
        if let address = model.core.session?.baseUrl {
            Text(address).font(RobbieFont.bodyMedium).textSelection(.enabled)
            Text("Signed in with this phone's own key. The key is in the hardware keystore and has never left it.")
                .font(RobbieFont.bodySmall)
                .foregroundStyle(Theme.onSurfaceVariant)
        }
        Button("Unpair this phone") { confirming = true }
            .buttonStyle(OutlinedButtonStyle())
            .padding(.vertical, 8)
            .alert("Unpair this phone?", isPresented: $confirming) {
                Button("Unpair", role: .destructive) { services.unpair() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(warning)
            }
    }
}

private struct DeviceList: View {
    @Environment(RobbieModel.self) var model
    @State var revoking: DeviceSummary?

    var body: some View {
        if !model.devices.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionLabel(text: "Your devices").padding(.top, 8)
                ForEach(model.devices, id: \.id) { device in row(device) }
            }
            .alert(
                    "Revoke \(revoking?.name ?? "")?", isPresented: shown, presenting: revoking
                ) { device in
                    Button("Revoke", role: .destructive) { model.revokeDevice(device.id) }
                    Button("Cancel", role: .cancel) {}
                } message: { _ in
                    Text("It stops being able to connect within the hour, and cannot sign in again without a new pairing code.")
            }
        }
    }

    private var shown: Binding<Bool> {
        Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } })
    }

    private func status(_ device: DeviceSummary) -> String {
        if device.revokedAt != nil { return "Revoked" }
        if let seen = device.lastSeenAt { return "Last seen \(relativeLabel(seen))" }
        return device.platform
    }

    private func row(_ device: DeviceSummary) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name + (device.current ? " · this phone" : ""))
                    .font(RobbieFont.bodyMedium.weight(device.current ? .semibold : .regular))
                Text(status(device))
                    .font(RobbieFont.labelSmall)
                    .foregroundStyle(Theme.onSurfaceVariant)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Revoking this phone is what Unpair is for.
            if !device.current && device.revokedAt == null {
                Button("Revoke") { revoking = device }.frame(minHeight: 44)
            }
        }
        .padding(.vertical, 8)
    }
}
