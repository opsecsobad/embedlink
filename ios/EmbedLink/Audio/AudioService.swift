import AVFoundation
import MediaPlayer
import UIKit
import Observation
import EmbedLinkCore

/// Keep-alive loop, alarm, and microphone for the visualizer.
///
/// - Keep-alive: `.playback` + `.mixWithOthers`, looping silence → the app keeps running in the
///   background (UIBackgroundModes: audio), doesn't show in Now Playing and doesn't stop Spotify.
/// - Alarm: `.playback` without mixing (ignores the silent switch), loud generated tone; "voice" adds speech.
/// - Mic: `.playAndRecord` + input tap; samples hop to the main actor.
@MainActor
final class AudioService {
    private let session = AVAudioSession.sharedInstance()
    private var silentPlayer: AVAudioPlayer?
    private var alarmPlayer: AVAudioPlayer?
    private let volume = VolumeBooster()
    private let speech = AVSpeechSynthesizer()
    private var speechTimer: Timer?
    private var engine: AVAudioEngine?
    private var keepAliveOn = false
    private var alarmOn = false
    private var micOn = false

    // MARK: keep-alive

    func setKeepAlive(_ on: Bool) {
        keepAliveOn = on
        if on {
            if silentPlayer == nil {
                silentPlayer = try? AVAudioPlayer(data: ToneSynth.silence(seconds: 2))
                silentPlayer?.numberOfLoops = -1
                silentPlayer?.volume = 0
            }
            applySession()
            silentPlayer?.play()
        } else {
            silentPlayer?.stop()
            applySession()
        }
    }

    // MARK: alarm

    func startAlarm(_ sound: AlarmSound, custom: URL?) {
        alarmOn = true
        applySession()
        volume.boost()
        if let custom, let p = try? AVAudioPlayer(contentsOf: custom) {
            alarmPlayer = p
        } else {
            alarmPlayer = try? AVAudioPlayer(data: sound == .horn ? ToneSynth.horn() : ToneSynth.siren())
        }
        alarmPlayer?.numberOfLoops = -1
        alarmPlayer?.volume = custom == nil && sound == .voice ? 0.45 : 1
        alarmPlayer?.play()
        speechTimer?.invalidate()
        if custom == nil && sound == .voice {
            say("Put me down!")
            speechTimer = Timer.scheduledTimer(withTimeInterval: 1.9, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.say(["Put me down!", "Help! I am being kidnapped!", "Give me back!"].randomElement()!)
                }
            }
        }
    }

    func stopAlarm() {
        alarmOn = false
        speechTimer?.invalidate()
        speechTimer = nil
        speech.stopSpeaking(at: .immediate)
        alarmPlayer?.stop()
        alarmPlayer = nil
        volume.restore()
        applySession()
        if keepAliveOn { silentPlayer?.play() }
    }

    private func say(_ text: String) {
        let u = AVSpeechUtterance(string: text)
        u.volume = 1
        u.rate = 0.52
        u.pitchMultiplier = 1.3
        speech.speak(u)
    }

    // MARK: microphone

    func startMicrophone(_ onSamples: @escaping @MainActor ([Float], Double) -> Void) -> Bool {
        guard session.recordPermission != .denied else { return false }
        if session.recordPermission == .undetermined {
            session.requestRecordPermission { _ in }
            return false
        }
        micOn = true
        applySession()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            micOn = false
            applySession()
            return false
        }
        let rate = format.sampleRate
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let ch = buffer.floatChannelData?[0] else { return }
            let samples = Array(UnsafeBufferPointer(start: ch, count: Int(buffer.frameLength)))
            Task { @MainActor in onSamples(samples, rate) }
        }
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            micOn = false
            applySession()
            return false
        }
        self.engine = engine
        return true
    }

    func stopMicrophone() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        micOn = false
        applySession()
        if keepAliveOn { silentPlayer?.play() }
    }

    // MARK: session

    private func applySession() {
        do {
            if micOn {
                try session.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            } else if alarmOn {
                try session.setCategory(.playback, mode: .default, options: [.duckOthers])
            } else {
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            }
            try session.setActive(keepAliveOn || alarmOn || micOn, options: .notifyOthersOnDeactivation)
        } catch {
            // Session errors are non-fatal (e.g. another app holds the mic).
        }
    }
}

/// System output volume for the Knob page (read-only, via KVO).
@MainActor
@Observable
final class SystemVolume {
    var level: Float = AVAudioSession.sharedInstance().outputVolume
    @ObservationIgnored private var observation: NSKeyValueObservation?

    func start() {
        let s = AVAudioSession.sharedInstance()
        try? s.setActive(true, options: [])
        level = s.outputVolume
        observation = s.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            let v = change.newValue ?? 0
            Task { @MainActor in self?.level = v }
        }
    }

    func stop() {
        observation?.invalidate()
        observation = nil
    }
}

/// Sets the system volume (there is no public API): a hidden `MPVolumeView`'s slider.
/// It sits off-screen in the key window, which also hides the volume HUD.
@MainActor
final class VolumeBooster {
    private let view = MPVolumeView(frame: CGRect(x: -3000, y: -3000, width: 40, height: 40))
    private var saved: Float?

    func boost() {
        attach()
        if saved == nil { saved = AVAudioSession.sharedInstance().outputVolume }
        set(1)
    }

    func restore() {
        guard let s = saved else { return }
        saved = nil
        set(s)
    }

    private func attach() {
        guard view.superview == nil else { return }
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first(where: \.isKeyWindow) ?? ($0 as? UIWindowScene)?.windows.first }
            .first
        window?.addSubview(view)
    }

    private func set(_ v: Float) {
        // The slider exists only after the view has been laid out.
        for delay in [0.05, 0.4] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [view] in
                guard let slider = view.subviews.compactMap({ $0 as? UISlider }).first else { return }
                slider.value = v
                slider.sendActions(for: .valueChanged)
            }
        }
    }
}
