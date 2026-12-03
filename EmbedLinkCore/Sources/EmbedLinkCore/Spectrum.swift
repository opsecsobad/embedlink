import Foundation

/// In-place iterative radix-2 FFT (pure Swift so it runs and is tested on Linux too;
/// 1024 points at 20 Hz is negligible CPU on an iPhone).
public enum FFT {
    /// Magnitudes of the first n/2 bins. `samples.count` must be a power of two.
    public static func magnitudes(_ samples: [Float]) -> [Float] {
        let n = samples.count
        precondition(n > 1 && n & (n - 1) == 0, "FFT size must be a power of two")
        var re = samples, im = [Float](repeating: 0, count: n)
        // Hann window
        for i in 0..<n {
            let w = 0.5 - 0.5 * cos(2 * Float.pi * Float(i) / Float(n - 1))
            re[i] *= w
        }
        // bit reversal
        var j = 0
        for i in 0..<n - 1 {
            if i < j { re.swapAt(i, j) }
            var m = n >> 1
            while m >= 1 && j & m != 0 {
                j ^= m
                m >>= 1
            }
            j |= m
        }
        var len = 2
        while len <= n {
            let ang = -2 * Float.pi / Float(len)
            let wr = cos(ang), wi = sin(ang)
            var i = 0
            while i < n {
                var cr: Float = 1, ci: Float = 0
                for k in 0..<len / 2 {
                    let a = i + k, b = a + len / 2
                    let tr = re[b] * cr - im[b] * ci
                    let ti = re[b] * ci + im[b] * cr
                    re[b] = re[a] - tr
                    im[b] = im[a] - ti
                    re[a] += tr
                    im[a] += ti
                    let ncr = cr * wr - ci * wi
                    ci = cr * wi + ci * wr
                    cr = ncr
                }
                i += len
            }
            len <<= 1
        }
        return (0..<n / 2).map { (re[$0] * re[$0] + im[$0] * im[$0]).squareRoot() }
    }
}

/// Microphone → 16 display bands, 8 LED levels (0-255) and beat flag for `viz.f` (§11).
public struct SpectrumAnalyzer: Sendable {
    public let size: Int
    public let sampleRate: Double
    public private(set) var bands = [Float](repeating: 0, count: 16)
    private var ring: [Float]
    private var write = 0
    private var filled = 0
    private var peak: Float = 1e-3
    private var bassAvg: Float = 0
    private var lastBeat: Double = -1
    private var clock: Double = 0

    public init(size: Int = 1024, sampleRate: Double = 44100) {
        self.size = size
        self.sampleRate = sampleRate
        ring = [Float](repeating: 0, count: size)
    }

    /// Feed raw mono samples (any count).
    public mutating func push(_ samples: [Float]) {
        for s in samples {
            ring[write] = s
            write = (write + 1) % size
        }
        filled = min(size, filled + samples.count)
        clock += Double(samples.count) / sampleRate
    }

    /// Log-spaced band edges 40 Hz … 12 kHz.
    func bandEdges(count: Int) -> [Int] {
        let lo = 40.0, hi = min(12000.0, sampleRate / 2 - 1)
        let binHz = sampleRate / Double(size)
        return (0...count).map { i in
            let f = lo * pow(hi / lo, Double(i) / Double(count))
            return max(1, min(size / 2 - 1, Int((f / binHz).rounded())))
        }
    }

    public struct Frame: Equatable, Sendable {
        public var bands: [Float]  // 16, 0…1
        public var leds: [UInt8]  // 8, 0…255
        public var beat: Bool
    }

    /// Computes a frame from the latest `size` samples.
    public mutating func analyze() -> Frame {
        guard filled > 0 else { return Frame(bands: bands, leds: [UInt8](repeating: 0, count: 8), beat: false) }
        var ordered = [Float](repeating: 0, count: size)
        for i in 0..<size { ordered[i] = ring[(write + i) % size] }
        let mags = FFT.magnitudes(ordered)
        let edges = bandEdges(count: 16)
        var raw = [Float](repeating: 0, count: 16)
        for b in 0..<16 {
            let a = edges[b], z = max(edges[b + 1], a + 1)
            var s: Float = 0
            for k in a..<z { s = max(s, mags[k]) }
            raw[b] = s
        }
        // auto gain: fast attack, slow release
        let m = raw.max() ?? 0
        peak = max(m, peak * 0.995, 1e-3)
        for b in 0..<16 {
            let v = min(1, raw[b] / peak)
            // smooth like the emulator (35% toward target)
            bands[b] += (v - bands[b]) * 0.5
        }
        // beat: bass energy jump over its running average, ≥ 250 ms apart
        let bass = (bands[0] + bands[1] + bands[2]) / 3
        var beat = false
        if bass > bassAvg * 1.35 && bass > 0.3 && clock - lastBeat > 0.25 {
            beat = true
            lastBeat = clock
        }
        bassAvg = bassAvg * 0.9 + bass * 0.1
        let leds = (0..<8).map { i -> UInt8 in
            let v = (bands[2 * i] + bands[2 * i + 1]) / 2
            return UInt8(max(0, min(255, (v * 255).rounded())))
        }
        return Frame(bands: bands, leds: leds, beat: beat)
    }
}
