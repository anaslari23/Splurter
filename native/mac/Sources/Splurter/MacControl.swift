import AppKit
import Foundation
import IOKit.ps

/// What a paired phone's home-screen widget can do to this Mac: lock it, put it to sleep, change the volume, play a sound so it can be
/// found, press the media keys. Never unlock. Everything arrives over the authenticated link; one switch in the popover turns it off.
enum MacControl {
    static var allowed: Bool { UserDefaults.standard.object(forKey: "allowRemote") as? Bool ?? true }

    static func handle(_ m: [String: Any], done: @escaping () -> Void) {
        guard allowed, let cmd = m["cmd"] as? String else { return }
        DispatchQueue.global().async {
            switch cmd {
            case "lock": lock()
            case "sleep": run("/usr/bin/pmset", ["sleepnow"])
            case "vol_up": setVolume(volume() + 10)
            case "vol_down": setVolume(volume() - 10)
            case "vol_set": if let l = (m["level"] as? NSNumber)?.doubleValue { setVolume(Int(l * 100)) }
            case "ring": ring()
            case "play_pause": mediaKey(16)
            case "next": mediaKey(17)
            case "prev": mediaKey(18)
            default: break
            }
            done()
        }
    }

    static func status() -> [String: Any] {
        var s: [String: Any] = ["t": "mac_status", "name": Host.current().localizedName ?? "Mac", "remote": allowed, "volume": Double(volume()) / 100, "battery": -1, "charging": false]
        if let np = nowPlaying() { s["playing"] = np }
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for ps in list {
                guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any], d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
                s["battery"] = d[kIOPSCurrentCapacityKey] as? Int ?? -1; s["charging"] = d[kIOPSIsChargingKey] as? Bool ?? false
            }
        }
        return s
    }

    /// Track and state from Music or Spotify, only if one is already running (asking never launches an app). Browsers and other players
    /// aren't visible to AppleScript, so for those the widget just has no title. First use shows macOS's Automation prompt for each app.
    static func nowPlaying() -> [String: Any]? {
        for (bid, app) in [("com.spotify.client", "Spotify"), ("com.apple.Music", "Music")] where !NSRunningApplication.runningApplications(withBundleIdentifier: bid).isEmpty {
            let out = script("tell application \"\(app)\" to if player state is not stopped then (player state as string) & \"|\" & (name of current track) & \"|\" & (artist of current track)")
            let f = out.components(separatedBy: "|")
            if f.count >= 3 { return ["app": app, "title": f[1], "artist": f[2], "playing": f[0] == "playing"] }
        }
        return nil
    }

    @discardableResult private static func run(_ exe: String, _ args: [String]) -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        let o = Pipe(); p.standardOutput = o; p.standardError = Pipe()
        guard (try? p.run()) != nil else { return "" }
        p.waitUntilExit(); return String(data: o.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    private static func script(_ s: String) -> String { run("/usr/bin/osascript", ["-e", s]) }

    static func volume() -> Int { Int(script("output volume of (get volume settings)")) ?? 50 }
    static func setVolume(_ v: Int) { script("set volume output volume \(min(max(v, 0), 100))") }

    /// The login window's own lock call (the same one the menu bar's Lock Screen uses); falls back to turning the display off.
    private static func lock() {
        if let h = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY), let f = dlsym(h, "SACLockScreenImmediate") {
            unsafeBitCast(f, to: (@convention(c) () -> Int32).self)()
        } else { run("/usr/bin/pmset", ["displaysleepnow"]) }
    }

    /// A few seconds of the alert sound at full volume (muted Macs too); the old volume comes back afterwards.
    private static func ring() {
        let old = volume(); let muted = script("output muted of (get volume settings)") == "true"
        script("set volume without output muted"); setVolume(100)
        for _ in 0..<5 { run("/usr/bin/afplay", ["/System/Library/Sounds/Sosumi.aiff"]) }
        setVolume(old); if muted { script("set volume with output muted") }
    }

    /// 16 play/pause, 17 next, 18 previous: the keyboard's media keys, so whatever app owns playback reacts.
    private static func mediaKey(_ k: Int) {
        for down in [true, false] {
            let flags = down ? 0xa00 : 0xb00
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(flags)), timestamp: 0, windowNumber: 0,
                               context: nil, subtype: 8, data1: (k << 16) | flags, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
