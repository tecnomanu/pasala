import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers
import PasalaCore
import PasalaKit

// MARK: - Shape

struct NotchShape: Shape {
    var ear: CGFloat
    var bottom: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(ear, bottom) }
        set { ear = newValue.first; bottom = newValue.second }
    }
    func path(in r: CGRect) -> Path {
        var p = Path()
        let w = r.width, h = r.height, e = ear, b = min(bottom, (h - e) / 1.2)
        p.move(to: .zero)
        p.addQuadCurve(to: CGPoint(x: e, y: e), control: CGPoint(x: e, y: 0))
        p.addLine(to: CGPoint(x: e, y: h - b))
        p.addQuadCurve(to: CGPoint(x: e + b, y: h), control: CGPoint(x: e, y: h))
        p.addLine(to: CGPoint(x: w - e - b, y: h))
        p.addQuadCurve(to: CGPoint(x: w - e, y: h - b), control: CGPoint(x: w - e, y: h))
        p.addLine(to: CGPoint(x: w - e, y: e))
        p.addQuadCurve(to: CGPoint(x: w, y: 0), control: CGPoint(x: w - e, y: 0))
        p.closeSubpath()
        return p
    }
}

// MARK: - Model

@MainActor
final class NotchModel: ObservableObject {
    enum Mode: Equatable { case idle, open, transfer, transferMini, done, drop, offer, paired, pickText, textArrived }
    static let shared = NotchModel()
    static var current: NotchModel? { shared }
    weak var controller: NotchController?
    /// Text waiting for the person to pick a device (from the Services menu, the island or the menu bar).
    @Published var pendingText: String?
    @Published var textShownUntil: Date?
    /// The person can hide the island and keep using the menu bar icon and the window.
    @Published var islandHidden = Engine.shared.db.setting("island_hidden") == "1" {
        didSet { engine.db.setSetting("island_hidden", islandHidden ? "1" : "0") }
    }
    /// Even when hidden, the island shows up for things that need an answer.
    var mustShow: Bool { mode == .pickText || mode == .offer }

    @Published var hovering = false
    @Published var dragging = false
    @Published var dropTarget: String?
    @Published var showDoneUntil: Date?
    @Published var pairedToastUntil: Date?
    @Published var pinnedOpen = false
    /// The person shrank the island while files are moving; it grows back when they click it or it's all done.
    @Published var transferMinimized = false
    /// The camera housing on MacBooks with a notch, when the island is on that screen. Content goes around it.
    @Published var cameraGap: CGSize?
    @Published private(set) var mode: Mode = .idle
    /// What the closed island says: what just arrived (for 10 minutes) or how many devices are connected.
    @Published private(set) var idleInfo: IdleInfo?
    /// The island's "Lo último que llegó" only shows files received after this.
    @Published private(set) var clearedAt: Date

    struct IdleInfo: Equatable { let text: String; let arrived: Bool; let url: URL?; let mime: String }
    static let freshFor: TimeInterval = 10 * 60

    let engine = Engine.shared
    private var bag = Set<AnyCancellable>()
    private var lastFinished = Set<String>()

