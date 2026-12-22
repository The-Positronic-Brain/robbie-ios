import AVFoundation
import RobbieKit
import SwiftUI
import UIKit

/// Plain http is for a server on your own network, and only while developing.
private func cleartextAllowed(_ host: String) -> Bool {
    #if DEBUG
    return isLocalNetworkHost(host)
    #else
    return false
    #endif
}

enum CameraProblem { case refused, missing }

/**
 Pairing this phone with a Brain Server (§7.5): scan the QR code the web app shows, or type an
 address and a code. The phone makes its own key pair and sends only the public half.
 */
struct PairScreen: View {
    @Environment(RobbieModel.self) var model
    @State var server = ""
    @State var code = ""
    @State var name = UIDevice.current.name
    @State var scanning = false
    @State var cameraProblem: CameraProblem?
    @State var addressProblem: String?
    /// Held while the confirmation is up; in memory only.
    @State var confirming: PairingQr?
    @ScaledMetric(relativeTo: .largeTitle) var brandSize: CGFloat = 40

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                intro
                scanSection
                typedSection
            }
            .padding(24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.background)
        .fullScreenCover(isPresented: $scanning) {
            QrScanner(
                onFound: { found($0) },
                onClose: { scanning = false }
            )
        }
        .onChange(of: model.scannedPairing, initial: true) { _, qr in
            if let qr, !scanning { confirming = qr }
        }
        .alert(confirmTitle, isPresented: confirmShown, presenting: confirming) { qr in
            if refusal(qr) == nil {
                Button("Connect") { connect(qr) }
            }
            Button("Cancel", role: .cancel) { model.scannedPairing = nil }
        } message: { qr in
            Text(confirmMessage(qr))
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                BrandMark(size: 44)
                Text("Robbie")
                    .font(.system(size: brandSize, weight: .black))
                    .kerning(-1)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.top, 24)
            Text("Pair this phone with your Brain Server. Then say something: notes, what they support, the missions they belong to and who they name all live in one map.")
                .font(RobbieFont.bodyLarge)
                .foregroundStyle(Theme.onSurfaceVariant)
            KindsStrip()
        }
    }

    private var scanSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button(action: scan) {
                if model.loading {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Connecting…")
                    }
                } else {
                    Text("Scan QR code")
                }
            }
            .buttonStyle(FilledButtonStyle(minHeight: 64))
            .disabled(model.loading)
            Text("On your computer, open Robbie, then the account menu, then \"Pair a device\". Point this phone at the QR code it shows.")
                .font(RobbieFont.bodyMedium)
                .foregroundStyle(Theme.onBackground)
            cameraNotice
            if let problem = addressProblem ?? model.error {
                ErrorBanner(text: problem)
            }
        }
    }

    @ViewBuilder private var cameraNotice: some View {
        switch cameraProblem {
        case .refused:
            ErrorBanner(text: "Without the camera the code cannot be scanned. It is only used to read that code. You can allow it in Settings, or type the address and code below.")
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        case .missing:
            ErrorBanner(text: "This phone has no camera. Type the address and code below.")
        case nil:
            EmptyView()
        }
    }

    private var typedSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Or type it")
                .font(RobbieFont.titleSmall)
                .padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
            field("Server address") {
                // Verbatim: a literal title is read as Markdown, which turns the address into a link.
                TextField("Server address", text: $server, prompt: Text(verbatim: "https://robbie.example.org"))
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            field("Pairing code") {
                TextField("A1B2C-D3E4F-G5H6J-K7L8M", text: $code)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
            }
            field("Name this device") {
                TextField("Name this device", text: $name)
            }
            Text("So you can tell it apart when revoking a device later.")
                .font(RobbieFont.bodySmall)
                .foregroundStyle(Theme.onSurfaceVariant)
            Button("Pair this phone", action: pairTyped)
                .buttonStyle(OutlinedButtonStyle(minHeight: 56))
                .disabled(model.loading || blank(server) || blank(code))
            Text("A code works once and expires after a few minutes. This phone's key stays in its hardware keystore and never leaves it: only the public half is sent.")
                .font(RobbieFont.bodySmall)
                .foregroundStyle(Theme.onSurfaceVariant)
        }
    }

    private func field<Input: View>(_ label: String, @ViewBuilder input: () -> Input) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(RobbieFont.labelMedium)
                .foregroundStyle(Theme.onSurfaceVariant)
                .accessibilityHidden(true)
            input()
                .padding(.horizontal, 12)
                .frame(minHeight: 52)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.outline, lineWidth: 1))
                .accessibilityLabel(label)
        }
    }

    private func blank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func pairTyped() {
        let address = typedServerAddress(server)
        addressProblem = insecureServerProblem(address, cleartextAllowed: cleartextAllowed)
        if addressProblem == nil { model.pair(baseUrl: address, code: code, deviceName: name) }
    }

    /// The camera is asked for only when someone presses the button.
    private func scan() {
        guard AVCaptureDevice.default(for: .video) != nil else {
            cameraProblem = CameraProblem.missing
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraProblem = nil
            scanning = true
        case .notDetermined:
            Task {
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                scanning = granted
                cameraProblem = granted ? nil : .refused
            }
        default:
            cameraProblem = .refused
        }
    }

    private func found(_ qr: PairingQr) {
        addressProblem = nil
        model.scannedPairing = qr
        scanning = false
        // An alert cannot come up while the cover is still going down.
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            confirming = model.scannedPairing
        }
    }

    private var confirmShown: Binding<Bool> {
        Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } })
    }

    private func address(_ qr: PairingQr) -> String {
        guard let range = qr.server.range(of: "://") else { return qr.server }
        return String(qr.server[range.upperBound...])
    }

    private func refusal(_ qr: PairingQr) -> String? {
        insecureServerProblem(qr.server, cleartextAllowed: cleartextAllowed)
    }

    private var confirmTitle: String {
        guard let qr = confirming else { return "" }
        return refusal(qr) == nil ? "Connect to \(address(qr))?" : "Cannot connect to \(address(qr))"
    }

    /// Nothing has been sent yet: the address is read by the person first.
    private func confirmMessage(_ qr: PairingQr) -> String {
        let words: String
        if let refusal = refusal(qr) {
            words = refusal
        } else if !qr.isHttps {
            words = "Warning: this address does not use https. Others on the network can read what you send. Continue only on a network you trust."
        } else {
            words = "Continue only if this is your own Robbie server."
        }
        return "\(qr.server)\n\n\(words)"
    }

    private func connect(_ qr: PairingQr) {
        model.scannedPairing = nil
        model.pair(baseUrl: qr.server, code: qr.code, deviceName: name)
    }
}

/// The four kinds in a row, as a first look at the map's vocabulary. Decorative.
private struct KindsStrip: View {
    var body: some View {
        HStack(spacing: 10) {
            NodeGlyph(shape: .hexagon, color: GraphColors.evidence, icon: .mic, filled: true)
            NodeGlyph(shape: .roundedSquare, color: GraphColors.claim, icon: .quote, filled: true)
            NodeGlyph(shape: .diamond, color: GraphColors.mission, icon: .flag, filled: true)
            NodeGlyph(shape: .circle, color: GraphColors.entity, icon: .user, filled: true)
        }
        .accessibilityHidden(true)
    }
}
