import AVFoundation
import RobbieKit

/**
 The microphone: AAC in an MP4 container, 16 kHz mono at 24 kbps. iOS cannot write Ogg, and
 16 kHz is what the server's model resamples to anyway.
 */
@MainActor
final class Recorder: Microphone {

    private var recorder: AVAudioRecorder?

    func start(writingTo file: URL) -> Bool {
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16_000.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 24_000,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]
        do {
            let session = AVAudioSession.sharedInstance()
            // The same option under the name the Xcode 26 SDK gives it.
            #if compiler(>=6.2)
            let bluetooth: AVAudioSession.CategoryOptions = .allowBluetoothHFP
            #else
            let bluetooth: AVAudioSession.CategoryOptions = .allowBluetooth
            #endif
            try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, bluetooth])
            try session.setActive(true)
            let recorder = try AVAudioRecorder(url: file, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.record() else { return false }
            // Readable after the first unlock, so it can be sent while the phone is locked.
            try? FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: file.path
            )
            self.recorder = recorder
            return true
        } catch {
            return false
        }
    }

    /// False when nothing was recorded, so that an empty note is never filed.
    func stop() async -> Bool {
        guard let recorder else { return false }
        let recorded = recorder.currentTime
        let url = recorder.url
        recorder.stop()
        self.recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        // After an interruption the clock may read zero although the audio is there.
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber
        return recorded > 0.1 || (size?.int64Value ?? 0) > 4096
    }

    var isRecording: Bool { recorder?.isRecording ?? false }

    /// 0 to 1. The square root keeps a quiet voice visible.
    var level: Double {
        guard let recorder else { return 0 }
        recorder.updateMeters()
        let linear = pow(10, Double(recorder.peakPower(forChannel: 0)) / 20)
        return min(max(linear.squareRoot(), 0), 1)
    }
}