    init() {
        clearedAt = Date(timeIntervalSince1970: Double(Engine.shared.db.setting("island_cleared_at") ?? "") ?? 0)
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in Task { @MainActor in self?.recompute() } }
        if ProcessInfo.processInfo.environment["PASALA_ISLAND"] == "open" { pinnedOpen = true }
        if ProcessInfo.processInfo.environment["PASALA_DEMO"] == "transfers" { DemoTransfers.start(engine) }
        engine.$transfers.sink { [weak self] ts in
            guard let self else { return }
            let finished = Set(ts.filter { !$0.isRunning }.map(\.id))
            if !finished.subtracting(self.lastFinished).isEmpty, !self.transferMinimized {
                self.showDoneUntil = .now.addingTimeInterval(5)
                DispatchQueue.main.asyncAfter(deadline: .now() + 5.1) { self.recompute() }
            }
            self.lastFinished = finished
            DispatchQueue.main.async { self.recompute() }
        }.store(in: &bag)
        engine.$offers.sink { [weak self] _ in DispatchQueue.main.async { self?.recompute() } }.store(in: &bag)
        engine.$lastText.compactMap { $0 }.sink { [weak self] _ in
            self?.textShownUntil = .now.addingTimeInterval(8)
            DispatchQueue.main.async { self?.recompute() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8.1) { self?.recompute() }
        }.store(in: &bag)
        $pendingText.sink { [weak self] _ in DispatchQueue.main.async { self?.recompute() } }.store(in: &bag)
        engine.$justPaired.compactMap { $0 }.sink { [weak self] _ in
            self?.pairedToastUntil = .now.addingTimeInterval(4)
            DispatchQueue.main.async { self?.recompute() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.1) { self?.recompute() }
        }.store(in: &bag)
        engine.$recent.sink { [weak self] _ in DispatchQueue.main.async { self?.recompute() } }.store(in: &bag)
        engine.$online.sink { [weak self] _ in DispatchQueue.main.async { self?.recompute() } }.store(in: &bag)
        Publishers.Merge3($hovering.map { _ in () }, $dragging.map { _ in () }, $pinnedOpen.map { _ in () })
            .sink { [weak self] in DispatchQueue.main.async { self?.recompute() } }.store(in: &bag)
    }

    func recompute() {
        let m: Mode
        if dragging { m = .drop }
        else if pendingText != nil { m = .pickText }
        else if !engine.offers.isEmpty { m = .offer }
        else if engine.transfers.contains(where: \.isRunning) { m = transferMinimized ? .transferMini : .transfer }
        else if let u = pairedToastUntil, u > .now { m = .paired }
        else if let u = textShownUntil, u > .now, !hovering { m = .textArrived }
        else if hovering || pinnedOpen { m = .open }
        else if let u = showDoneUntil, u > .now { m = .done }
        else { m = .idle }
        if !engine.transfers.contains(where: \.isRunning) { transferMinimized = false }
        let info = makeIdleInfo()
        if m == .open && mode != .open { engine.refreshSoon() }
        if m != mode || info != idleInfo {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) { mode = m; idleInfo = info }
        }
    }

    /// Closed island: as wide as its text needs (plane + text + dot), never narrower than the bare pill.
    private var idleWidth: CGFloat {
        if let gap = cameraGap {
            let left: CGFloat = 11 + (idleInfo?.arrived == true ? 28 : 0)
            let right: CGFloat = (idleInfo.map { Self.textWidth($0.text) + 8 } ?? 0) + 6
            return Self.wingsWidth(gap: gap.width, left: left, right: right)
        }
        guard let info = idleInfo else { return 190 }
        return Self.pillWidth(info.text, extra: info.arrived ? 28 : 0)
    }

    static func pillWidth(_ text: String, extra: CGFloat) -> CGFloat {
        max(190, textWidth(text) + extra + 104)
    }

    func minimizeTransfer() { transferMinimized = true; recompute() }
    func expandTransfer() { transferMinimized = false; recompute() }

    /// What the shrunk island says while files move: "Recibiendo 2 de 5".
    var miniText: String {
        let group = engine.transferGroup
        let total = group.reduce(0) { $0 + $1.items.count }
        let finished = group.reduce(0) { $0 + $1.items.filter { $0.finished || $0.failed }.count }
        let current = min(total, finished + 1)
        let dirs = Set(group.map { $0.direction == .incoming })
        if dirs == [true] { return String(localized: "Recibiendo \(current) de \(total)") }
        if dirs == [false] { return String(localized: "Mandando \(current) de \(total)") }
        return String(localized: "Pasando \(current) de \(total)")
    }

    func clearRecent() {
        clearedAt = .now
        engine.db.setSetting("island_cleared_at", String(clearedAt.timeIntervalSince1970))
        recompute()
    }

    private func makeIdleInfo() -> IdleInfo? {
        let since = max(clearedAt, .now.addingTimeInterval(-Self.freshFor))
        if let last = engine.recent.first(where: { $0.direction == "in" }), last.createdAt > since {
            if last.mime == Engine.snippetMime {
                return IdleInfo(text: String(localized: "Texto listo para copiar"), arrived: true, url: last.url, mime: last.mime)
            }
            let batch = engine.recent.filter { $0.batch == last.batch }
            return IdleInfo(text: Self.arrivedText(batch), arrived: true, url: last.url, mime: last.mime)
        }
        let n = engine.peers.filter { engine.online.contains($0.id) }.count
        guard n > 0 else { return nil }
        let text = n == 1 ? String(localized: "1 dispositivo conectado") : String(localized: "\(n) dispositivos conectados")
        return IdleInfo(text: text, arrived: false, url: nil, mime: "")
    }

    static func arrivedText(_ files: [FileRecord]) -> String {
        let n = files.count
        let kinds = Set(files.map { Mime.kind($0.mime) })
        if n == 1 {
            switch kinds.first {
            case "image": return String(localized: "Llegó una foto")
            case "video": return String(localized: "Llegó un video")
            default: return String(localized: "Llegó un archivo")
            }
        }
        if kinds == ["image"] { return String(localized: "Llegaron \(n) fotos") }
        if kinds == ["video"] { return String(localized: "Llegaron \(n) videos") }
        return String(localized: "Llegaron \(n) archivos")
    }

    var size: CGSize {
        let s = baseSize
        guard let gap = cameraGap else { return s }
        if mode == .idle || mode == .transferMini { return CGSize(width: s.width, height: max(s.height, gap.height)) }
        // Open panels start below the camera.
        return CGSize(width: max(s.width, gap.width + 120), height: s.height + gap.height - 6)
    }

    /// Top padding of an open panel: below the camera when there is one.
    var contentTop: CGFloat { cameraGap.map { $0.height + 6 } ?? 12 }

    /// A closed pill on a notched screen: one side left of the camera, the other right, centered on it.
    static func wingsWidth(gap: CGFloat, left: CGFloat, right: CGFloat) -> CGFloat {
        gap + 2 * (max(left, right) + 26)
    }

    static func textWidth(_ text: String) -> CGFloat {
        let base = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 11.5) } ?? base
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    private var baseSize: CGSize {
        switch mode {
        case .idle: return CGSize(width: idleWidth, height: 34)
        case .open: return CGSize(width: 620, height: 218)
        case .transfer, .done:
            let lines = CGFloat(min(engine.transferGroup.count, TransferPanel.maxLines))
            return CGSize(width: 560, height: 184 + 20 * lines)
        case .transferMini:
            if let gap = cameraGap { return CGSize(width: Self.wingsWidth(gap: gap.width, left: 11 + 8 + 15, right: Self.textWidth(miniText) + 8 + 9), height: 34) }
            return CGSize(width: Self.pillWidth(miniText, extra: 48), height: 34)
        case .drop: return CGSize(width: 600, height: 196)
        case .offer: return CGSize(width: 520, height: 150)
        case .paired: return CGSize(width: 440, height: 96)
        case .pickText: return CGSize(width: 600, height: 200)
        case .textArrived: return CGSize(width: 540, height: 178)
        }
    }
}

