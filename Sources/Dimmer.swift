// Dim all displays, then restore on the next key press, click, or screen unlock.

import CoreGraphics
import Foundation

struct State: Codable {
    var pid: Int32
    var displays: [Saved]
}

final class Dimmer {
    static let dimLevel: Float = 0.0           // 0~1 of each display's range
    static let graceSeconds = 0.8              // ignore input right after the hotkey itself
    static let statePath = NSHomeDirectory() + "/.screendim-state.json"
    static let restoredPath = NSHomeDirectory() + "/.screendim-restored"

    /// DDC calls can block for seconds, so they run here, in order, off the main thread.
    private static let ddcQueue = DispatchQueue(label: "screendim.ddc")

    private static let ddcWrites = DispatchGroup()

    private var state: State?
    private var probes: [DispatchWorkItem] = []
    private var session = 0   // bumped on every dim; drops DDC results from an earlier one
    private var timer: Timer?
    private var unlockObserver: NSObjectProtocol?
    var onRestore: (() -> Void)?

    var isDimmed: Bool { state != nil }

    // MARK: State file shared between the agent and one-shot CLI runs

    static func loadState() -> State? {
        guard let data = FileManager.default.contents(atPath: statePath) else { return nil }
        return try? JSONDecoder().decode(State.self, from: data)
    }

    static func isAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 }

    /// Another live process is holding the screens dark.
    static func dimmedElsewhere() -> State? {
        guard let s = loadState(), s.pid != getpid(), isAlive(s.pid) else { return nil }
        return s
    }

    static func restoredRecently() -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: restoredPath),
              let t = attrs[.modificationDate] as? Date else { return false }
        return Date().timeIntervalSince(t) < 1.5
    }

    private static func save(_ s: State) {
        try? JSONEncoder().encode(s).write(to: URL(fileURLWithPath: statePath))
    }

    /// Wait for queued DDC writes (not reads). Call before exiting so monitors get their brightness back.
    static func flushDDC() { ddcWrites.wait() }

    static func restore(_ s: State) {
        s.displays.filter { $0.kind == "native" }.forEach { Displays.set($0, raw: $0.value) }
        let ddc = s.displays.filter { $0.kind == "ddc" }
        if !ddc.isEmpty {
            ddcQueue.async(group: ddcWrites) { ddc.forEach { Displays.set($0, raw: $0.value) } }
        }
        try? FileManager.default.removeItem(atPath: statePath)
        FileManager.default.createFile(atPath: restoredPath, contents: nil)
    }

    // MARK: Dim / restore

    /// Hotkey behaviour: dim, or restore if already dimmed.
    func toggle() {
        if isDimmed { restore(); return }
        if let other = Dimmer.dimmedElsewhere() { kill(other.pid, SIGUSR1); return }
        if Dimmer.restoredRecently() { return }   // this key press just woke the screens
        if let stale = Dimmer.loadState() { Dimmer.restore(stale); return }
        dim()
    }

    @discardableResult
    func dim() -> Bool {
        guard !isDimmed else { return true }
        if Dimmer.dimmedElsewhere() != nil { return true }
        if let stale = Dimmer.loadState() { Dimmer.restore(stale) }

        let saved = Displays.snapshot()
        guard !saved.isEmpty else { return false }
        let s = State(pid: getpid(), displays: saved)
        Dimmer.save(s)
        state = s
        session += 1
        saved.filter { $0.kind == "native" }.forEach { Displays.set($0, fraction: Dimmer.dimLevel) }
        saved.filter { $0.kind != "native" }.forEach(Gamma.blackout)
        watch(start: Date())
        saved.filter { $0.kind == "gamma" }.forEach { dimOverDDC($0, session: session) }
        return true
    }

    /// Lower the backlight too if the display answers DDC. The saved value is recorded before
    /// anything is written, and nothing is written if the screens were restored meanwhile.
    private func dimOverDDC(_ d: Saved, session: Int) {
        let probe = DispatchWorkItem { [weak self] in
            guard let probed = Displays.probeDDC(d) else { return }
            DispatchQueue.main.async {
                guard let self, self.session == session, var s = self.state,
                      let i = s.displays.firstIndex(where: { $0.uuid == probed.uuid }) else { return }
                s.displays[i] = probed
                self.state = s
                Dimmer.save(s)
                Dimmer.ddcQueue.async(group: Dimmer.ddcWrites) { Displays.set(probed, fraction: Dimmer.dimLevel) }
            }
        }
        probes.append(probe)
        Dimmer.ddcQueue.async(execute: probe)
    }

    func restore() {
        guard let s = state else { return }
        state = nil
        probes.forEach { $0.cancel() }   // skip reads that haven't started
        probes.removeAll()
        timer?.invalidate()
        timer = nil
        if let o = unlockObserver { DistributedNotificationCenter.default().removeObserver(o) }
        unlockObserver = nil
        Gamma.restoreAll()
        Dimmer.restore(s)
        onRestore?()
    }

    private func watch(start: Date) {
        // Touch ID / password unlock while dimmed → restore.
        unlockObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { [weak self] _ in self?.restore() }

        var lastPin = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            guard let self, let s = self.state else { return }
            let elapsed = Date().timeIntervalSince(start)
            // Key press or click (not mouse movement). Ignored while locked; unlock handles that.
            if !Dimmer.screenIsLocked() && elapsed > Dimmer.graceSeconds {
                let src = CGEventSourceStateID.combinedSessionState
                let idle = [CGEventType.keyDown, .leftMouseDown, .rightMouseDown]
                    .map { CGEventSource.secondsSinceLastEventType(src, eventType: $0) }
                    .min() ?? .infinity
                if idle < elapsed - Dimmer.graceSeconds { self.restore(); return }
            }
            // Auto-brightness can creep back up and wake/reconfigure can reset gamma; pin both.
            if Date().timeIntervalSince(lastPin) > 3 {
                lastPin = Date()
                s.displays.filter { $0.kind == "native" }.forEach { Displays.set($0, fraction: Dimmer.dimLevel) }
                s.displays.filter { $0.kind != "native" }.forEach(Gamma.blackout)
            }
        }
    }

    static func screenIsLocked() -> Bool {
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (d["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }
}
