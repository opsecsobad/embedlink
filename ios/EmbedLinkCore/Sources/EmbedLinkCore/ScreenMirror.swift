import Foundation

/// v0.11 Screen tab: rasterizes Bruce's tft draw log (the `scr` reply, same records the old WebUI navigator used)
/// into a 32-bit RGBA frame. Records: AA, size, fn, then big-endian uint16 args (signed where they are coordinates).
public struct ScreenFrame: Equatable, Sendable {
    public var width: Int
    public var height: Int
    /// RGBA, 4 bytes per pixel, row-major.
    public var rgba: [UInt8]

    public init(width: Int, height: Int, fill: UInt16 = 0) {
        self.width = width
        self.height = height
        rgba = [UInt8](repeating: 0, count: width * height * 4)
        clear(fill)
    }

    public static func rgb(_ c: UInt16) -> (UInt8, UInt8, UInt8) {
        let r = UInt8((Int(c >> 11) & 0x1F) * 255 / 31)
        let g = UInt8((Int(c >> 5) & 0x3F) * 255 / 63)
        let b = UInt8((Int(c) & 0x1F) * 255 / 31)
        return (r, g, b)
    }

    public func pixel(_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8) {
        let i = (y * width + x) * 4
        return (rgba[i], rgba[i + 1], rgba[i + 2])
    }

    mutating func clear(_ c: UInt16) { fillRect(0, 0, width, height, c) }

    mutating func set(_ x: Int, _ y: Int, _ c: UInt16) {
        guard x >= 0, y >= 0, x < width, y < height else { return }
        let (r, g, b) = Self.rgb(c)
        let i = (y * width + x) * 4
        rgba[i] = r; rgba[i + 1] = g; rgba[i + 2] = b; rgba[i + 3] = 255
    }