// MARK: - Panel

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class NotchController {
    let model = NotchModel.shared
    private var panel: NotchPanel!
    private var monitors: [Any] = []
    private var dragChangeCount = NSPasteboard(name: .drag).changeCount
    private var leaveWork: DispatchWorkItem?
    static let canvas = CGSize(width: 760, height: 330)

    func install() {
        model.controller = self
        Publishers.CombineLatest(model.$islandHidden, model.$mode).receive(on: DispatchQueue.main).sink { [weak self] _, _ in
            guard let self, let panel = self.panel else { return }
            if !self.model.islandHidden || self.model.mustShow { panel.orderFrontRegardless() } else { panel.orderOut(nil) }
        }.store(in: &bag)
        panel = NotchPanel(contentRect: NSRect(origin: .zero, size: Self.canvas),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.ignoresMouseEvents = true
        let host = NSHostingView(rootView: NotchRoot(model: model).environmentObject(Engine.shared))
        host.frame = NSRect(origin: .zero, size: Self.canvas)
        panel.contentView = host
        position()
        panel.orderFrontRegardless()
        if model.islandHidden { panel.orderOut(nil) }

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.position() }
        }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] e in
            Task { @MainActor in self?.handle(e) }
        } as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] e in
            // While moving the island, its own clicks and drags don't reach the buttons underneath.
            let swallow = MainActor.assumeIsolated { self?.moving ?? false } && e.type != .leftMouseUp
            Task { @MainActor in self?.handle(e) }
            return swallow ? nil : e
        } as Any)
    }

    /// The screen the person put the island on (remembered by display id), else the main one.
    private var screen: NSScreen {
        // Debug/demo: PASALA_ISLAND_SCREEN=<part of the display name> puts the island on that display.
        if let want = ProcessInfo.processInfo.environment["PASALA_ISLAND_SCREEN"],
           let s = NSScreen.screens.first(where: { $0.localizedName.localizedCaseInsensitiveContains(want) }) { return s }
        if let id = Engine.shared.db.setting("island_screen").flatMap(UInt32.init),
           let s = NSScreen.screens.first(where: { $0.displayID == id }) { return s }
        return NSScreen.screens.first ?? NSScreen.main!
    }

    // MARK: moving the island between screens (long press + drag)

    private var bag = Set<AnyCancellable>()
    private var ghost: NSPanel?
    private var ghostTarget: NSScreen?

    func moveChanged() {
        let p = NSEvent.mouseLocation
        if ghost == nil {
            let g = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 210, height: 34), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
            g.isOpaque = false; g.backgroundColor = .clear; g.hasShadow = false; g.ignoresMouseEvents = true
            g.level = panel.level
            g.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            g.contentView = NSHostingView(rootView: GhostIsland())
            g.orderFrontRegardless()
            ghost = g
            panel.alphaValue = 0.35
        }
        // Near the top edge of a screen, the shadow snaps to where the island would sit there.
        let over = NSScreen.screens.first { $0.frame.contains(p) } ?? screen
        if p.y > over.frame.maxY - 120 {
            ghostTarget = over
            ghost?.setFrameOrigin(NSPoint(x: over.frame.midX - 105, y: over.frame.maxY - 34))
        } else {
            ghostTarget = nil
            ghost?.setFrameOrigin(NSPoint(x: p.x - 105, y: p.y - 17))
        }
    }

    func moveEnded() {
        let target = ghostTarget ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        ghost?.orderOut(nil); ghost = nil; ghostTarget = nil
        panel.alphaValue = 1
        if let target, let id = target.displayID { Engine.shared.db.setSetting("island_screen", String(id)) }
        model.hovering = false
        position()
    }

    private func position() {
        model.cameraGap = Self.cameraGap(on: screen)
        let f = screen.frame
        panel.setFrameOrigin(NSPoint(x: f.midX - Self.canvas.width / 2, y: f.maxY - Self.canvas.height))
    }

    /// Size of the camera housing at the top of this screen, or nil when it has none.
    /// Debug: PASALA_FAKE_NOTCH=1 pretends there is one (and draws it) on any screen.
    static func cameraGap(on s: NSScreen) -> CGSize? {
        if ProcessInfo.processInfo.environment["PASALA_FAKE_NOTCH"] == "1" { return CGSize(width: 200, height: 32) }
        guard s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea else { return nil }
        let w = s.frame.width - l.width - r.width
        return w > 0 ? CGSize(width: w, height: s.safeAreaInsets.top) : nil
    }

    /// Island rect in screen coordinates.
    private var islandRect: NSRect {
        let f = screen.frame, s = model.size
        return NSRect(x: f.midX - s.width / 2, y: f.maxY - s.height, width: s.width, height: s.height)
    }

    // Long press on the island (0.45 s without moving), then drag: moves it to another screen.
    private var pressStart: NSPoint?
    private(set) var moving = false

    private func handle(_ e: NSEvent) {
        let p = NSEvent.mouseLocation
        switch e.type {
        case .leftMouseDown where islandRect.contains(p):
            pressStart = p
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                guard let self, let start = self.pressStart, NSEvent.pressedMouseButtons & 1 == 1,
                      hypot(NSEvent.mouseLocation.x - start.x, NSEvent.mouseLocation.y - start.y) < 6 else { return }
                self.moving = true
                self.moveChanged()
            }
            return
        case .leftMouseDragged where moving:
            moveChanged()
            return
        case .leftMouseUp where moving:
            moving = false; pressStart = nil
            moveEnded()
            return
        case .leftMouseDragged:
            let pb = NSPasteboard(name: .drag)
            if pb.changeCount != dragChangeCount,
               pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
                let near = islandRect.insetBy(dx: -140, dy: -120).contains(p)
                if near && !model.dragging && !Engine.shared.peers.isEmpty { model.dragging = true }
                if model.dragging { panel.ignoresMouseEvents = false }
            }
        case .leftMouseUp:
            pressStart = nil
            dragChangeCount = NSPasteboard(name: .drag).changeCount
            if model.dragging {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    self?.model.dragging = false; self?.model.dropTarget = nil; self?.updateHover()
                }
            }
        default:
            updateHover()
        }
    }

    // The panel only takes the mouse over the island. See HISTORY.md#island-mouse
    private func updateHover() {
        let inside = islandRect.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation)
        panel.ignoresMouseEvents = !(inside || model.dragging || model.mode == .offer)
        if inside {
            leaveWork?.cancel(); leaveWork = nil
            if !model.hovering {
                let w = DispatchWorkItem { [weak self] in
                    guard let self, self.islandRect.contains(NSEvent.mouseLocation) else { return }
                    self.model.hovering = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
            }
        } else if model.hovering && leaveWork == nil {
            let w = DispatchWorkItem { [weak self] in self?.model.hovering = false; self?.leaveWork = nil }
            leaveWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
        }
    }
}

