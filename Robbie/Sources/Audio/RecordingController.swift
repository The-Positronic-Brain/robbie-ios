import AVFoundation
import Foundation
import Observation
import RobbieKit

/**
 What a press of any record control does, and what the screen shows while it records (Android
 `RecordingService`). The `audio` background mode keeps it going with the screen locked.
 */
@MainActor
@Observable
final class RecordingController {

    /// Typed and chosen on the home screen; kept however the recording ends, then cleared.
    var title = "" { didSet { describe() } }
    var diarize = false { didSet { describe() } }
    private(set) var elapsedMs: Int64 = 0
    private(set) var level: Double = 0
    /// The last few seconds of level, newest last.
    private(set) var history: [Double] = []
    /// The microphone was refused: say so, with the way to Settings.
    var refused = false
    /// Why a recording ended or did not start, when the person did not ask for it.
    var notice: String?

    @ObservationIgnored private let model: RobbieModel
    @ObservationIgnored private var microphone: Recorder?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(model: RobbieModel) {
        self.model = model
        observe()
    }

    /// Starting counts: the button already shows Stop, which is what a tap then does.
    var recording: Bool {
        model.capture.phase == .starting || model.capture.phase == .recording
    }

    /// The home screen's button. The title and the voices choice go with the stop.
    func toggle() {
        let stopping = recording
        model.capture.tap(title: title, diarize: diarize) { start(nil) }
        if stopping {
            title = ""
            diarize = false
        }
    }

    /// A mission screen's button.
    func toggle(missionId: String, spaceId: String) {
        if recording {
            model.capture.stop()
        } else {
            model.capture.tap(title: "", diarize: false) { start((id: missionId, spaceId: spaceId)) }
        }
    }

    func stop() { model.capture.stop() }

    func reset() {
        title = ""
        diarize = false
        refused = false
        notice = nil
    }

    private func describe() {
        // Cleared fields after a stop must not overwrite what the stop recorded.
        if recording { model.capture.describe(title: title, diarize: diarize) }
    }

    private func start(_ mission: (id: String, spaceId: String)?) {
        guard model.requestCapture(mission: mission) != nil else { return }
        notice = nil
        // Chosen before the tap.
        describe()
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            begin()
        case .undetermined:
            Task {
                if await AVAudioApplication.requestRecordPermission() {
                    begin()
                } else {
                    model.capture.cancel()
                    refused = true
                }
            }
        default:
            model.capture.cancel()
            refused = true
        }
    }

    private func begin() {
        let mic = Recorder()
        microphone = mic
        let unsaved = model.capture.unsaved
        history = []
        elapsedMs = 0
        model.capture.begin(mic) { [weak self] in
            self?.ended()
            self?.reportUnsaved(since: unsaved)
        }
        ticker?.cancel()
        ticker = Task { [weak self] in
            var reached = false
            while !Task.isCancelled {
                guard let self else { return }
                let state = self.model.capture.state
                if state.phase == .recording {
                    reached = true
                    self.tick(state.startedAtMs)
                } else if state.phase == .idle {
                    if !reached { self.notice = "The microphone could not be started." }
                    return
                }
                do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
            }
        }
    }

    private func tick(_ startedAtMs: Int64) {
        elapsedMs = Int64(ProcessInfo.processInfo.systemUptime * 1000) - startedAtMs
        level = microphone?.level ?? 0
        history.append(level)
        if history.count > 48 { history.removeFirst(history.count - 48) }
    }

    private func ended() {
        title = ""
        diarize = false
        microphone = nil
        elapsedMs = 0
        level = 0
        history = []
    }

    private func reportUnsaved(since before: Int) {
        if model.capture.unsaved > before {
            notice = "The recording could not be queued on this phone. The audio is kept, and Robbie tries again the next time it opens."
        }
    }

    /// The system took the microphone: keep what was said and say the recording ended.
    private func cutShort(_ why: String) {
        guard recording else { return }
        model.capture.stop()
        ticker?.cancel()
        notice = why
    }

    #if DEBUG
    /// The recording panel as it looks, with no microphone, for screenshots.
    func demo() {
        guard model.requestCapture() != nil else { return }
        model.capture.begin(SilentMicrophone())
        elapsedMs = 42_000
        history = (0..<48).map { Double(($0 * 7) % 11) / 14 }
    }
    #endif

    private func observe() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            guard let self else { return }
            MainActor.assumeIsolated {
                self.cutShort("Something else needed the microphone, so the recording stopped there.")
            }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            guard raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            guard let self else { return }
            MainActor.assumeIsolated { self.routeLost() }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            MainActor.assumeIsolated {
                self.cutShort("The audio system restarted, so the recording stopped there.")
            }
        })
    }

    /// Headphones gone: iOS usually carries on with the built-in microphone.
    private func routeLost() {
        guard model.capture.phase == .recording, microphone?.isRecording == false else { return }
        cutShort("The microphone was disconnected, so the recording stopped there.")
    }
}

#if DEBUG
private final class SilentMicrophone: Microphone {
    func start(writingTo file: URL) -> Bool { true }
    func stop() async -> Bool { false }
}
#endif
