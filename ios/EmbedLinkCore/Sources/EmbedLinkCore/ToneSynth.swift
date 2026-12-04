import Foundation

/// Builds small 16-bit mono PCM WAV files in memory, so the app needs no bundled sounds:
/// `AVAudioPlayer(data:)` plays them directly (looping with `numberOfLoops = -1`).
public enum ToneSynth {
    public static let sampleRate = 22_050

    /// Silence for the background keep-alive loop.
    public static func silence(seconds: Double = 1) -> Data {
        wav(samples: [Int16](repeating: 0, count: Int(Double(sampleRate) * seconds)))
    }

    /// Siren: sawtooth sweeping 900 Hz ± 380 Hz at 1.3 Hz. Loops seamlessly (whole LFO periods).
    public static func siren(periods: Int = 2) -> Data {
        let seconds = Double(periods) / 1.3
        return synth(seconds: seconds) { t, phase in
            let f = 900 + 380 * sin(2 * .pi * 1.3 * t)
            phase += f / Double(sampleRate)
            let saw = 2 * (phase - floor(phase)) - 1
            return saw * 0.9
        }
    }

    /// Air horn: 440 Hz square (plus a fifth), pulsing with a 3 Hz LFO.
    public static func horn(periods: Int = 3) -> Data {
        let seconds = Double(periods) / 3
        return synth(seconds: seconds) { t, phase in
            phase += 440 / Double(sampleRate)
            let p = phase - floor(phase)
            let sq = p < 0.5 ? 1.0 : -1.0
            let fifth = sin(2 * .pi * 660 * t) > 0 ? 0.5 : -0.5
            let gate = 0.55 + 0.45 * sin(2 * .pi * 3 * t)
            return (sq * 0.6 + fifth * 0.4) * gate
        }
    }

    /// Generic sine beep (finder ticks, tests).
    public static func beep(hz: Double, seconds: Double, volume: Double = 0.8) -> Data {
        synth(seconds: seconds) { t, _ in sin(2 * .pi * hz * t) * volume }
    }

    // MARK: -

    static func synth(seconds: Double, _ sample: (Double, inout Double) -> Double) -> Data {
        let n = Int(Double(sampleRate) * seconds)
        var phase = 0.0
        var out = [Int16](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / Double(sampleRate)
            let v = max(-1, min(1, sample(t, &phase)))
            out[i] = Int16(v * 32_000)
        }
        return wav(samples: out)
    }

    public static func wav(samples: [Int16]) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let dataBytes = UInt32(samples.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataBytes)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        d.reserveCapacity(d.count + samples.count * 2)
        for s in samples { u16(UInt16(bitPattern: s)) }
        return d
    }
}