// MARK: - Views

struct NotchRoot: View {
    @ObservedObject var model: NotchModel
    @EnvironmentObject var engine: Engine

    var body: some View {
        VStack(spacing: 0) {
            island
            Spacer(minLength: 0)
        }
        .frame(width: NotchController.canvas.width, height: NotchController.canvas.height)
    }

    var expanded: Bool { model.mode != .idle && model.mode != .transferMini }

    var island: some View {
        let s = model.size
        return ZStack(alignment: .top) {
            NotchShape(ear: expanded ? 14 : 8, bottom: expanded ? 30 : 13)
                .fill(Color.black)
                .shadow(color: expanded ? Theme.violet.opacity(0.35) : .clear, radius: 24, y: 10)
            NotchShape(ear: expanded ? 14 : 8, bottom: expanded ? 30 : 13)
                .stroke(LinearGradient(colors: [.clear, .white.opacity(expanded ? 0.12 : 0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            content
                .padding(.horizontal, expanded ? 30 : 20)
                .padding(.top, expanded ? model.contentTop : 0)
                .frame(width: s.width, height: s.height, alignment: .top)
                .clipShape(NotchShape(ear: expanded ? 14 : 8, bottom: expanded ? 30 : 13))
        }
        .frame(width: s.width, height: s.height)
        .contentShape(NotchShape(ear: 14, bottom: 30))
        .overlay(alignment: .top) {
            if ProcessInfo.processInfo.environment["PASALA_FAKE_NOTCH"] == "1", let gap = model.cameraGap {
                UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10).fill(Color(white: 0.25))
                    .frame(width: gap.width, height: gap.height).allowsHitTesting(false)
            }
        }
        // Double click anywhere on the island (its edge included) opens the window.
        .simultaneousGesture(TapGesture(count: 2).onEnded { Windows.shared.showMain() })

        .contextMenu { IslandMenu(model: model) }
    }

    @ViewBuilder var content: some View {
        switch model.mode {
        case .idle: IdleBar(model: model)
        case .open: OpenPanel(model: model)
        case .transfer, .done: TransferPanel(model: model)
        case .transferMini: MiniTransferBar(model: model)
        case .drop: DropPanel(model: model)
        case .offer: OfferPanel()
        case .paired: PairedToast()
        case .pickText: PickTextPanel(model: model)
        case .textArrived: TextArrivedPanel(model: model)
        }
    }
}

struct IdleBar: View {
    @ObservedObject var model: NotchModel
    @EnvironmentObject var engine: Engine
    @State private var pulse = false
    var body: some View {
        let n = engine.peers.filter { engine.online.contains($0.id) }.count
        let dot = Circle().fill(n > 0 ? Theme.mint : .gray).frame(width: 6, height: 6)
            .shadow(color: n > 0 ? Theme.mint : .clear, radius: pulse ? 5 : 1)
        Group {
            if let gap = model.cameraGap {
                Wings(gap: gap.width) {
                    PlaneGlyph(size: 11)
                    if let info = model.idleInfo, info.arrived { thumb(info) }
                } right: {
                    if let info = model.idleInfo { text(info) }
                    dot
                }
            } else {
                HStack(spacing: 8) {
                    PlaneGlyph(size: 11)
                    Spacer(minLength: 4)
                    if let info = model.idleInfo {
                        if info.arrived { thumb(info) }
                        text(info)
                    }
                    Spacer(minLength: 4)
                    dot
                }
            }
        }
        .frame(height: model.size.height)
        .allowsHitTesting(false)
        .onAppear { withAnimation(.easeInOut(duration: 1.6).repeatForever()) { pulse = true } }
    }

    func thumb(_ info: NotchModel.IdleInfo) -> some View {
        Thumb(url: info.url, mime: info.mime, corner: 5).frame(width: 20, height: 20)
    }

    func text(_ info: NotchModel.IdleInfo) -> some View {
        Text(info.text).font(.system(size: 11.5, weight: .semibold, design: .rounded))
            .foregroundStyle(.white.opacity(0.85)).lineLimit(1)
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
    }
}

/// A closed pill on a notched screen: the left part sits left of the camera, the right part right of it.
struct Wings<L: View, R: View>: View {
    let gap: CGFloat
    @ViewBuilder let left: L
    @ViewBuilder let right: R
    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) { left }.frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: gap)
            HStack(spacing: 8) { right }.frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

struct IslandHeader: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        HStack(spacing: 8) {
            PlaneGlyph(size: 13)
            Text(title).font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(.white)
            if let subtitle { Text(subtitle).font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(Theme.dim) }
            Spacer()
        }
    }
}

struct OpenPanel: View {
    @ObservedObject var model: NotchModel
    @EnvironmentObject var engine: Engine

