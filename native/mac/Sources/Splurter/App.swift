import ServiceManagement
import SwiftUI

@main
struct SplurterApp: App {
    @ObservedObject private var link = Link.shared

    init() {
        NSApplication.shared.setActivationPolicy(.accessory) // menu-bar only, no Dock icon
        Notifier.shared.setup()
        Link.shared.start()
        // Quitting mid-call or mid-mirror must not leave helpers running on the phone (a call helper keeps the phone's mic muted).
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            CallAudio.shared.shutdownNow(); PhoneAudio.shared.shutdownNow(); FullMirror.shared.shutdownNow()
        }
    }

    var body: some Scene {
        MenuBarExtra("Splurter", systemImage: link.connectedName == nil ? "iphone.slash" : "iphone.radiowaves.left.and.right") {
            MenuView(link: link)
        }
        .menuBarExtraStyle(.window)

        Window("Phone screen", id: "mirror") { MirrorView() }
            .defaultSize(width: 340, height: 740)

        Window("Phone", id: "phone") { FullMirrorView() }
            .windowStyle(.hiddenTitleBar)
            .defaultLaunchBehavior(ProcessInfo.processInfo.environment["SPLURTER_OPEN_PHONE"] != nil ? .presented : .suppressed) // developer hook: open the phone window at launch
            .defaultSize(width: 330, height: 760)

        Window("Call audio setup", id: "callaudio") { CallAudioSetupView() }
            .windowResizability(.contentSize)

        // First run: open straight to pairing. Afterwards it's only opened from the menu.
        Window("Welcome to Splurter", id: "welcome") { WelcomeView(link: link) }
            .windowResizability(.contentSize)
            .defaultLaunchBehavior(link.devices.isEmpty ? .presented : .suppressed)
    }
}

// MARK: - Menu-bar popover

struct MenuView: View {
    @ObservedObject var link: Link
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var callAudio = CallAudio.shared
    @ObservedObject private var audioOut = PhoneAudio.shared
    @ObservedObject private var fm = FullMirror.shared
    @AppStorage("allowRemote") private var allowRemote = true
    @State private var showDial = false
    @State private var showSettings = false
    @State private var selectedPlayer = ""
    @State private var number = ""
    @State private var message = ""

    private var connected: Bool { link.connectedName != nil }
    private var phoneName: String { link.connectedName ?? link.devices.first?.name ?? "No phone paired" }

    /// The popover is as tall as its content, but never taller than the screen: if the content is taller (a call card and the dial form
    /// together, say) it scrolls. The content's height is measured because a ScrollView or ViewThatFits would take all the height offered.
    private var maxHeight: CGFloat { (NSScreen.main?.visibleFrame.height ?? 800) - 70 }
    @State private var contentH: CGFloat = 480

