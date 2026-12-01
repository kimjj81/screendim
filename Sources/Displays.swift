// Brightness read/write for every online display: native (DisplayServices) first.
// Other displays are blacked out via gamma, plus DDC where it works.

import ColorSync
import CoreGraphics
import Foundation

private let ds = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
private typealias GetFn = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
private typealias SetFn = @convention(c) (UInt32, Float) -> Int32
private let dsGet = unsafeBitCast(dlsym(ds, "DisplayServicesGetBrightness"), to: GetFn.self)
private let dsSet = unsafeBitCast(dlsym(ds, "DisplayServicesSetBrightness"), to: SetFn.self)

struct Saved: Codable {
    var uuid: String
    var name: String
    var kind: String   // "native" | "ddc" | "gamma" (no brightness control, or DDC not read yet)
    var value: Float   // native: 0~1, ddc: raw VCP value, gamma: unused
    var max: Float     // native: 1, ddc: VCP max, gamma: unused
}

enum Displays {
    static func online() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &n)
        return Array(ids.prefix(Int(n)))
    }

    static func uuid(_ id: CGDirectDisplayID) -> String? {
        guard let u = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, u) as String
    }

    static func id(forUUID uuid: String) -> CGDirectDisplayID? {
        online().first { self.uuid($0) == uuid }
    }

    static func name(_ id: CGDirectDisplayID) -> String {
        if CGDisplayIsBuiltin(id) != 0 { return "Built-in" }
        return String(format: "%04X:%04X", CGDisplayVendorNumber(id), CGDisplayModelNumber(id))
    }

    /// Never touches DDC, so it returns immediately. Every display is included.
    static func snapshot() -> [Saved] {
        online().compactMap { id in
            guard let uuid = uuid(id) else { return nil }
            var b: Float = -1
            if dsGet(id, &b) == 0, b >= 0 {
                return Saved(uuid: uuid, name: name(id), kind: "native", value: b, max: 1)
            }
            return Saved(uuid: uuid, name: name(id), kind: "gamma", value: 0, max: 0)
        }
    }

    /// Reads brightness over DDC. Can block for seconds; nil if the display doesn't answer.
    static func probeDDC(_ d: Saved) -> Saved? {
        guard let id = id(forUUID: d.uuid), let port = DDC.port(for: id, in: DDC.ports()),
              let r = DDC.read(port, DDC.luminance) else { return nil }
        return Saved(uuid: d.uuid, name: d.name, kind: "ddc", value: Float(r.current), max: Float(r.max))
    }

    /// `fraction` is 0~1 of the display's range.
    static func set(_ d: Saved, fraction: Float) {
        set(d, raw: d.kind == "native" ? fraction : (fraction * d.max).rounded())
    }

    static func set(_ d: Saved, raw: Float) {
        guard d.kind != "gamma", let id = id(forUUID: d.uuid) else { return }
        if d.kind == "native" {
            _ = dsSet(id, raw)
        } else if let port = DDC.port(for: id, in: DDC.ports()) {
            DDC.write(port, DDC.luminance, Int(raw))
        }
    }
}

/// Software blackout via the display's gamma table. Used on every non-native display:
/// DDC may be unavailable, and the backlight often stays visibly lit at DDC brightness 0. The system resets gamma when this process exits.
enum Gamma {
    private static var originals: [CGDirectDisplayID: (r: [CGGammaValue], g: [CGGammaValue], b: [CGGammaValue])] = [:]

    static func blackout(_ d: Saved) {
        guard let id = Displays.id(forUUID: d.uuid) else { return }
        if originals[id] == nil {
            let cap = CGDisplayGammaTableCapacity(id)
            var r = [CGGammaValue](repeating: 0, count: Int(cap))
            var g = r, b = r
            var n: UInt32 = 0
            if CGGetDisplayTransferByTable(id, cap, &r, &g, &b, &n) == .success {
                originals[id] = (Array(r.prefix(Int(n))), Array(g.prefix(Int(n))), Array(b.prefix(Int(n))))
            }
        }
        let zero = [CGGammaValue](repeating: 0, count: 2)
        CGSetDisplayTransferByTable(id, 2, zero, zero, zero)
    }

    static func restoreAll() {
        for (id, t) in originals {
            CGSetDisplayTransferByTable(id, UInt32(t.r.count), t.r, t.g, t.b)
        }
        originals.removeAll()
    }
}