    var items: [FileRecord] { Array(engine.recent.filter { $0.direction == "in" && $0.createdAt > model.clearedAt }.prefix(5)) }
    var devices: [Peer] { engine.peers.sorted { engine.online.contains($0.id) && !engine.online.contains($1.id) } }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                IslandHeader(title: "Pasala", subtitle: engine.peers.isEmpty ? String(localized: "Sin dispositivos todavía")
                                                                                : String(localized: "Arrastrá archivos acá · doble clic abre Pasala"))
                Button { Windows.shared.showMain() } label: {
                    Image(systemName: "rectangle.expand.vertical").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.dim)
                }.buttonStyle(.plain).help(String(localized: "Abrir Pasala"))
            }
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 7) {
                    label(engine.peers.count > 1 ? String(localized: "DISPOSITIVOS · \(engine.peers.count)") : String(localized: "DISPOSITIVOS"))
                    if engine.peers.isEmpty {
                        Text("Sumá uno con el botón de abajo.").font(.system(size: 12, design: .rounded)).foregroundStyle(Theme.dim)
                    } else {
                        ScrollView(.vertical, showsIndicators: devices.count > 3) {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(devices) { p in
                                    Button { Windows.shared.showSend(to: p.id) } label: {
                                        HStack(spacing: 8) {
                                            DeviceGlyph(platform: p.platform, online: engine.online.contains(p.id), size: 24)
                                            Text(p.name).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.white).lineLimit(1)
                                        }
                                    }.buttonStyle(.plain).help(String(localized: "Mandarle archivos"))
                                }
                            }
                        }
                        .frame(maxHeight: 90)
                    }
                }
                .frame(width: 190, alignment: .leading)

                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        label(String(localized: "LO ÚLTIMO QUE LLEGÓ"))
                        Spacer()
                        if !items.isEmpty {
                            Button { withAnimation(.spring(response: 0.35)) { model.clearRecent() } } label: {
                                Text("Limpiar").font(.system(size: 10.5, weight: .bold, design: .rounded)).foregroundStyle(Theme.dim)
                                    .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(Theme.faint))
                            }.buttonStyle(.plain).help(String(localized: "Vacía esta lista; los archivos no se tocan"))
                        }
                    }
                    if items.isEmpty {
                        Text("Lo que te manden va a aparecer acá.").font(.system(size: 12, design: .rounded)).foregroundStyle(Theme.dim)
                            .frame(height: 64, alignment: .center)
                    } else {
                        HStack(spacing: 8) {
                            ForEach(items) { f in
                                Button { f.mime == Engine.snippetMime ? copyToClipboard(f) : { NSWorkspace.shared.open(f.url) }() } label: {
                                    Thumb(url: f.url, mime: f.mime, corner: 12).frame(width: 64, height: 64)
                                }
                                .buttonStyle(.plain)
                                .help(f.mime == Engine.snippetMime ? String(localized: "Clic para copiar: \(f.name)") : "\(f.name) · \(f.peerName)")
                                .contextMenu {
                                    Button(String(localized: "Copiar")) { copyToClipboard(f) }
                                    Button(String(localized: "Abrir")) { NSWorkspace.shared.open(f.url) }
                                    if f.mime != Engine.snippetMime {
                                        Button(String(localized: "Mostrar en Finder")) { NSWorkspace.shared.activateFileViewerSelecting([f.url]) }
                                    }
                                }
                                .onDrag { NSItemProvider(contentsOf: f.url) ?? NSItemProvider() }
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                            }
                        }
                    }
                }
            }
            .padding(.top, 12)
            Spacer(minLength: 10)
            HStack(spacing: 8) {
                GlowButton(title: String(localized: "Enviar archivos"), icon: "arrow.up.circle.fill") { Windows.shared.showSend(to: nil) }
                GlowButton(title: String(localized: "Abrir carpeta"), icon: "folder.fill", prominent: false) { NSWorkspace.shared.open(engine.inbox) }
                GlowButton(title: String(localized: "Sumar"), icon: "qrcode", prominent: false) { Windows.shared.showPair() }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.bottom, 16)
        .frame(maxHeight: .infinity)
    }

    func label(_ t: String) -> some View {
        Text(t).font(.system(size: 9.5, weight: .heavy, design: .rounded)).foregroundStyle(Theme.dim).tracking(1)
    }
}

extension Engine {
    /// Transfers that overlap in time with what is moving now. The island shows them together,
    /// oldest first, so two phones sending at once read as one arrival.
    var transferGroup: [Transfer] {
        let running = transfers.filter(\.isRunning)
        let anchor: Date
        if let a = running.map(\.startedAt).min() { anchor = a }
        else if let last = transfers.filter({ $0.finishedAt != nil }).max(by: { $0.finishedAt! < $1.finishedAt! }) { anchor = last.startedAt }
        else { return Array(transfers.prefix(1)) }
        return transfers.filter { $0.isRunning || ($0.finishedAt ?? .distantPast) >= anchor }.sorted { $0.startedAt < $1.startedAt }
    }
}

/// Number on a file card and on its device's line when several devices send at once.
struct PeerBadge: View {
    let number: Int
    var size: CGFloat = 16
    static let colors: [Color] = [Theme.violet, Theme.orange, Theme.mint, .cyan]
    var body: some View {
        Text("\(number)")
            .font(.system(size: size * 0.62, weight: .heavy, design: .rounded))
            .foregroundStyle(number % Self.colors.count == 3 ? Color.black : .white)
            .frame(width: size, height: size)
            .background(Circle().fill(Self.colors[(number - 1) % Self.colors.count]))
    }
}

struct TransferPanel: View {
    @ObservedObject var model: NotchModel
    @EnvironmentObject var engine: Engine
    static let maxLines = 3