    var body: some View {
        let page = Group { if showSettings { settingsPage } else { mainPage } }.padding(14).frame(width: 372)
        return ScrollView { page.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentH = $0 } }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
            .frame(width: 372, height: min(contentH, maxHeight))
            .background(M3.surface)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .background(RoundWindow())
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: showSettings)
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: showDial)
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in // drop files anywhere on the popover to send
                for p in providers { _ = p.loadObject(ofClass: URL.self) { u, _ in if let u { link.sendFile(u) } } }
                return true
            }
    }

    private var mainPage: some View {
        VStack(spacing: 10) {
            header
            if link.devices.isEmpty {
                emptyState
            } else {
                if let c = link.call { callCard(c) }
                if connected, !link.players.isEmpty { mediaCard } // no player: no card, so no blank gap that comes and goes
                actions
                if showDial { dialForm }
                if let t = link.transfer { Label(t, systemImage: "arrow.up.arrow.down.circle").font(.caption).foregroundStyle(M3.text3) }
                activity
            }
            bottomBar
        }
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "iphone.gen3").font(.system(size: 22, weight: .medium))
                .foregroundStyle(connected ? M3.onPrimaryContainer : M3.text3)
                .frame(width: 48, height: 48)
                .background(connected ? M3.primaryContainer : M3.containerHigh, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(phoneName).font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(M3.text).lineLimit(1)
                    if connected, link.status.battery >= 0 { // the phone's battery
                        HStack(spacing: 3) {
                            Image(systemName: link.status.charging ? "bolt.fill" : link.status.battery < 20 ? "battery.25percent" : "battery.75percent").font(.system(size: 10, weight: .bold))
                            Text("\(link.status.battery)%").font(.system(size: 11, weight: .bold, design: .rounded))
                        }.foregroundStyle(link.status.battery < 20 && !link.status.charging ? M3.danger : M3.onSuccessContainer)
                        .padding(.horizontal, 7).padding(.vertical, 3).background(M3.successContainer, in: Capsule()).fixedSize()
                    }
                }
                HStack(spacing: 5) {
                    Image(systemName: connected ? "lock.fill" : "dot.radiowaves.left.and.right").font(.system(size: 9, weight: .bold))
                    Text(connected ? "Connected, encrypted" : link.devices.isEmpty ? "Pair your phone to start" : "Looking for your phone…").font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(connected ? M3.onSuccessContainer : M3.onTertiaryContainer)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(connected ? M3.successContainer : M3.tertiaryContainer, in: Capsule())
            }
            Spacer(minLength: 0)
            if let d = link.devices.first {
                Menu {
                    Button("Pair another phone") { openPairing() }
                    Button("Forget \(d.name)", role: .destructive) { link.forget(d.id) }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).foregroundStyle(M3.text)
                        .frame(width: 38, height: 38).background(M3.containerHigh, in: Circle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            }
        }.padding(.horizontal, 4).padding(.top, 2)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "qrcode.viewfinder").font(.system(size: 30, weight: .medium)).foregroundStyle(M3.onPrimaryContainer)
                .frame(width: 72, height: 72).background(M3.primaryContainer, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            Text("Scan once, stay connected").font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(M3.text)
            Text("Pair your Android phone with a QR code. No account, no cloud.").font(.system(size: 13)).foregroundStyle(M3.text2).multilineTextAlignment(.center)
            Button { openPairing() } label: {
                Text("Pair a phone").font(.system(size: 14, weight: .semibold)).foregroundStyle(M3.onPrimary).padding(.horizontal, 24).padding(.vertical, 11).background(M3.primary, in: Capsule())
            }.buttonStyle(PressStyle())
        }.frame(maxWidth: .infinity).padding(22).background(M3.container, in: RoundedRectangle(cornerRadius: M3.radius, style: .continuous))
    }

    // MARK: media

    private var mediaCard: some View {
        let list = link.players
        let m = list.first { $0.id == selectedPlayer } ?? list.first
        return VStack(spacing: 10) {
            if let m {
                HStack(spacing: 12) {
                    Group {
                        if let a = m.art { Image(nsImage: a).resizable().scaledToFill() }
                        else { Image(systemName: "music.note").font(.system(size: 20)).foregroundStyle(M3.text3) }
                    }.frame(width: 56, height: 56).background(M3.containerHigh).clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(m.title.isEmpty ? "Unknown" : m.title).font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(M3.text).lineLimit(1)
                        HStack(spacing: 6) {
                            Text(m.artist).font(.system(size: 12)).foregroundStyle(M3.text2).lineLimit(1)
                            Text(m.app).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(M3.onSecondaryContainer).lineLimit(1)
                                .padding(.horizontal, 7).padding(.vertical, 2.5).background(M3.secondaryContainer, in: Capsule())
                        }
                    }
                    Spacer(minLength: 0)
                    if list.count > 1, let i = list.firstIndex(where: { $0.id == m.id }) { // switch between players like Android's media output
                        HStack(spacing: 4) {
                            IconButton(icon: "chevron.left", size: 24) { selectedPlayer = list[(i + list.count - 1) % list.count].id }
                            IconButton(icon: "chevron.right", size: 24) { selectedPlayer = list[(i + 1) % list.count].id }
                        }
                    }
                }
                if m.dur > 0 { WaveSeek(m: m) { t in
                    link.mediaCmd("seek", pkg: m.id, pos: t)
                    if let i = link.players.firstIndex(where: { $0.id == m.id }) { link.players[i].pos = t; link.players[i].stamp = Date() } // optimistic
                } }
                HStack(spacing: 8) {
                    IconButton(icon: "backward.fill", size: 40) { link.mediaCmd("prev", pkg: m.id) }
                    Button { link.mediaCmd(m.playing ? "pause" : "play", pkg: m.id) } label: {
                        Image(systemName: m.playing ? "pause.fill" : "play.fill").font(.system(size: 20, weight: .bold)).foregroundStyle(M3.onPrimary)
                            .frame(width: 64, height: 48)
                            .background(M3.primary, in: RoundedRectangle(cornerRadius: m.playing ? 16 : 24, style: .continuous)) // squarer while playing, rounder when paused
                    }.buttonStyle(PressStyle()).animation(.spring(response: 0.35, dampingFraction: 0.6), value: m.playing)
                    IconButton(icon: "forward.fill", size: 40) { link.mediaCmd("next", pkg: m.id) }
                    if fm.advanced {
                        IconButton(icon: audioOut.state == .mac ? "laptopcomputer" : "iphone.gen3", size: 36, fill: audioOut.state == .mac ? M3.primaryContainer : M3.containerHigh,
                                   ink: audioOut.state == .mac ? M3.onPrimaryContainer : M3.text) { audioOut.toggle() } // where the phone's sound plays: the phone (default) or this Mac
                            .help(audioOut.state == .mac ? "Playing on this Mac. Click to play on the phone again." : "Playing on the phone. Click to play its sound on this Mac.")
                    }
                    PillSlider(value: Binding(get: { link.volume }, set: { link.setVolume($0) }), icon: link.volume == 0 ? "speaker.slash.fill" : link.volume < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.3.fill")
                }
            }
            if case .failed(let e) = audioOut.state { Text(e).font(.caption2).foregroundStyle(M3.danger).frame(maxWidth: .infinity, alignment: .leading) }
            if audioOut.state == .starting { Text("Starting…").font(.caption2).foregroundStyle(M3.text3).frame(maxWidth: .infinity, alignment: .leading) }
        }
        .padding(14).background(M3.container, in: RoundedRectangle(cornerRadius: M3.radius, style: .continuous))
    }

    // MARK: call

    private func callCard(_ c: Link.Call) -> some View {
        let who = c.name.isEmpty ? c.number : c.name
        return VStack(spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "phone.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(M3.successContainer)
                    .frame(width: 44, height: 44).background(M3.onSuccessContainer, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(who.isEmpty ? "Unknown caller" : who).font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(M3.onSuccessContainer)
                    Text(c.state == "ringing" ? "Incoming call" : callAudio.phase == .live ? "On call, talking through your Mac" : "On call, voice is on your phone")
                        .font(.system(size: 12)).foregroundStyle(M3.onSuccessContainer.opacity(0.75))
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                if c.state == "ringing" {
                    pill("Answer", fill: M3.onSuccessContainer, ink: M3.successContainer) { link.sendMessage(["t": "call_answer"]) }
                }
                pill(c.state == "ringing" ? "Decline" : "End call", fill: M3.danger.opacity(0.18), ink: M3.danger) { link.sendMessage(["t": "call_end"]) }
            }.frame(maxWidth: .infinity, alignment: .trailing)
            if c.state == "offhook", fm.advanced { callAudioRow }
        }
        .padding(16).background(M3.successContainer, in: RoundedRectangle(cornerRadius: M3.radius, style: .continuous))
    }

    private func pill(_ title: String, fill: Color, ink: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink).padding(.horizontal, 18).padding(.vertical, 9).background(fill, in: Capsule()) }.buttonStyle(PressStyle())
    }

    @ViewBuilder private var callAudioRow: some View {
        VStack(spacing: 6) { callAudioControls
            if let tip = callAudio.routeAdvice(), callAudio.phase == .idle || callAudio.phase == .live {
                Text(tip).font(.caption2).foregroundStyle(M3.onSuccessContainer.opacity(0.75)).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            } }
    }

    @ViewBuilder private var callAudioControls: some View {
        switch callAudio.phase {
        case .idle:
            pill("Use Mac audio", fill: M3.onSuccessContainer, ink: M3.successContainer) { callAudio.start() }.frame(maxWidth: .infinity, alignment: .leading)
        case .working(let t):
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text(t).font(.caption).foregroundStyle(M3.onSuccessContainer.opacity(0.75)); Spacer() }
        case .live:
            HStack { Label("Live. Wear headphones to avoid echo.", systemImage: "waveform").font(.caption).foregroundStyle(M3.onSuccessContainer); Spacer()
                pill("Stop", fill: M3.danger.opacity(0.18), ink: M3.danger) { callAudio.stop() } }
        case .needsSetup(let why):
            VStack(alignment: .leading, spacing: 6) {
                Text(why).font(.caption).foregroundStyle(M3.onSuccessContainer.opacity(0.75))
                pill("Set up call audio…", fill: M3.onSuccessContainer, ink: M3.successContainer) { openWindow(id: "callaudio"); NSApp.activate(ignoringOtherApps: true) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        case .failed(let why):
            VStack(alignment: .leading, spacing: 6) {
                Text(why).font(.caption).foregroundStyle(M3.danger).fixedSize(horizontal: false, vertical: true)
                HStack { pill("Try again", fill: M3.onSuccessContainer, ink: M3.successContainer) { callAudio.stop(); callAudio.start() }
                    pill("Set up…", fill: M3.containerHigh, ink: M3.text) { openWindow(id: "callaudio"); NSApp.activate(ignoringOtherApps: true) } }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: actions

    private var actions: some View {
        let dialInk = showDial ? M3.onPrimaryContainer : M3.onTertiaryContainer
        return HStack(spacing: 8) {
            M3MiniTile(icon: "rectangle.on.rectangle", label: "Mirror", enabled: connected, fill: M3.primary, ink: M3.onPrimary,
                       chip: M3.onPrimary.opacity(0.2), chipInk: M3.onPrimary, radius: 28) { openWindow(id: "phone"); NSApp.activate(ignoringOtherApps: true) }
            M3MiniTile(icon: "doc.badge.plus", label: "Send file", enabled: connected, fill: M3.secondaryContainer, ink: M3.onSecondaryContainer,
                       chip: M3.onSecondaryContainer.opacity(0.12), chipInk: M3.onSecondaryContainer) {
                let p = NSOpenPanel(); p.canChooseFiles = true; p.allowsMultipleSelection = true
                if p.runModal() == .OK { p.urls.forEach(link.sendFile) }
            }
            M3MiniTile(icon: "phone.arrow.up.right", label: "Call/text", enabled: connected, fill: showDial ? M3.primaryContainer : M3.tertiaryContainer, ink: dialInk,
                       chip: dialInk.opacity(0.12), chipInk: dialInk) { showDial.toggle() }
            M3MiniTile(icon: "qrcode", label: "Pair", enabled: true, radius: 28) { openPairing() }
        }
    }

    private var dialForm: some View {
        VStack(spacing: 8) {
            field("Phone number", text: $number)
            field("Message (optional)", text: $message)
            HStack(spacing: 8) {
                pill("Call", fill: number.isEmpty ? M3.containerHigh : M3.primary, ink: number.isEmpty ? M3.text3 : M3.onPrimary) { if !number.isEmpty { link.sendMessage(["t": "dial", "number": number]) } }
                pill("Send text", fill: M3.secondaryContainer, ink: M3.onSecondaryContainer) {
                    if !number.isEmpty, !message.isEmpty { link.sendMessage(["t": "sms_send", "to": number, "text": message]); message = "" }
                }
                Spacer()
            }
        }.padding(14).background(M3.container, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func field(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text).textFieldStyle(.plain).font(.system(size: 14)).padding(.horizontal, 14).padding(.vertical, 10)
            .background(M3.containerHigh, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: recent

    private var activity: some View {
        VStack(spacing: 0) {
            if link.activity.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "clock").font(.system(size: 12, weight: .semibold)).foregroundStyle(M3.text3).frame(width: 30)
                    Text("Copy something, share a file or get a notification. It shows up here.").font(.system(size: 12)).foregroundStyle(M3.text3).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }.padding(.horizontal, 14).padding(.vertical, 12)
            }
            ForEach(Array(link.activity.suffix(3).reversed())) { e in
                HStack(spacing: 10) {
                    Image(systemName: e.icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(M3.onSecondaryContainer)
                        .frame(width: 28, height: 28).background(M3.secondaryContainer, in: Circle())
                    Text(e.text).font(.system(size: 13)).foregroundStyle(M3.text).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(e.time, style: .time).font(.system(size: 11)).foregroundStyle(M3.text3)
                }.padding(.horizontal, 14).padding(.vertical, 6)
            }
        }.padding(.vertical, link.activity.isEmpty ? 0 : 4).background(M3.container, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: settings

    private var bottomBar: some View {
        HStack {
            Button { showSettings = true } label: {
                HStack(spacing: 7) {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 12, weight: .semibold))
                    Text("Settings").font(.system(size: 13, weight: .semibold, design: .rounded))
                }.foregroundStyle(M3.text).padding(.horizontal, 14).padding(.vertical, 8).background(M3.container, in: Capsule())
            }.buttonStyle(PressStyle())
            Spacer()
            Button { NSApp.terminate(nil) } label: {
                Text("Quit").font(.system(size: 13, weight: .semibold)).foregroundStyle(M3.text2).padding(.horizontal, 16).padding(.vertical, 8).background(M3.containerHigh, in: Capsule())
            }.buttonStyle(PressStyle())
        }
    }

    /// Settings replace the main page (with a back button) instead of growing it, so the popover never gets taller than the main page.
    private var settingsPage: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                IconButton(icon: "chevron.left", size: 36) { showSettings = false }
                Text("Settings").font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(M3.text)
                Spacer()
            }
            VStack(spacing: 16) {
                SettingRow(title: "Open at login", detail: "Start Splurter when you sign in.", isOn: Binding(
                    get: { SMAppService.mainApp.status == .enabled },
                    set: { on in try? (on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()) }))
                SettingRow(title: "Share clipboard", detail: "Text you copy here goes to the phone. Password-manager copies and files never do.", isOn: $link.shareClipboard)
                SettingRow(title: "Phone widget controls", detail: "Lets the phone's widget lock, sleep and ring this Mac.", isOn: $allowRemote)
                SettingRow(title: "Advanced", detail: "Separate phone screen, call audio and phone sound on this Mac. Needs Wireless debugging.",
                           isOn: Binding(get: { fm.advanced }, set: { fm.setAdvanced($0) }))
                if fm.advanced {
                    Button { openWindow(id: "callaudio"); NSApp.activate(ignoringOtherApps: true) } label: {
                        Text("Call audio setup…").font(.system(size: 12, weight: .semibold)).foregroundStyle(M3.primary)
                    }.buttonStyle(.plain).frame(maxWidth: .infinity, alignment: .leading)
                }
            }.padding(16).background(M3.container, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }

    private func openPairing() { openWindow(id: "welcome"); NSApp.activate(ignoringOtherApps: true) }
}

// MARK: - Pairing window

struct WelcomeView: View {
    @ObservedObject var link: Link
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "iphone.radiowaves.left.and.right").font(.system(size: 42)).foregroundStyle(.tint)
            VStack(spacing: 6) {
                Text(link.connectedName == nil ? "Pair your Android phone" : "You're connected").font(.largeTitle.bold())
                Text(link.connectedName == nil ? "Scan once. It reconnects by itself from then on." : "Paired with \(link.connectedName ?? "")")
                    .foregroundStyle(.secondary)
            }
            if link.connectedName == nil {
                if let qr = link.qr {
                    Image(nsImage: qr).interpolation(.none).resizable().frame(width: 220, height: 220)
                        .padding(14).background(.white, in: RoundedRectangle(cornerRadius: 16))
                        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                } else { ProgressView().frame(width: 220, height: 220) }
                VStack(alignment: .leading, spacing: 10) {
                    step(1, "Install and open Splurter on your phone")
                    step(2, "Tap “Scan QR code”")
                    step(3, "Point the camera at this code")
                }
            } else {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 64)).foregroundStyle(.green)
                Text("Notifications, clipboard, files, calls and texts are ready.").font(.callout).foregroundStyle(.secondary)
                Button("Done") { dismissWindow(id: "welcome") }.buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .padding(36).frame(width: 440)
        .onAppear { link.pairing = true; NSApp.activate(ignoringOtherApps: true) }
        .onDisappear { link.pairing = false }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(spacing: 10) {
            Text("\(n)").font(.caption.bold()).foregroundStyle(.white).frame(width: 20, height: 20).background(.tint, in: Circle())
            Text(text).font(.callout)
        }
    }
}

