import AVFoundation
import RobbieKit
import SwiftUI
import UIKit

private let pointHint = "Point the camera at the QR code on your computer screen."

/**
 The camera, looking for the web app's pairing code and nothing else. Frames are read on the
 phone and dropped; nothing is saved or sent.
 */
struct QrScanner: View {
    var onFound: (PairingQr) -> Void
    var onClose: () -> Void
    @State var hint: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraView(onText: read, onFailure: {
                hint = "The camera could not be opened. Go back and type the code instead."
            })
            .ignoresSafeArea()
            RoundedRectangle(cornerRadius: 16)
                .stroke(.white, lineWidth: 3)
                .frame(width: 260, height: 260)
                .accessibilityHidden(true)
            VStack(spacing: 12) {
                Spacer()
                Text(hint ?? pointHint)
                    .font(RobbieFont.bodyLarge)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(12)
                    .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
                Button("Type the code instead", action: onClose)
                    .buttonStyle(FilledButtonStyle(minHeight: 56))
            }
            .padding(16)
        }
        .onChange(of: hint) { _, words in
            if let words { UIAccessibility.post(notification: .announcement, argument: words) }
        }
    }

    /// True once a code was taken, so that the camera stops reading.
    private func read(_ text: String) -> Bool {
        switch parsePairingQr(text) {
        case .valid(let qr):
            onFound(qr)
            return true
        case .newerVersion:
            hint = "This code needs a newer version of this app. Update it, or type the code instead."
        case .notRobbie:
            hint = "That is not a Robbie pairing code. Open \"Pair a device\" on your computer."
        }
        return false
    }
}

private struct CameraView: UIViewControllerRepresentable {
    var onText: (String) -> Bool
    var onFailure: () -> Void

    func makeUIViewController(context: Context) -> CameraController {
        CameraController(onText: onText, onFailure: onFailure)
    }

    func updateUIViewController(_ controller: CameraController, context: Context) {}
}

private final class CameraController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let onText: (String) -> Bool
    private let onFailure: () -> Void
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "org.positronicbrain.robbie.camera")
    private var preview: AVCaptureVideoPreviewLayer?
    private var done = false

    init(onText: @escaping (String) -> Bool, onFailure: @escaping () -> Void) {
        self.onText = onText
        self.onFailure = onFailure
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("Not used from a storyboard.") }

    override func viewDidLoad() {
        super.viewDidLoad()
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            onFailure()
            return
        }
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            onFailure()
            return
        }
        session.addInput(input)
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
        guard output.availableMetadataObjectTypes.contains(.qr) else {
            onFailure()
            return
        }
        output.metadataObjectTypes = [.qr]
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(layer)
        preview = layer
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let session = session
        queue.async { if !session.isRunning { session.startRunning() } }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let session = session
        queue.async { if session.isRunning { session.stopRunning() } }
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        let text = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue
        guard let text else { return }
        MainActor.assumeIsolated {
            if !done { done = onText(text) }
        }
    }
}