    var body: some View {
        let group = engine.transferGroup
        let peerIds = group.map(\.peerId).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let multi = peerIds.count > 1
        let items = group.flatMap { t in t.items.enumerated().map { i, it in
            (item: it, peer: peerIds.firstIndex(of: t.peerId)! + 1, cancel: t.isRunning && t.direction == .incoming ? (t.id, i) : nil) } }
        let running = group.contains(where: \.isRunning)
        VStack(alignment: .leading, spacing: 12) {
            if !group.isEmpty {
                let finished = items.filter { $0.item.finished }.count
                HStack(spacing: 8) {
                    IslandHeader(title: headline(group, peers: peerIds.count),
                                 subtitle: String(localized: "\(finished) de \(items.count) · \(formatBytes(group.reduce(0) { $0 + $1.totalBytes }))"))
                    if running {
                        let arriving = group.filter { $0.isRunning && $0.direction == .incoming }
                        if !arriving.isEmpty {
                            Button { for t in arriving { engine.cancelIncoming(t.id) } } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.8))
                                    .frame(width: 26, height: 26)
                                    .background(Circle().fill(Color.white.opacity(0.1)))
                            }
                            .buttonStyle(.plain)
                            .help(String(localized: "Cancelar lo que está llegando"))
                        }
                        Button { model.minimizeTransfer() } label: {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white.opacity(0.8))
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(Color.white.opacity(0.1)))
                        }
                        .buttonStyle(.plain)
                        .help(String(localized: "Minimizar"))
                    } else if group.allSatisfy({ $0.direction == .incoming }) {
                        GlowButton(title: String(localized: "Mostrar"), icon: "folder.fill", prominent: false) {
                            let urls = group.flatMap { $0.items.compactMap(\.url) }
                            if urls.isEmpty { NSWorkspace.shared.open(engine.inbox) } else { NSWorkspace.shared.activateFileViewerSelecting(urls) }
                        }
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(items.enumerated()), id: \.element.item.id) { i, e in
                            FlyingCard(item: e.item, index: i, badge: multi ? e.peer : nil)
                                .contextMenu {
                                    if let c = e.cancel, !e.item.finished, !e.item.failed {
                                        Button(String(localized: "Cancelar este archivo")) { engine.cancelIncoming(c.0, index: c.1) }
                                    }
                                    IslandMenu(model: model)
                                }
                                .transition(.asymmetric(
                                    insertion: .scale(scale: 0.3, anchor: .top).combined(with: .offset(y: -50)).combined(with: .opacity),
                                    removal: .opacity))
                        }
                    }
                    .padding(.vertical, 4)
                    .animation(.spring(response: 0.5, dampingFraction: 0.7), value: items.map(\.item.finished))
                }
                .frame(height: 78)
                GeometryReader { g in
                    let total = group.reduce(Int64(0)) { $0 + $1.totalBytes }
                    let done = group.reduce(Int64(0)) { $0 + $1.doneBytes }
                    let p = total > 0 ? Double(done) / Double(total) : 0
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.faint)
                        Capsule().fill(statusFill(group)).frame(width: max(8, g.size.width * (running ? p : 1)))
                            .animation(.easeOut(duration: 0.3), value: p)
                    }
                }.frame(height: 4)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(group.prefix(Self.maxLines)) { t in
                        TransferLine(transfer: t, badge: multi ? peerIds.firstIndex(of: t.peerId)! + 1 : nil)
                    }
                }
            }
        }
    }

    func headline(_ group: [Transfer], peers: Int) -> String {
        let running = group.contains(where: \.isRunning)
        if group.count == 1, case .failed(let m) = group[0].state { return m }
        let cols = Set(group.map { $0.collection ?? "" })
        let col = cols.count == 1 ? group[0].collection : nil
        let dirs = Set(group.map { $0.direction == .incoming })
        if peers == 1 {
            let name = group[0].peerName
            if dirs == [false] { return running ? String(localized: "Mandando a \(name)") : String(localized: "Listo, ya lo tiene \(name)") }
            if dirs == [true] {
                if running { return col.map { String(localized: "Llegando de \(name) a \($0)") } ?? String(localized: "Llegando de \(name)") }
                return col.map { String(localized: "Llegó de \(name) a \($0)") } ?? String(localized: "Llegó de \(name)")
            }
            return running ? String(localized: "Pasando archivos con \(name)") : String(localized: "Listo")
        }
        if dirs == [true] {
            if running { return col.map { String(localized: "Llegando de \(peers) dispositivos a \($0)") } ?? String(localized: "Llegando de \(peers) dispositivos") }
            return col.map { String(localized: "Llegó de \(peers) dispositivos a \($0)") } ?? String(localized: "Llegó de \(peers) dispositivos")
        }
        if dirs == [false] { return running ? String(localized: "Mandando a \(peers) dispositivos") : String(localized: "Listo, ya lo tienen \(peers) dispositivos") }
        return running ? String(localized: "Pasando archivos con \(peers) dispositivos") : String(localized: "Listo")
    }

    func statusFill(_ group: [Transfer]) -> AnyShapeStyle {
        if group.contains(where: { if case .failed = $0.state { return true }; return false }) { return AnyShapeStyle(Color.red.opacity(0.8)) }
        if !group.contains(where: \.isRunning) { return AnyShapeStyle(Theme.mint) }
        return AnyShapeStyle(Theme.brand)
    }
}

/// One line per device under the bar: which file is moving now and how much of it is there.
struct TransferLine: View {
    let transfer: Transfer
    let badge: Int?

    var body: some View {
        HStack(spacing: 6) {
            if let badge {
                PeerBadge(number: badge, size: 15)
                Text(transfer.peerName).font(.system(size: 11.5, weight: .bold, design: .rounded)).foregroundStyle(.white).lineLimit(1)
                    .fixedSize()
            }
            detail
            Spacer(minLength: 0)
        }
        .frame(height: 16)
    }

