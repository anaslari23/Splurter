import LocalAuthentication
import SwiftUI

/// The virtual phone's own idle behaviour, like a phone left alone: after a minute without use the Mac window dims to an always-on
/// display (clock, waiting notifications); a click then shows a lock screen of its own (swipe up, or Touch ID / password if enabled).
/// It lives entirely on the Mac, over the video, and never touches the real phone's lock.
final class VirtualLock: ObservableObject {
    static let shared = VirtualLock()
    enum State { case on, aod, locked }
    @Published var state = State.on
    @Published var idleEnabled = UserDefaults.standard.object(forKey: "aodIdle") as? Bool ?? true { didSet { UserDefaults.standard.set(idleEnabled, forKey: "aodIdle"); poke() } }
    @Published var needsAuth = UserDefaults.standard.bool(forKey: "lockAuth") { didSet { UserDefaults.standard.set(needsAuth, forKey: "lockAuth") } }
    @Published var hideContent = UserDefaults.standard.object(forKey: "lockHide") as? Bool ?? true { didSet { UserDefaults.standard.set(hideContent, forKey: "lockHide") } }
    static let idleAfter: TimeInterval = 60
    private var last = Date()
    private var timer: Timer?

    func start() {
        state = .on; last = Date(); timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, self.idleEnabled, self.state == .on, FullMirror.shared.phase == .live, FullMirror.shared.mode == .own else { return }
            if Date().timeIntervalSince(self.last) > Self.idleAfter { self.state = .aod }
        }
    }
    func stop() { timer?.invalidate(); timer = nil; state = .on }

    /// Any input. Returns true if the phone should get it (the virtual phone is awake); false if it only woke the overlay.
    @discardableResult func poke() -> Bool {
        last = Date()
        switch state {
        case .on: return true
        case .aod: state = .locked; return false
        case .locked: return false
        }
    }

    func unlock() {
        guard needsAuth else { state = .on; last = Date(); return }
        let ctx = LAContext(); var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { state = .on; last = Date(); return } // no way to authenticate: don't lock the user out
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock your phone in Splurter") { ok, _ in
            DispatchQueue.main.async { if ok { self.state = .on; self.last = Date() } }
        }
    }
}

struct IdleOverlay: View {
    @ObservedObject var lock = VirtualLock.shared
    @ObservedObject var link = Link.shared
    var body: some View {
        ZStack {
            switch lock.state {
            case .on: EmptyView()
            case .aod:
                ZStack {
                    Color.black
                    VStack(spacing: 6) {
                        clock(size: 64, weight: .thin).foregroundStyle(.white.opacity(0.7))
                        date.foregroundStyle(.white.opacity(0.5))
                        if !link.shade.isEmpty {
                            HStack(spacing: 8) { ForEach(link.shade.prefix(6)) { n in Group { if let i = NSImage(contentsOf: Notifier.iconURL(n.pkg)) { Image(nsImage: i).resizable() } else { Image(systemName: "bell.fill") } }.frame(width: 22, height: 22).opacity(0.7) } }.padding(.top, 10)
                        }
                    }
                }.contentShape(Rectangle()).onTapGesture { lock.poke() }
            case .locked:
                ZStack {
                    LinearGradient(colors: [Color(red: 0.03, green: 0.04, blue: 0.1), Color(red: 0.2, green: 0.15, blue: 0.4)], startPoint: .top, endPoint: .bottom)
                    VStack(spacing: 6) {
                        Spacer().frame(height: 60)
                        clock(size: 80, weight: .light).foregroundStyle(.white)
                        date.foregroundStyle(.white.opacity(0.85))
                        VStack(spacing: 6) {
                            ForEach(link.shade.prefix(3)) { n in
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(n.app).font(.caption2).foregroundStyle(.white.opacity(0.6))
                                    if !lock.hideContent { Text(n.title).font(.callout.weight(.semibold)).lineLimit(1); if !n.text.isEmpty { Text(n.text).font(.caption).lineLimit(1).foregroundStyle(.white.opacity(0.7)) } }
                                    else { Text("Notification").font(.callout).foregroundStyle(.white.opacity(0.8)) }
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(10).background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                            }
                        }.padding(.horizontal, 16).padding(.top, 20)
                        Spacer()
                        Button { lock.unlock() } label: { Label(lock.needsAuth ? "Unlock with Touch ID" : "Swipe up to unlock", systemImage: lock.needsAuth ? "touchid" : "chevron.up").foregroundStyle(.white.opacity(0.85)) }
                            .buttonStyle(.plain).padding(.bottom, 26)
                    }.foregroundStyle(.white)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 30).onEnded { if $0.translation.height < -60 { lock.unlock() } })
            }
        }
        .animation(.easeInOut(duration: 0.25), value: lock.state)
    }
    private func clock(size: CGFloat, weight: Font.Weight) -> some View {
        TimelineView(.periodic(from: .now, by: 10)) { c in Text(c.date, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute()).font(.system(size: size, weight: weight)) }
    }
    private var date: some View { TimelineView(.periodic(from: .now, by: 60)) { c in Text(c.date, format: .dateTime.weekday(.wide).day().month(.wide)).font(.system(size: 15)) } }
}