    mutating func fillRect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: UInt16) {
        let x0 = max(0, x), y0 = max(0, y), x1 = min(width, x + w), y1 = min(height, y + h)
        guard x0 < x1, y0 < y1 else { return }
        let (r, g, b) = Self.rgb(c)
        for yy in y0..<y1 {
            var i = (yy * width + x0) * 4
            for _ in x0..<x1 {
                rgba[i] = r; rgba[i + 1] = g; rgba[i + 2] = b; rgba[i + 3] = 255
                i += 4
            }
        }
    }

    mutating func hline(_ x: Int, _ y: Int, _ w: Int, _ c: UInt16) { fillRect(x, y, w, 1, c) }
    mutating func vline(_ x: Int, _ y: Int, _ h: Int, _ c: UInt16) { fillRect(x, y, 1, h, c) }

    mutating func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: UInt16) {
        hline(x, y, w, c); hline(x, y + h - 1, w, c); vline(x, y, h, c); vline(x + w - 1, y, h, c)
    }

    mutating func line(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, _ c: UInt16) {
        var x = x0, y = y0
        let dx = abs(x1 - x0), sx = x0 < x1 ? 1 : -1, dy = -abs(y1 - y0), sy = y0 < y1 ? 1 : -1
        var err = dx + dy
        for _ in 0...(dx - dy) {
            set(x, y, c)
            if x == x1 && y == y1 { break }
            let e2 = 2 * err
            if e2 >= dy { err += dy; x += sx }
            if e2 <= dx { err += dx; y += sy }
        }
    }

    mutating func circle(_ cx: Int, _ cy: Int, _ r: Int, _ c: UInt16, fill: Bool) {
        guard r >= 0 else { return }
        for dy in -r...r {
            let span = Int((Double(r * r - dy * dy)).squareRoot().rounded())
            if fill { hline(cx - span, cy + dy, 2 * span + 1, c) } else { set(cx - span, cy + dy, c); set(cx + span, cy + dy, c) }
        }
        if !fill { for dx in -r...r { let s = Int((Double(r * r - dx * dx)).squareRoot().rounded()); set(cx + dx, cy - s, c); set(cx + dx, cy + s, c) } }
    }

    mutating func ellipse(_ cx: Int, _ cy: Int, _ rx: Int, _ ry: Int, _ c: UInt16, fill: Bool) {
        guard rx > 0, ry > 0 else { return }
        for dy in -ry...ry {
            let span = Int((Double(rx) * (1 - Double(dy * dy) / Double(ry * ry)).squareRoot()).rounded())
            if fill { hline(cx - span, cy + dy, 2 * span + 1, c) } else { set(cx - span, cy + dy, c); set(cx + span, cy + dy, c) }
        }
    }

    mutating func roundRect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ r: Int, _ c: UInt16, fill: Bool) {
        let r = max(0, min(r, min(w, h) / 2))
        if fill {
            fillRect(x, y + r, w, h - 2 * r, c)
            for dy in 0..<r {
                let k = r - dy
                let span = Int((Double(r * r - k * k)).squareRoot().rounded())
                fillRect(x + r - span, y + dy, w - 2 * (r - span), 1, c)
                fillRect(x + r - span, y + h - 1 - dy, w - 2 * (r - span), 1, c)
            }
        } else {
            hline(x + r, y, w - 2 * r, c); hline(x + r, y + h - 1, w - 2 * r, c)
            vline(x, y + r, h - 2 * r, c); vline(x + w - 1, y + r, h - 2 * r, c)
            if r > 0 {
                for dy in 0..<r {
                    let k = r - dy
                    let span = Int((Double(r * r - k * k)).squareRoot().rounded())
                    for (px, py) in [(x + r - span, y + dy), (x + w - 1 - r + span, y + dy), (x + r - span, y + h - 1 - dy), (x + w - 1 - r + span, y + h - 1 - dy)] { set(px, py, c) }
                }
            }
        }
    }

    mutating func triangle(_ p: [(Int, Int)], _ c: UInt16, fill: Bool) {
        if !fill { line(p[0].0, p[0].1, p[1].0, p[1].1, c); line(p[1].0, p[1].1, p[2].0, p[2].1, c); line(p[2].0, p[2].1, p[0].0, p[0].1, c); return }
        let ys = p.map(\.1), y0 = ys.min()!, y1 = ys.max()!
        guard y0 < y1 else { hline(p.map(\.0).min()!, y0, p.map(\.0).max()! - p.map(\.0).min()! + 1, c); return }
        for y in y0...y1 {
            var xs: [Double] = []
            for i in 0..<3 {
                let a = p[i], b = p[(i + 1) % 3]
                if (a.1 <= y && b.1 > y) || (b.1 <= y && a.1 > y) || (a.1 == y && b.1 == y) {
                    if a.1 == b.1 { xs += [Double(a.0), Double(b.0)] } else { xs.append(Double(a.0) + Double(y - a.1) * Double(b.0 - a.0) / Double(b.1 - a.1)) }
                }
            }
            if let lo = xs.min(), let hi = xs.max() { hline(Int(lo.rounded()), y, Int(hi.rounded()) - Int(lo.rounded()) + 1, c) }
        }
    }

    /// Classic 5x7 GLCD font, 6x8 cell per size unit (Bruce's font 1).
    mutating func text(_ s: [UInt8], _ x: Int, _ y: Int, size: Int, fg: UInt16, bg: UInt16) {
        let sz = max(1, size)
        var cx = x
        for ch in s {
            let base = Int(ch) * 5
            for col in 0..<6 {
                let bits: UInt8 = col < 5 && base + col < ScreenMirror.font.count ? ScreenMirror.font[base + col] : 0
                for row in 0..<8 {
                    let on = (bits >> UInt8(row)) & 1 == 1
                    if on { fillRect(cx + col * sz, y + row * sz, sz, sz, fg) } else if bg != fg { fillRect(cx + col * sz, y + row * sz, sz, sz, bg) }
                }
            }
            cx += 6 * sz
        }
    }
}

