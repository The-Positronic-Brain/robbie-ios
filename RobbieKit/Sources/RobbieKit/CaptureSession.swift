import Foundation
import Observation

public enum CapturePhase: Sendable { case idle, starting, recording, closing }

/// `startedAtMs` is on the session's monotonic clock, 0 until the microphone is open.
public struct CaptureState: Sendable, Equatable {
    public var phase: CapturePhase = .idle
    public var spaceId: String?
    public var startedAtMs: Int64 = 0
    /// The mission this take is for, when it was started from one.
    public var missionId: String?

    public init(phase: CapturePhase = .idle, spaceId: String? = nil, startedAtMs: Int64 = 0, missionId: String? = nil) {
        self.phase = phase
        self.spaceId = spaceId
        self.startedAtMs = startedAtMs
        self.missionId = missionId
    }
}

/// The recorder itself, supplied by the app.
@MainActor
public protocol Microphone: AnyObject {
    /// False when it could not start.
    func start(writingTo file: URL) -> Bool
    /// False when the file it leaves is not usable.
    func stop() async -> Bool
}

/**
 The order of events around one microphone, and what a tap means while they happen. The owner is
 on disk before the microphone opens. Closing goes: "stopping" marker, recorder stop, sidecar,
 row, event.
 */
@MainActor
@Observable
public final class CaptureSession {

    private final class Take {
        let file: URL
        let target: CaptureTarget
        let mediaType: String
        let startedAtEpochMs: Int64
        var microphone: (any Microphone)?
        var onIdle: (() -> Void)?
        var began = false
        var stopping = false

        init(file: URL, target: CaptureTarget, mediaType: String, startedAtEpochMs: Int64) {
            self.file = file
            self.target = target
            self.mediaType = mediaType
            self.startedAtEpochMs = startedAtEpochMs
        }
    }

    public private(set) var state = CaptureState()
    public var phase: CapturePhase { state.phase }
    /// Moves when a finished take could not be queued; its audio and sidecar stay for recovery.
    public private(set) var unsaved = 0

    /// The id of the last recording queued, until another one starts.
    public private(set) var filed: String?

    @ObservationIgnored private var take: Take?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let recordings: FinishedRecordings
    @ObservationIgnored private let elapsed: () -> Int64
    @ObservationIgnored private let onFiled: () -> Void

    /// `elapsed` is monotonic milliseconds, for the duration.
    public init(
        recordings: FinishedRecordings,
        elapsed: @escaping () -> Int64 = { Int64(ProcessInfo.processInfo.systemUptime * 1000) },
        onFiled: @escaping () -> Void
    ) {
        self.recordings = recordings
        self.elapsed = elapsed
        self.onFiled = onFiled
    }

    /// The one decision behind every record control: start when idle, stop when starting or
    /// recording, nothing while the last file is closing. `start` is expected to call `request`.
    public func tap(title: String? = nil, diarize: Bool = false, start: () -> Void) {
        switch phase {
        case .idle: start()
        case .starting, .recording:
            describe(title: title, diarize: diarize)
            stop()
        case .closing: break
        }
    }

    /// Claims the microphone at once, so that the next tap already sees it taken. False unless
    /// idle. `begin` follows as soon as the app may record.
    @discardableResult
    public func request(file: URL, to target: CaptureTarget, mediaType: String = "audio/mp4", startedAtEpochMs: Int64) -> Bool {
        if take != nil { return false }
        take = Take(file: file, target: target, mediaType: mediaType, startedAtEpochMs: startedAtEpochMs)
        recordings.open(file)
        filed = nil
        state = CaptureState(phase: .starting, spaceId: target.spaceId, missionId: target.missionId)
        return true
    }

    /// False when nothing was waiting to begin. `onIdle` runs when the take is over.
    @discardableResult
    public func begin(_ microphone: any Microphone, onIdle: @escaping () -> Void = {}) -> Bool {
        guard let next = take, !next.began else { return false }
        next.began = true
        next.microphone = microphone
        next.onIdle = onIdle
        let recordings = recordings
        let file = next.file, target = next.target, mediaType = next.mediaType, at = next.startedAtEpochMs
        work = Task { @MainActor in
            var owned = false
            if !next.stopping {
                owned = await Task.detached {
                    (try? recordings.begin(file, to: target, mediaType: mediaType, startedAtEpochMs: at)) != nil
                }.value
            }
            if owned, !next.stopping, microphone.start(writingTo: file) {
                self.state = CaptureState(
                    phase: .recording, spaceId: target.spaceId, startedAtMs: self.elapsed(), missionId: target.missionId
                )
            } else {
                await Task.detached { recordings.abandon(file) }.value
                self.done()
            }
        }
        return true
    }

    /// The claim could not be followed by a `begin`.
    public func cancel() {
        if let take, !take.began { done() }
    }

    public func describe(title: String?, diarize: Bool) {
        if let take, !take.stopping { recordings.describe(take.file, title: title, diarize: diarize) }
    }

    public func stop() {
        guard let current = take, !current.stopping else { return }
        current.stopping = true
        let open = state
        state = CaptureState(phase: .closing)
        // Still starting: `begin` sees this and gives up.
        if open.phase == .recording { close(current, durationMs: elapsed() - open.startedAtMs) }
    }

    /// Returns once whatever the last call set going has finished.
    public func settle() async {
        while let task = work {
            work = nil
            await task.value
        }
    }

    private func close(_ closing: Take, durationMs: Int64) {
        let recordings = recordings
        let file = closing.file
        work = Task { @MainActor in
            // A failed marker must not leave the microphone open.
            await Task.detached { try? recordings.stopping(file) }.value
            let usable = await closing.microphone?.stop() ?? false
            // A failure here leaves the sidecar for recovery.
            let filed = await Task.detached { () -> Bool? in
                let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber
                guard usable, (size?.int64Value ?? 0) > 0 else {
                    recordings.abandon(file)
                    return false
                }
                do {
                    try recordings.finish(file, durationMs: durationMs)
                    return try await recordings.file(file)
                } catch {
                    return nil
                }
            }.value
            // Counted before `onIdle`, which is where the app looks.
            if filed == nil { self.unsaved += 1 }
            self.done()
            if filed == true {
                self.filed = file.deletingPathExtension().lastPathComponent
                self.onFiled()
            }
        }
    }

    private func done() {
        let finished = take
        take = nil
        state = CaptureState()
        finished?.onIdle?()
    }
}
