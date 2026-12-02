// Turn a display's video output off and back on (like unplugging it), via the private
// CGSConfigureDisplayEnabled. Displays turned off with --keep/confirmation are remembered and
// turned off again by the agent at login and after wake or reconnect.

import ColorSync
import CoreGraphics
import Foundation
import IOKit

private typealias EnableFn = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> CGError
private let enableFn: EnableFn? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGSConfigureDisplayEnabled")
    .map { unsafeBitCast($0, to: EnableFn.self) }

struct DisabledOutput: Codable {
    var uuid: String
    var id: UInt32     // last known ID; a disabled display drops out of the online list
    var name: String
}

struct OutputInfo {
    let id: CGDirectDisplayID
    let uuid: String
    let name: String
    let connection: String
    let state: String
}

enum Outputs {
    static let storePath = NSHomeDirectory() + "/.screendim-disabled-displays.json"

    // MARK: Remembered displays

    static func remembered() -> [DisabledOutput] {
        guard let data = FileManager.default.contents(atPath: storePath) else { return [] }
        return (try? JSONDecoder().decode([DisabledOutput].self, from: data)) ?? []
    }

    static func saveRemembered(_ list: [DisabledOutput]) {
        if list.isEmpty { try? FileManager.default.removeItem(atPath: storePath); return }
        try? JSONEncoder().encode(list).write(to: URL(fileURLWithPath: storePath))
    }

    static func remember(_ d: DisabledOutput) {
        saveRemembered(remembered().filter { $0.uuid != d.uuid } + [d])
    }

    static func forget(uuid: String) {
        saveRemembered(remembered().filter { $0.uuid != uuid })
    }

    // MARK: Enable / disable

    @discardableResult
    static func setEnabled(_ id: CGDirectDisplayID, _ on: Bool) -> Bool {
        guard let enableFn else { return false }
        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success else { return false }
        guard enableFn(cfg, id, on) == .success else { CGCancelDisplayConfiguration(cfg); return false }
        // .forSession: nothing survives a logout on its own; the agent re-applies remembered ones.
        return CGCompleteDisplayConfiguration(cfg, .forSession) == .success
    }

    /// Turning `id` off must leave at least one other display on, or the Mac goes blind.
    static func canDisable(_ id: CGDirectDisplayID) -> Bool {
        Displays.online().contains { $0 != id }
    }

    /// Turn remembered displays off again if they came back (login, wake, reconnect).
    static func reapply() {
        var list = remembered()
        var changed = false
        for (i, d) in list.enumerated() {
            guard let id = Displays.id(forUUID: d.uuid), canDisable(id) else { continue }
            if id != d.id { list[i].id = id; changed = true }
            setEnabled(id, false)
        }
        if changed { saveRemembered(list) }
    }

    // MARK: Listing

    static func info() -> [OutputInfo] {
        let fbs = framebuffers()
        var rows: [OutputInfo] = Displays.online().map { id in
            let uuid = Displays.uuid(id) ?? "?"
            let fb = CGDisplayIsBuiltin(id) != 0 ? nil : match(id, fbs)
            let name = CGDisplayIsBuiltin(id) != 0 ? "Built-in" : fb?.name ?? Displays.name(id)
            let connection = CGDisplayIsBuiltin(id) != 0 ? "internal"
                : fb?.downstream == "HDMI" ? "HDMI" : fb?.downstream == "DP" ? "DisplayPort/USB-C" : "?"
            var state = CGDisplayIsMain(id) != 0 ? "on, main" : "on"
            let master = CGDisplayMirrorsDisplay(id)
            if master != kCGNullDirectDisplay { state = "mirroring \(master)" }
            return OutputInfo(id: id, uuid: uuid, name: name, connection: connection, state: state)
        }
        for d in remembered() where !rows.contains(where: { $0.uuid == d.uuid }) {
            rows.append(OutputInfo(id: d.id, uuid: d.uuid, name: d.name, connection: "-", state: "off"))
        }
        return rows
    }

    private struct Framebuffer {
        let edidUUID: String
        let name: String?
        let downstream: String?
    }

    private static func framebuffers() -> [Framebuffer] {
        var iter = io_iterator_t()
        guard IORegistryEntryCreateIterator(IORegistryGetRootEntry(kIOMainPortDefault), kIOServicePlane,
                                            IOOptionBits(kIORegistryIterateRecursively), &iter) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iter) }
        var result: [Framebuffer] = []
        while case let entry = IOIteratorNext(iter), entry != 0 {
            defer { IOObjectRelease(entry) }
            var nameBuf = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(entry, &nameBuf)
            let cls = String(cString: nameBuf)
            guard cls == "AppleCLCD2" || cls == "IOMobileFramebufferShim",
                  let uuid = property(entry, "EDID UUID") as? String else { continue }
            let attrs = property(entry, "DisplayAttributes") as? [String: Any]
            let product = (attrs?["ProductAttributes"] as? [String: Any])?["ProductName"] as? String
            let transport = property(entry, "Transport") as? [String: Any]
            result.append(Framebuffer(edidUUID: uuid, name: product, downstream: transport?["Downstream"] as? String))
        }
        return result
    }

    /// Same EDID-prefix match as DDC: vendor ID, then product ID little-endian.
    private static func match(_ id: CGDirectDisplayID, _ fbs: [Framebuffer]) -> Framebuffer? {
        let vendor = String(format: "%04X", CGDisplayVendorNumber(id))
        let model = CGDisplayModelNumber(id)
        let modelLE = String(format: "%02X%02X", model & 0xFF, (model >> 8) & 0xFF)
        return fbs.first { $0.edidUUID.uppercased().hasPrefix(vendor + modelLE) }
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}

/// Agent side: re-apply remembered "off" displays whenever the display setup changes.
enum OutputKeeper {
    private static var pending: DispatchWorkItem?

    static func start() {
        Outputs.reapply()
        CGDisplayRegisterReconfigurationCallback({ _, flags, _ in
            guard !flags.contains(.beginConfigurationFlag) else { return }
            DispatchQueue.main.async { OutputKeeper.schedule() }
        }, nil)
    }

    /// Reconfiguration fires several times per change and displays come up one by one; wait until it settles.
    private static func schedule() {
        pending?.cancel()
        let work = DispatchWorkItem { Outputs.reapply() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }
}
