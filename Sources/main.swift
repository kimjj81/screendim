import AppKit
import Foundation

let version = "0.2.0"

func usage() {
    let status: String
    if Installer.isInstalled {
        let hk = Installer.installedHotkey ?? Hotkey.default
        status = "installed — hotkey \(hk), agent \(Installer.isRunning ? "running" : "not running")"
    } else {
        status = "not installed — run `screendim install` to set up the hotkey and start at login"
    }
    print("""
    screendim \(version) — dim every display to 0 with one hotkey; any key, click or unlock restores.

    Status: \(status)

    Usage:
      screendim install [--hotkey KEYS]   start at login and listen for the hotkey (default: \(Hotkey.default))
      screendim uninstall                 remove the login item
      screendim dim                       dim now; waits until a key, click or unlock restores
      screendim restore                   restore saved brightness
      screendim status                    show brightness of each display
      screendim display                   list displays with their ID, connection and state
      screendim display off ID [--keep]   turn a display's output off (asks to keep it; reverts in 15s otherwise)
      screendim display on ID|all         turn a display's output back on
      screendim agent [--hotkey KEYS]     run the hotkey listener in the foreground (used by install)

    KEYS: modifiers ctrl, opt, cmd, shift joined with "+" and a key, e.g. ctrl+opt+cmd+b, cmd+shift+f12
    """)
}

func printDisplays() {
    let rows = Outputs.info()
    let w = (rows.map(\.name.count).max() ?? 4) + 2
    print("ID".padding(toLength: 6, withPad: " ", startingAt: 0) + "NAME".padding(toLength: w, withPad: " ", startingAt: 0)
          + "CONNECTION".padding(toLength: 20, withPad: " ", startingAt: 0) + "STATE")
    for r in rows {
        print(String(r.id).padding(toLength: 6, withPad: " ", startingAt: 0) + r.name.padding(toLength: w, withPad: " ", startingAt: 0)
              + r.connection.padding(toLength: 20, withPad: " ", startingAt: 0) + r.state)
    }
}

/// A display by ID or UUID, among online ones and remembered "off" ones.
func findDisplay(_ ref: String) -> OutputInfo? {
    Outputs.info().first { String($0.id) == ref || $0.uuid.caseInsensitiveCompare(ref) == .orderedSame }
}

/// Reads "y" from the terminal within `seconds`. No terminal or no answer counts as "no".
func confirm(_ prompt: String, seconds: Int) -> Bool {
    guard isatty(STDIN_FILENO) != 0 else {
        print("\(prompt) — no terminal to answer, reverting in \(seconds)s (use --keep to skip this).")
        sleep(UInt32(seconds))
        return false
    }
    print("\(prompt) [y/N] (reverting in \(seconds)s) ", terminator: "")
    fflush(stdout)
    var pfd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
    guard poll(&pfd, 1, Int32(seconds * 1000)) > 0, let line = readLine() else { print(""); return false }
    return line.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("y")
}

func displayCommand(_ args: [String]) {
    switch args.first {
    case nil, "list":
        printDisplays()

    case "off":
        guard args.count >= 2, let d = findDisplay(args[1]), d.state != "off" else {
            fputs("usage: screendim display off ID [--keep]   (IDs from `screendim display`)\n", stderr)
            exit(2)
        }
        guard Outputs.canDisable(d.id) else { fputs("refusing: \(d.name) is the only display on\n", stderr); exit(1) }
        guard Outputs.setEnabled(d.id, false) else { fputs("could not turn off \(d.name)\n", stderr); exit(1) }
        if args.contains("--keep") || confirm("Turned off \(d.name) (\(d.connection)). Keep it off?", seconds: 15) {
            Outputs.remember(DisabledOutput(uuid: d.uuid, id: d.id, name: d.name))
            print("Kept off. It stays off after wake, reconnect and login while the screendim agent runs.")
            print("Turn it back on with: screendim display on \(d.id)")
        } else {
            Outputs.setEnabled(d.id, true)
            print("Reverted: \(d.name) is on again.")
        }

    case "on":
        guard args.count >= 2 else { fputs("usage: screendim display on ID|all\n", stderr); exit(2) }
        let targets: [DisabledOutput]
        if args[1] == "all" {
            targets = Outputs.remembered()
        } else if let r = Outputs.remembered().first(where: { String($0.id) == args[1] || $0.uuid.caseInsensitiveCompare(args[1]) == .orderedSame }) {
            targets = [r]
        } else if let id = UInt32(args[1]) {
            targets = [DisabledOutput(uuid: "", id: id, name: "display \(id)")]
        } else {
            fputs("unknown display \(args[1])\n", stderr); exit(2)
        }
        for t in targets {
            Outputs.forget(uuid: t.uuid)   // first, so the agent doesn't turn it off again
            print(Outputs.setEnabled(t.id, true) ? "Turned on \(t.name)." : "Could not turn on \(t.name).")
        }

    default:
        fputs("usage: screendim display [off ID [--keep] | on ID|all]\n", stderr)
        exit(2)
    }
}