public enum ScreenMirror {
    static let font: [UInt8] = [UInt8](Data(base64Encoded: "AAAAAAA+W09bPj5rT2s+HD58PhwYPH48GBxXfVccHF5/XhwAGDwYAP/nw+f/ABgkGAD/59vn/zBIOgYOJil5KSZAfwUFB0B/BSU/WjznPFp/PhwcCAgcHD5/FCJ/IhRfXwBfXwYJfwF/AGaJlWpgYGBgYJSi/6KUCAR+BAgQIH4gEAgIKhwICBwqCAgeEBAQEAweDB4MMDg+ODAGDj4OBgAAAAAAAABfAAAABwAHABR/FH8UJCp/KhIjEwhkYjZJViBQAAgHAwAAHCJBAABBIhwAKhx/HCoICD4ICACAcDAACAgICAgAAGBgACAQCAQCPlFJRT4AQn9AAHJJSUlGIUFJTTMYFBJ/ECdFRUU5PEpJSTFBIREJBzZJSUk2RklJKR4AABQAAABANAAAAAgUIkEUFBQUFABBIhQIAgFZCQY+QV1ZTnwSERJ8f0lJSTY+QUFBIn9BQUE+f0lJSUF/CQkJAT5BQVFzfwgICH8AQX9BACBAQT8BfwgUIkF/QEBAQH8CHAJ/fwQIEH8+QUFBPn8JCQkGPkFRIV5/CRkpRiZJSUkyAwF/AQM/QEBAPx8gQCAfP0A4QD9jFAgUYwMEeAQDYVlJTUMAf0FBQQIECBAgAEFBQX8EAgECBEBAQEBAAAMHCAAgVFR4QH8oREQ4OERERCg4REQofzhUVFQYAAh+CQIYpKSceH8IBAR4AER9QAAgQEA9AH8QKEQAAEF/QAB8BHgEeHwIBAR4OERERDj8GCQkGBgkJBj8fAgEBAhIVFRUJAQEP0QkPEBAIHwcIEAgHDxAMEA8RCgQKERMkJCQfERkVExEAAg2QQAAAHcAAABBNggAAgECBAI8JiMmPB6hoWESOkBAIHo4VFRVWSFVVXlBIVRUeEEhVVR4QCBUVXlADB5SchI5VVVVWTlUVFRZOVVUVFgAAEV8QQACRX1CAAFFfEDwKSQp8PAoJSjwfFRVRQAgVFR8VHwKCX9JMklJSTIySEhIMjJKSEgwOkFBIXo6QkAgeACdoKB9OURERDk9QEBAPTwk/yQkSH5JQ2YrL/wvK/8JKfYgwIh+CQMgVFR5QQAARH1BMEhISjI4QEAiegB6CgpyfQ0ZMX0mKSkvKCYpKSkmMEhNQCA4CAgICAgICAg4LxDIrLovECg0+gAAewAACBQqFCIiFCoUCFUAVQBVqlWqVar/Vf9V/wAAAP8AEBAQ/wAUFBT/ABAQ/wD/EBDwEPAUFBT8ABQU9wD/AAD/AP8UFPQE/BQUFxAfEBAfEB8UFBQfABAQEPAAAAAAHxAQEBAfEBAQEPAQAAAA/xAQEBAQEBAQEP8QAAAA/xQAAP8A/wAAHxAXAAD8BPQUFBcQFxQU9AT0AAD/APcUFBQUFBQU9wD3FBQUFxQQEB8QHxQUFPQUEBDwEPAAAB8QHwAAAB8UAAAA/BQAAPAQ8BAQ/xD/FBQU/xQQEBAfAAAAAPAQ///////w8PDw8P///wAAAAAA//8PDw8PDzhERDhEfCoqPhR+AgIGBgJ+An4CY1VJQWM4REQ8BEB+IB4gBgJ+AgKZpeelmRwqSSocTHIBckwwSk1NMDBIeEgwvGJaRj0+SUlJAH4BAQF+KioqKipERF9EREBRSkRAQERKUUAAAP8BA+CA/wAACAhrawg2EjYkNgYPCQ8GAAAYGAAAABAQADBA/wEBAB8BAR4AGR0XEgA8PDw8AAAAAAA=") ?? Data())

    /// Renders the base64 draw log of a `scr` reply. Unknown records are skipped.
    public static func render(base64: String, width: Int = 320, height: Int = 170) -> ScreenFrame? {
        guard let data = Data(base64Encoded: base64) else { return nil }
        return render(log: [UInt8](data), width: width, height: height)
    }

    public static func render(log b: [UInt8], width: Int = 320, height: Int = 170) -> ScreenFrame {
        var f = ScreenFrame(width: width, height: height)
        var i = 0
        while i + 3 <= b.count {
            guard b[i] == 0xAA else { i += 1; continue }
            let size = Int(b[i + 1])
            guard size >= 3, i + size <= b.count else { break }
            let fn = b[i + 2]
            let rec = Array(b[(i + 3)..<(i + size)])
            func u(_ k: Int) -> Int { 2 * k + 1 < rec.count ? Int(rec[2 * k]) << 8 | Int(rec[2 * k + 1]) : 0 }
            func s(_ k: Int) -> Int { let v = u(k); return v >= 0x8000 ? v - 0x10000 : v }
            func c(_ k: Int) -> UInt16 { UInt16(truncatingIfNeeded: u(k)) }
            switch fn {
            case 99: // SCREEN_INFO w, h, rotation
                let w = u(0), h = u(1)
                if w > 0, h > 0, w <= 480, h <= 480, (w != f.width || h != f.height) { f = ScreenFrame(width: w, height: h) }
            case 0: f.clear(c(0))
            case 1: f.rect(s(0), s(1), s(2), s(3), c(4))
            case 2: f.fillRect(s(0), s(1), s(2), s(3), c(4))
            case 3: f.roundRect(s(0), s(1), s(2), s(3), s(4), c(5), fill: false)
            case 4: f.roundRect(s(0), s(1), s(2), s(3), s(4), c(5), fill: true)
            case 5: f.circle(s(0), s(1), s(2), c(3), fill: false)
            case 6: f.circle(s(0), s(1), s(2), c(3), fill: true)
            case 7: f.triangle([(s(0), s(1)), (s(2), s(3)), (s(4), s(5))], c(6), fill: false)
            case 8: f.triangle([(s(0), s(1)), (s(2), s(3)), (s(4), s(5))], c(6), fill: true)
            case 9: f.ellipse(s(0), s(1), s(2), s(3), c(4), fill: false)
            case 10: f.ellipse(s(0), s(1), s(2), s(3), c(4), fill: true)
            case 11: f.line(s(0), s(1), s(2), s(3), c(4))
            case 13: f.line(s(0), s(1), s(2), s(3), c(5))
            case 14, 15, 16, 17: // centre / right / plain string, print: x y size fg bg text
                let txt = rec.count > 10 ? Array(rec[10...]).filter { $0 != 0 } : []
                let size = max(1, u(2)), w = txt.count * 6 * size
                var x = s(0)
                if fn == 14 { x -= w / 2 } else if fn == 15 { x -= w }
                f.text(txt, x, s(1), size: size, fg: c(3), bg: c(4))
            case 19: f.set(s(0), s(1), c(2))
            case 20: f.vline(s(0), s(1), s(2), c(3))
            case 21: f.hline(s(0), s(1), s(2), c(3))
            default: break
            }
            i += size
        }
        return f
    }