    @ViewBuilder var detail: some View {
        let style = Font.system(size: 11.5, weight: .medium, design: .rounded)
        if case .failed(let m) = transfer.state {
            Text(m).font(style).foregroundStyle(.red.opacity(0.9)).lineLimit(1)
        } else if !transfer.isRunning {
            let n = transfer.items.count
            Text(n == 1 ? String(localized: "Listo") : String(localized: "Listo · \(n) archivos")).font(style).foregroundStyle(Theme.mint)
        } else if let cur = transfer.items.first(where: { !$0.finished && !$0.failed }), !cur.name.isEmpty {
            let verb = transfer.direction == .incoming ? String(localized: "Recibiendo") : String(localized: "Mandando")
            if badge == nil { Text(verb).font(style).foregroundStyle(Theme.dim).fixedSize() }
            Text(cur.name).font(style.weight(.semibold)).foregroundStyle(.white.opacity(0.9))
                .lineLimit(1).truncationMode(.middle)
            Text("\(formatBytes(cur.done)) de \(formatBytes(cur.size))").font(style).foregroundStyle(Theme.dim)
                .monospacedDigit().lineLimit(1).fixedSize()
        } else {
            Text(String(localized: "Preparando…")).font(style).foregroundStyle(Theme.dim)
        }
    }
}

/// The island shrunk while files move: a ring and "Recibiendo 2 de 5". A click opens it again.
struct MiniTransferBar: View {
    @ObservedObject var model: NotchModel
    @EnvironmentObject var engine: Engine
    var body: some View {
        let group = engine.transferGroup
        let total = group.reduce(Int64(0)) { $0 + $1.totalBytes }
        let done = group.reduce(Int64(0)) { $0 + $1.doneBytes }
        let ring = ProgressRing(progress: total > 0 ? Double(done) / Double(total) : 0, size: 15, line: 2.5)
        let text = Text(model.miniText).font(.system(size: 11.5, weight: .semibold, design: .rounded))
            .foregroundStyle(.white.opacity(0.85)).lineLimit(1).monospacedDigit()
        let chevron = Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.dim)
        Button { model.expandTransfer() } label: {
            Group {
                if let gap = model.cameraGap {
                    Wings(gap: gap.width) { PlaneGlyph(size: 11); ring } right: { text; chevron }
                } else {
                    HStack(spacing: 8) {
                        PlaneGlyph(size: 11)
                        Spacer(minLength: 4)
                        ring
                        text
                        Spacer(minLength: 4)
                        chevron
                    }
                }
            }
            .frame(height: model.size.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(String(localized: "Mostrar"))
    }
}

struct FlyingCard: View {
    let item: TransferItem
    let index: Int
    var badge: Int? = nil
    @State private var landed = false
    var body: some View {
        ZStack {
            Thumb(url: item.finished ? item.url : nil, mime: item.mime, corner: 14)
                .frame(width: 70, height: 70)
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(item.finished ? Theme.mint.opacity(0.6) : Theme.faint, lineWidth: 1))
            if !item.finished && !item.failed {
                Color.black.opacity(0.35).clipShape(RoundedRectangle(cornerRadius: 14))
                ProgressRing(progress: item.progress, size: 26)
            }
            if item.failed { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red) }
        }
        .overlay(alignment: .topLeading) { if let badge { PeerBadge(number: badge).offset(x: -3, y: -3) } }
        .rotationEffect(.degrees(landed ? 0 : Double((index % 3) - 1) * 9))
        .offset(y: landed ? 0 : -26)
        .scaleEffect(landed ? 1 : 0.6)
        .opacity(landed ? 1 : 0)
        .help(item.name)
        .onAppear {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.62).delay(Double(index) * 0.06)) { landed = true }
        }
    }
}

struct DropPanel: View {
    @ObservedObject var model: NotchModel
    @EnvironmentObject var engine: Engine

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            IslandHeader(title: String(localized: "Soltalo en un dispositivo"))
            HStack(spacing: 12) {
                ForEach(engine.peers.prefix(4)) { p in
                    DropTile(peer: p, online: engine.online.contains(p.id), targeted: model.dropTarget == p.id)
                        .onDrop(of: [.fileURL], isTargeted: Binding(get: { model.dropTarget == p.id },
                                                                    set: { model.dropTarget = $0 ? p.id : (model.dropTarget == p.id ? nil : model.dropTarget) })) { providers in
                            loadURLs(providers) { urls in
                                guard !urls.isEmpty else { return }
                                Task { await engine.send(urls, to: p) }
                            }
                            model.dragging = false
                            return true
                        }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

struct DropTile: View {
    let peer: Peer
    let online: Bool
    let targeted: Bool
    var body: some View {
        VStack(spacing: 8) {
            DeviceGlyph(platform: peer.platform, online: online, size: 40)
            Text(peer.name).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.white).lineLimit(1)
        }
        .frame(width: 124, height: 106)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(targeted ? Theme.violet.opacity(0.25) : Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(targeted ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(Theme.faint), style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: targeted ? [] : [5, 4])))
        .scaleEffect(targeted ? 1.07 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: targeted)
    }
}

struct OfferPanel: View {
    @EnvironmentObject var engine: Engine
    var body: some View {
        if let o = engine.offers.first {
            VStack(alignment: .leading, spacing: 14) {
                IslandHeader(title: o.files.count == 1 ? String(localized: "\(o.peerName) te quiere mandar un archivo") : String(localized: "\(o.peerName) te quiere mandar \(o.files.count) archivos"),
                             subtitle: formatBytes(o.totalBytes))
                Text(o.files.prefix(3).map(\.name).joined(separator: " · ") + (o.files.count > 3 ? " …" : ""))
                    .font(.system(size: 12, design: .rounded)).foregroundStyle(Theme.dim).lineLimit(1)
                HStack(spacing: 8) {
                    GlowButton(title: "Aceptar", icon: "checkmark") { engine.answerOffer(o.id, accept: true) }
                    GlowButton(title: "Rechazar", prominent: false) { engine.answerOffer(o.id, accept: false) }
                    Spacer()
                }
            }
        }
    }
}

struct PairedToast: View {
    @EnvironmentObject var engine: Engine
    var body: some View {
        HStack(spacing: 12) {
            DeviceGlyph(platform: engine.justPaired?.platform ?? "android", online: true, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text("¡Vinculado!").font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(.white)
                Text("Ya podés pasarle archivos a \(engine.justPaired?.name ?? "")").font(.system(size: 12, design: .rounded)).foregroundStyle(Theme.dim)
            }
            Spacer()
        }.padding(.top, 6)
    }
}

func loadURLs(_ providers: [NSItemProvider], _ done: @escaping ([URL]) -> Void) {
    var urls: [URL] = []
    let g = DispatchGroup()
    for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
        g.enter()
        _ = p.loadObject(ofClass: URL.self) { u, _ in
            if let u { DispatchQueue.main.async { urls.append(u) } }
            g.leave()
        }
    }
    g.notify(queue: .main) { DispatchQueue.main.async { done(urls) } }
}