/// The menu-bar window itself has square corners: make it transparent and let the clipped content show through, shadow included.
struct RoundWindow: NSViewRepresentable {
    /// The system puts its own rim back whenever the window is resized or shown again (opening Settings changes the height), so this reruns each time.
    final class V: NSView {
        private var obs: [NSObjectProtocol] = []
        override func viewDidMoveToWindow() {
            obs.forEach(NotificationCenter.default.removeObserver); obs = []
            guard let w = window else { return }
            for n in [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification, NSWindow.didUpdateNotification] {
                obs.append(NotificationCenter.default.addObserver(forName: n, object: w, queue: .main) { [weak self] _ in self?.round() })
            }
            DispatchQueue.main.async { self.round() }
        }
        func round() {
            guard let w = window else { return }
            w.isOpaque = false; w.backgroundColor = .clear
            var x: NSView? = self
            while let y = x {
                y.wantsLayer = true
                if let l = y.layer, l.cornerRadius != 26 || l.borderWidth != 0 { l.cornerRadius = 26; l.cornerCurve = .continuous; l.masksToBounds = true; l.borderWidth = 0; l.backgroundColor = .clear; w.invalidateShadow() }
                x = y.superview
            }
        }
        deinit { obs.forEach(NotificationCenter.default.removeObserver) }
    }
    func makeNSView(context: Context) -> NSView { V() }
    func updateNSView(_ v: NSView, context: Context) { (v as? V)?.round() }
}