    /// The text on the screen as lines, top to bottom (strings on the same row joined), from the same draw log.
    /// Replaces the `scr.text` request while the screen is shown.
    public static func textLines(log b: [UInt8]) -> [String] {
        var items: [(x: Int, y: Int, s: String)] = []
        var i = 0
        while i + 3 <= b.count {
            guard b[i] == 0xAA else { i += 1; continue }
            let size = Int(b[i + 1])
            guard size >= 3, i + size <= b.count else { break }
            let fn = b[i + 2]
            if (14...17).contains(fn), size > 13 {
                func u(_ k: Int) -> Int { Int(b[i + 3 + 2 * k]) << 8 | Int(b[i + 4 + 2 * k]) }
                func sg(_ v: Int) -> Int { v >= 0x8000 ? v - 0x10000 : v }
                let bytes = b[(i + 13)..<(i + size)].map { $0 < 32 ? UInt8(32) : $0 }
                let t = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { items.append((sg(u(0)), sg(u(1)), t)) }
            }
            i += size
        }
        items.sort { abs($0.y - $1.y) > 4 ? $0.y < $1.y : $0.x < $1.x }
        var lines: [String] = []
        var cur = "", curY = Int.min / 2
        for it in items {
            if abs(it.y - curY) > 4 {
                if !cur.isEmpty { lines.append(cur) }
                cur = it.s
                curY = it.y
            } else {
                cur += "  " + it.s
            }
        }
        if !cur.isEmpty { lines.append(cur) }
        return lines
    }
}


/// v0.13.4 screen deltas (`scr.d`): rebuilds the device's draw-log record list from the previous one.
/// ops = literal records (start 0xAA, byte 1 = record size) or copy runs `0xCC first count` of previous records.
public struct ScreenDelta: Sendable {
    public private(set) var records: [ArraySlice<UInt8>] = []
    public init() {}

    /// Applies one frame; returns the full log to draw, or nil when it refers to records we don't have (then the
    /// app asks for a keyframe).
    public mutating func apply(_ ops: [UInt8], key: Bool) -> [UInt8]? {
        if key { records.removeAll(keepingCapacity: true) }
        let prev = records
        var next: [ArraySlice<UInt8>] = []
        next.reserveCapacity(max(prev.count, 16))
        var i = 0
        while i < ops.count {
            switch ops[i] {
            case 0xAA:
                guard i + 1 < ops.count else { return nil }
                let size = Int(ops[i + 1])
                guard size >= 3, i + size <= ops.count else { return nil }
                next.append(ops[i..<(i + size)])
                i += size
            case 0xCC:
                guard i + 2 < ops.count, !key else { return nil }
                let first = Int(ops[i + 1]), count = Int(ops[i + 2])
                guard count > 0, first + count <= prev.count else { return nil }
                next.append(contentsOf: prev[first..<(first + count)])
                i += 3
            default:
                return nil
            }
        }
        records = next.map { ArraySlice(Array($0)) }  // own the bytes: ops buffers don't outlive this call
        return records.reduce(into: [UInt8]()) { $0.append(contentsOf: $1) }
    }

    public mutating func reset() { records.removeAll() }
}
