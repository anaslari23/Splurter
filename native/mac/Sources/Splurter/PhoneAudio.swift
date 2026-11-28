import AVFoundation
import Foundation

/// "This Mac" output for the media card: scrcpy's server on the phone (the same adb route as the phone window) captures what the phone
/// is playing and sends it as raw PCM; the Mac plays it. By default scrcpy mutes the phone while it captures, which is the switch.
/// Stream: dummy byte, 64-byte device name, 4-byte codec id (0 = off, 1 = failed, "\0raw" = PCM 48 kHz stereo s16le), then packets
/// of [pts|flags u64][size u32][payload].
final class PhoneAudio: ObservableObject {
    static let shared = PhoneAudio()
    enum State: Equatable { case phone, starting, mac, failed(String) }
    @Published var state = State.phone
    private var gen = 0
    private var serial: String?, port: Int?, server: Process?, fd: Int32 = -1
    private let engine = AVAudioEngine(), player = AVAudioPlayerNode()
    private let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: false)!
    private var queued = 0 // frames scheduled but not yet played
    private let lock = NSLock()

    private func set(_ s: State) { DispatchQueue.main.async { self.state = s } }
    private func log(_ s: String) { CallAudio.shared.log("phone audio: " + s) }

    func toggle() { if state == .mac || state == .starting { stop() } else { start() } }

    func start() {
        guard state == .phone || { if case .failed = state { return true }; return false }() else { return }
        gen += 1; let g = gen; set(.starting)
        DispatchQueue.global().async { self.pipeline(g) }
    }

    func shutdownNow() { gen += 1; teardown() }
    func stop() { gen += 1; DispatchQueue.global().async { self.teardown() }; set(.phone) }

    private func pipeline(_ g: Int) {
        let adb = Adb.shared
        guard adb.path != nil else { return set(.failed("adb isn't set up yet. Open “Call audio setup…” once to pair this Mac.")) }
        guard let s = adb.findPhone(log: log, reconnecting: {}) else { return set(.failed("Your phone isn't reachable for wireless debugging.")) }
        guard let jar = Bundle.main.url(forResource: "scrcpy-server", withExtension: "jar") else { return set(.failed("The app is missing its phone helper")) }
        serial = s
        guard adb.run(["-s", s, "push", jar.path, "/data/local/tmp/scrcpy-server.jar"], timeout: 30).status == 0 else { return set(.failed("Could not copy the helper to the phone")) }
        adb.run(["-s", s, "shell", "pkill -f 'scrcpy.Server.*audio=[t]rue'"]) // a leftover capture from an earlier session
        let scid = String(format: "%08x", Int.random(in: 1..<0x7fff_ffff))
        let fw = adb.run(["-s", s, "forward", "tcp:0", "localabstract:scrcpy_" + scid])
        guard fw.status == 0, let pt = Int(fw.output.trimmingCharacters(in: .whitespacesAndNewlines)) else { return set(.failed("adb forward failed")) }
        port = pt
        let p = Process(); p.executableURL = URL(fileURLWithPath: adb.path!)
        p.arguments = ["-s", s, "shell", "CLASSPATH=/data/local/tmp/scrcpy-server.jar app_process / com.genymobile.scrcpy.Server 5.0.1 scid=\(scid) log_level=info tunnel_forward=true video=false audio=true audio_codec=raw control=false cleanup=false"]
        let out = Pipe(); p.standardOutput = out; p.standardError = out
        let up = DispatchSemaphore(value: 0)
        out.fileHandleForReading.readabilityHandler = { h in
            let t = String(data: h.availableData, encoding: .utf8) ?? ""
            if !t.isEmpty { self.log("server: " + t.trimmingCharacters(in: .whitespacesAndNewlines)) }
            if t.contains("Device:") { up.signal() }
        }
        p.terminationHandler = { _ in up.signal() }
        do { try p.run() } catch { return set(.failed("Could not start the phone helper")) }
        server = p
        guard up.wait(timeout: .now() + 15) == .success, p.isRunning else { teardown(); return set(.failed("The phone's helper didn't start")) }
        Thread.sleep(forTimeInterval: 0.3)
        fd = Self.connectLocal(pt); guard fd >= 0 else { teardown(); return set(.failed("Could not connect to the phone")) }
        guard g == gen else { return teardown() }
        read(g)
        if g == gen { teardown(); if state == .starting || state == .mac { set(.phone) } }
    }

    private func exact(_ n: Int) -> [UInt8]? {
        var buf = [UInt8](repeating: 0, count: n), got = 0
        while got < n { let r = buf.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress! + got, n - got) }; if r <= 0 { return nil }; got += r }
        return buf
    }

    private func read(_ g: Int) {
        var tv = timeval(tv_sec: 15, tv_usec: 0); setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        guard let head = exact(1 + 64 + 4) else { log("no header"); return set(.failed("The phone sent no audio. Android 11 or newer is needed, and some apps block capture.")) }
        let codec = head[65...68].reduce(0) { $0 << 8 | Int($1) }
        guard codec == 0x00726177 else { log("codec \(codec)"); return set(.failed("This phone can't share its sound (needs Android 11+).")) }
        tv = timeval(tv_sec: 0, tv_usec: 0); setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        engine.attach(player); engine.connect(player, to: engine.mainMixerNode, format: fmt)
        do { try engine.start() } catch { return set(.failed("Could not start the Mac's audio")) }
        player.play(); queued = 0; set(.mac); log("streaming")
        var n = 0
        while g == gen, Link.shared.connectedName != nil { // the link dropped: the phone plays again by itself once the helper is gone
            guard let h = exact(12) else { break }
            let size = Int(h[8]) << 24 | Int(h[9]) << 16 | Int(h[10]) << 8 | Int(h[11])
            guard size >= 0, size < 1_000_000, let pcm = exact(size) else { break }
            n += 1; if h[0] & 0x80 != 0 || size < 4 { continue } // config packets carry no audio
            play(pcm)
        }
        log("stream ended after \(n) packets")
    }

    /// s16le stereo -> float, scheduled back to back. If the Mac falls more than 400 ms behind (Wi-Fi hiccup), drop the backlog.
    private func play(_ pcm: [UInt8]) {
        let frames = pcm.count / 4
        guard frames > 0, let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(frames)) else { return }
        buf.frameLength = AVAudioFrameCount(frames)
        pcm.withUnsafeBytes { raw in
            let s = raw.bindMemory(to: Int16.self)
            for i in 0..<frames { buf.floatChannelData![0][i] = Float(Int16(littleEndian: s[2 * i])) / 32768; buf.floatChannelData![1][i] = Float(Int16(littleEndian: s[2 * i + 1])) / 32768 }
        }
        lock.lock(); let behind = queued; lock.unlock()
        if behind > 19200 { player.stop(); player.play(); lock.lock(); queued = 0; lock.unlock() }
        lock.lock(); queued += frames; lock.unlock()
        player.scheduleBuffer(buf) { [weak self] in self?.lock.lock(); self?.queued -= frames; self?.lock.unlock() }
    }

    private func teardown() {
        if fd >= 0 { shutdown(fd, SHUT_RDWR); close(fd); fd = -1 }
        if player.engine != nil { player.stop(); engine.stop(); engine.detach(player) }
        if let p = server, p.isRunning { p.terminate() }; server = nil
        if let s = serial {
            if let pt = port { Adb.shared.run(["-s", s, "forward", "--remove", "tcp:\(pt)"]) }
            Adb.shared.run(["-s", s, "shell", "pkill -f 'scrcpy.Server.*audio=[t]rue'"]) // the phone un-mutes once the capture ends
        }
        port = nil
    }

    private static func connectLocal(_ port: Int) -> Int32 {
        let sock = socket(AF_INET, SOCK_STREAM, 0); guard sock >= 0 else { return -1 }
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = UInt16(port).bigEndian; a.sin_addr.s_addr = inet_addr("127.0.0.1")
        let rc = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        if rc != 0 { close(sock); return -1 }
        return sock
    }
}