// MARK: - Text between devices

/// Copies a received item: the text itself for snippets, the file for everything else.
@MainActor func copyToClipboard(_ f: FileRecord) {
    let pb = NSPasteboard.general
    pb.clearContents()
    if let t = Engine.shared.snippetText(f) { pb.setString(t, forType: .string) } else { pb.writeObjects([f.url as NSURL]) }
}

/// Starts "send this text": the island shows the devices to pick from.
@MainActor func beginSendText(_ text: String?) {
    guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { NSSound.beep(); return }
    NotchModel.current?.pendingText = t
}

struct IslandMenu: View {
    @ObservedObject var model: NotchModel
    @EnvironmentObject var engine: Engine
    var body: some View {
        let arriving = engine.transfers.filter { $0.isRunning && $0.direction == .incoming }
        if !arriving.isEmpty {
            Button(String(localized: "Cancelar todo lo que está llegando")) { for t in arriving { engine.cancelIncoming(t.id) } }
            Divider()
        }
        Button(String(localized: "Enviar texto copiado")) { beginSendText(NSPasteboard.general.string(forType: .string)) }
            .disabled(NSPasteboard.general.string(forType: .string) == nil)
        Button(String(localized: "Enviar archivos…")) { Windows.shared.showSend(to: nil) }
        Divider()
        Button(String(localized: "Abrir Pasala")) { Windows.shared.showMain() }
        Button(String(localized: "Sumar dispositivo…")) { Windows.shared.showPair() }
    }
}

struct PickTextPanel: View {
    @ObservedObject var model: NotchModel
    @EnvironmentObject var engine: Engine
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                IslandHeader(title: String(localized: "Mandar texto a…"))
                Button { model.pendingText = nil } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundStyle(Theme.dim)
                }.buttonStyle(.plain).help(String(localized: "Cancelar"))
            }
            Text(model.pendingText ?? "").font(.system(size: 12, design: .rounded)).foregroundStyle(.white.opacity(0.8))
                .lineLimit(1).padding(.horizontal, 10).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.surface))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(engine.peers) { p in
                        Button {
                            let text = model.pendingText ?? ""
                            model.pendingText = nil
                            Task { await engine.sendText(text, to: p) }
                        } label: {
                            HStack(spacing: 8) {
                                DeviceGlyph(platform: p.platform, online: engine.online.contains(p.id), size: 28)
                                Text(p.name).font(.system(size: 12.5, weight: .semibold, design: .rounded)).foregroundStyle(.white).lineLimit(1)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .background(Capsule().fill(Theme.surface))
                            .overlay(Capsule().strokeBorder(Theme.brand, lineWidth: 1))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

struct TextArrivedPanel: View {
    @ObservedObject var model: NotchModel
    @EnvironmentObject var engine: Engine
    @State private var copied = false
    var body: some View {
        if let f = engine.lastText {
            VStack(alignment: .leading, spacing: 10) {
                IslandHeader(title: String(localized: "Texto listo para copiar"), subtitle: String(localized: "De \(f.peerName)"))
                Text(engine.snippetText(f) ?? f.name).font(.system(size: 12.5, design: .rounded)).foregroundStyle(.white.opacity(0.9))
                    .lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10).background(RoundedRectangle(cornerRadius: 12).fill(Theme.surface))
                HStack(spacing: 8) {
                    GlowButton(title: copied ? String(localized: "Copiado") : String(localized: "Copiar"), icon: copied ? "checkmark" : "doc.on.doc") {
                        copyToClipboard(f); copied = true
                        model.textShownUntil = .now.addingTimeInterval(1.2)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { model.recompute() }
                    }
                    GlowButton(title: String(localized: "Abrir"), prominent: false) { NSWorkspace.shared.open(f.url) }
                    Spacer()
                }
            }
        }
    }
}


/// The see-through island that follows the pointer while moving it to another screen.
struct GhostIsland: View {
    var body: some View {
        NotchShape(ear: 8, bottom: 13)
            .fill(Color.black.opacity(0.55))
            .overlay(NotchShape(ear: 8, bottom: 13).stroke(Theme.brand, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            .overlay(PlaneGlyph(size: 11).opacity(0.8))
            .frame(width: 210, height: 34)
    }
}

extension NSScreen {
    var displayID: UInt32? { (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value }
}