func hotkeyArg(_ args: [String]) -> Hotkey {
    guard let i = args.firstIndex(of: "--hotkey") else { return Hotkey(Hotkey.default)! }
    guard i + 1 < args.count, let hk = Hotkey(args[i + 1]) else {
        fputs("invalid --hotkey value\n", stderr)
        exit(2)
    }
    return hk
}

/// Restore on SIGUSR1 (another screendim asked); restore then quit on SIGTERM/SIGINT.
func handleSignals(_ dimmer: Dimmer) -> [DispatchSourceSignal] {
    [(SIGUSR1, false), (SIGTERM, true), (SIGINT, true)].map { sig, quit in
        signal(sig, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
        src.setEventHandler {
            dimmer.restore()
            if quit { Dimmer.flushDDC(); exit(0) }
        }
        src.resume()
        return src
    }
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first ?? "help" {
case "install":
    let hk = hotkeyArg(args)
    do {
        let bin = try Installer.install(hotkey: hk)
        print("Installed. Press \(hk.text) to dim all displays; any key, click or unlock restores.")
        print("Login item: \(Installer.plistPath)")
        print("Binary:     \(bin)")
    } catch {
        fputs("install failed: \(error.localizedDescription)\n", stderr)
        exit(1)
    }

case "uninstall":
    Installer.uninstall()
    for d in Outputs.remembered() { Outputs.setEnabled(d.id, true) }
    Outputs.saveRemembered([])
    print("Uninstalled the login item.")

case "dim":
    let dimmer = Dimmer()
    let signals = handleSignals(dimmer)
    dimmer.onRestore = { Dimmer.flushDDC(); exit(0) }
    guard dimmer.dim() else { fputs("no controllable displays\n", stderr); exit(1) }
    if !dimmer.isDimmed { exit(0) }   // another screendim already holds the screens dark
    withExtendedLifetime(signals) { RunLoop.main.run() }

case "restore":
    if let s = Dimmer.loadState() {
        if Dimmer.isAlive(s.pid) { kill(s.pid, SIGUSR1) } else { Dimmer.restore(s); Dimmer.flushDDC() }
    }

case "display", "displays":
    displayCommand(Array(args.dropFirst()))

case "status":
    for saved in Displays.snapshot() {
        let d = saved.kind == "native" ? saved : Displays.probeDDC(saved) ?? saved
        if d.kind == "gamma" {
            print("\(d.name.padding(toLength: 10, withPad: " ", startingAt: 0)) gamma  software blackout (no DDC response)")
            continue
        }
        let pct = Int((d.value / max(d.max, 1) * 100).rounded())
        print("\(d.name.padding(toLength: 10, withPad: " ", startingAt: 0)) \(d.kind.padding(toLength: 6, withPad: " ", startingAt: 0)) \(pct)%")
    }

case "agent":
    let hk = hotkeyArg(args)
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)   // no Dock icon, no menu bar
    let dimmer = Dimmer()
    let signals = handleSignals(dimmer)
    guard HotkeyCenter.register(hk, handler: { dimmer.toggle() }) else {
        fputs("could not register hotkey \(hk.text) (already in use?)\n", stderr)
        exit(1)
    }
    OutputKeeper.start()
    withExtendedLifetime(signals) { app.run() }

case "version", "--version", "-v":
    print(version)

default:
    usage()
}
