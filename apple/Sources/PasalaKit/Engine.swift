import Foundation
import Network
#if canImport(UIKit)
import UIKit
#endif
import PasalaCore

public struct TransferItem: Identifiable, Hashable {
    public let id = UUID()
    public var name: String
    public var size: Int64
    public var mime: String
    public var done: Int64 = 0
    public var finished = false
    public var failed = false
    public var url: URL?
    public var progress: Double { size > 0 ? min(1, Double(done) / Double(size)) : (finished ? 1 : 0) }
}

public struct Transfer: Identifiable {
    public enum Direction { case incoming, outgoing }
    public enum State { case running, done, failed(String) }
    public let id: String            // batch
    public let direction: Direction
    public let peerId: String
    public var peerName: String
    public var items: [TransferItem]
    public var collection: String? = nil
    public var state: State = .running
    public var finishedAt: Date?
    /// Transfers that overlap in time are shown together.
    public var startedAt = Date()
    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.size } }
    public var doneBytes: Int64 { items.reduce(0) { $0 + $1.done } }
    public var progress: Double { totalBytes > 0 ? Double(doneBytes) / Double(totalBytes) : 0 }
    public var isRunning: Bool { if case .running = state { return true }; return false }
}

public struct PendingOffer: Identifiable {
    public let id: String
    public let peerName: String
    public let platform: String
    public let files: [(name: String, size: Int64, mime: String)]
    public var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }
}

@MainActor
public final class Engine: ObservableObject {
    /// Which platform this process is. Set before first touching `shared`.
    public nonisolated(unsafe) static var platform: String = {
        #if os(macOS)
        return "mac"
        #else
        return "ios"
        #endif
    }()
    public static let shared = Engine()
    /// Called on the main actor after a received file is saved (the iPhone app copies photos and videos to Photos).
    public var onFileReceived: ((URL, String) -> Void)?

    public let db: PasalaDB
    public let server = HTTPServer()
    public let deviceId: String
    @Published public var deviceName: String
    @Published public var port: Int = 47820
    @Published public var addrs: [String] = []

    @Published public var peers: [Peer] = []
    @Published public var online: Set<String> = []
    @Published public var recent: [FileRecord] = []
    @Published public var transfers: [Transfer] = []
    @Published public var offers: [PendingOffer] = []
    /// The last text that arrived; the apps show it as "ready to copy" (never written to the clipboard by itself).
    @Published public var lastText: FileRecord?
    @Published public var pairCode: String = ""
    @Published public var pairExpires: Date = .now
    @Published public var justPaired: Peer?
    @Published public var inbox: URL
    @Published public var askBeforeReceiving: Bool
    @Published public var lastError: String?
    @Published public var collections: [FileCollection] = []
    /// Collections each paired device offers, from its latest hello reply.
    @Published public var peerCollections: [String: [RemoteCollection]] = [:]

    private var codes: [String: Date] = [:]
    private var acceptedBatches: [String: String] = [:]   // batch -> peerId
    private var batchCollection: [String: String] = [:]   // batch -> collection id
    private var batchBodies: [String: [Int: HTTPServer.Body]] = [:]   // batch -> index -> upload in progress
    private var skippedItems: [String: Set<Int>] = [:]     // batch -> files the person cancelled
    private var batchActivity: [String: Date] = [:]        // batch -> last time bytes arrived
    /// An incoming batch that gets no bytes for this long is given up. See HISTORY.md#incoming-stall
    public static let incomingIdleLimit: TimeInterval = 60
    private var offerWaiters: [String: CheckedContinuation<Bool, Never>] = [:]
    private var discovered: [String: String] = [:]          // peerId -> "ip"
    private var browser: NWBrowser?
    public let localToken: String
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.waitsForConnectivity = false
        c.timeoutIntervalForRequest = 120
        c.timeoutIntervalForResource = 60 * 60 * 6
        return URLSession(configuration: c)
    }()

    static var defaultName: String {
        #if os(macOS)
        return Host.current().localizedName ?? "Mac"
        #else
        return UIDevice.current.name
        #endif
    }

    private init() {
        db = try! PasalaDB()
        if let id = db.setting("device_id") { deviceId = id } else {
            deviceId = UUID().uuidString.lowercased(); db.setSetting("device_id", deviceId)
        }
        deviceName = db.setting("device_name") ?? Self.defaultName
        port = Int(db.setting("port") ?? "") ?? 47820
        addrs = NetInfo.addresses()
        inbox = db.setting("inbox").map { URL(fileURLWithPath: $0) } ?? PasalaPaths.defaultInbox
        askBeforeReceiving = db.setting("ask") == "1"
        if let t = try? String(contentsOf: PasalaPaths.localTokenURL, encoding: .utf8), !t.isEmpty { localToken = t } else {
            localToken = Rand.base64url(bytes: 24)
            try? localToken.write(to: PasalaPaths.localTokenURL, atomically: true, encoding: .utf8)
            chmod(PasalaPaths.localTokenURL.path, 0o600)
        }
        peers = db.peers()
        collections = db.collections()
        reloadRecent()
    }

    // MARK: lifecycle

    public func start() {
        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        server.handler = { [weak self] req, body in
            guard let self else { return .error("gone", 500) }
            return await self.handle(req, body)
        }
        do {
            try server.start(preferred: 47820, serviceName: deviceName, txt: ["id": deviceId])
            port = Int(server.port)
        } catch {
            lastError = String(localized: "No pude abrir el puerto para recibir: \(error.localizedDescription)")
        }
        addrs = NetInfo.addresses()
        db.setSetting("port", String(port))
        newPairCode()
        startBrowsing()
        Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { _ in Task { @MainActor in self.tick() } }
        Task { await refreshOnline() }
    }

    /// True while someone is looking at Pasala (open island, a window, the app on screen). Set by each app.
    public var isOnScreen: () -> Bool = { true }
    private var lastRefresh = Date.distantPast

    private func tick() {
        addrs = NetInfo.addresses()
        if pairExpires < .now { newPairCode() }
        transfers.removeAll { !$0.isRunning && ($0.finishedAt ?? .now) < .now.addingTimeInterval(-30) }
        let stale = Date.now.addingTimeInterval(-Self.incomingIdleLimit)
        for t in transfers where t.direction == .incoming && t.isRunning && (batchActivity[t.id] ?? t.startedAt) < stale {
            cancelIncoming(t.id, reason: String(localized: "Se cortó: \(t.peerName) dejó de mandar"))
        }
        // Every check-in wakes the phones. See HISTORY.md#idle-wakeups
        let every: TimeInterval = isOnScreen() ? 20 : 600
        if Date().timeIntervalSince(lastRefresh) >= every - 1 { Task { await refreshOnline() } }
    }

    /// Re-check who is reachable now, at most every 15 s (e.g. when the island opens).
    public func refreshSoon() {
        guard Date().timeIntervalSince(lastRefresh) > 15 else { return }
        Task { await refreshOnline() }
    }

    public func reloadRecent() { recent = db.files(limit: 300) }

    // MARK: settings

    public func setDeviceName(_ n: String) {
        let t = n.trimmingCharacters(in: .whitespaces); guard !t.isEmpty else { return }
        deviceName = t; db.setSetting("device_name", t)
        Task { await refreshOnline() }
    }
    public func setInbox(_ u: URL) { inbox = u; db.setSetting("inbox", u.path) }
    public func setAsk(_ v: Bool) { askBeforeReceiving = v; db.setSetting("ask", v ? "1" : "0") }
    public func setFolder(_ u: URL?, for peer: Peer) {
        var p = peer; p.folder = u?.path; db.savePeer(p); peers = db.peers()
    }
    public func rename(_ peer: Peer, to name: String) {
        var p = peer; p.name = name; db.savePeer(p); peers = db.peers()
    }

    // MARK: collections

    @discardableResult
    public func addCollection(folder: URL, name: String? = nil) -> FileCollection {
        if let existing = collections.first(where: { $0.path == folder.path }) { return existing }
        let c = FileCollection(id: "c-" + Rand.base64url(bytes: 6), name: (name?.isEmpty == false ? name! : folder.lastPathComponent), path: folder.path)
        db.saveCollection(c); collections = db.collections()
        return c
    }
    public func renameCollection(_ c: FileCollection, to name: String) {
        let t = name.trimmingCharacters(in: .whitespaces); guard !t.isEmpty else { return }
        var n = c; n.name = t; db.saveCollection(n); collections = db.collections()
    }
    public func moveCollection(_ c: FileCollection, to folder: URL) {
        var n = c; n.path = folder.path; db.saveCollection(n); collections = db.collections()
    }
    public func removeCollection(_ c: FileCollection) { db.deleteCollection(c.id); collections = db.collections() }

    // MARK: pairing

    public func newPairCode() {
        let c = Rand.base64url(bytes: 16)
        codes = codes.filter { $0.value > .now }
        codes[c] = .now.addingTimeInterval(300)
        pairCode = c
        pairExpires = .now.addingTimeInterval(300)
        if ProcessInfo.processInfo.environment["PASALA_DEBUG"] != nil {
            try? pairPayload.write(to: PasalaPaths.supportDir.appendingPathComponent("debug-pair.txt"), atomically: true, encoding: .utf8)
        }
    }

    public var pairPayload: String {
        let obj: [String: Any] = ["v": 1, "id": deviceId, "name": deviceName, "platform": Self.platform,
                                  "port": port, "addrs": addrs, "code": pairCode]
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data()
        return "pasala://pair?d=" + data.base64URL
    }

    /// Pair by pasting a code from another device (Mac ↔ Mac, or no camera at hand).
    public func pair(withPayload text: String) async -> String? {
        guard let comps = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let d = comps.queryItems?.first(where: { $0.name == "d" })?.value,
              let data = Data(base64URL: d),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = obj["code"] as? String, let port = obj["port"] as? Int,
              let hostAddrs = obj["addrs"] as? [String] else { return String(localized: "Ese código no es de Pasala.") }
        let mine: [String: Any] = ["code": code, "id": deviceId, "name": deviceName, "platform": Self.platform, "port": self.port, "addrs": addrs]
        for host in hostAddrs {
            var req = URLRequest(url: URL(string: "http://\(host):\(port)/v1/pair")!, timeoutInterval: 3)
            req.httpMethod = "POST"; req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: mine)
            guard let (data, resp) = try? await session.data(for: req), let http = resp as? HTTPURLResponse else { continue }
            if http.statusCode == 403 { return String(localized: "El código venció. Generá uno nuevo en el otro dispositivo.") }
            guard http.statusCode == 200, let r = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = r["id"] as? String, let secret = r["secret"] as? String else { continue }
            let p = Peer(id: id, name: r["name"] as? String ?? "Dispositivo", platform: r["platform"] as? String ?? "?",
                         port: r["port"] as? Int ?? port, addrs: r["addrs"] as? [String] ?? hostAddrs, secret: secret,
                         lastSeen: .now, lastAddr: host)
            db.savePeer(p); peers = db.peers(); online.insert(id); justPaired = p
            return nil
        }
        return String(localized: "No encontré el otro dispositivo. ¿Está en la misma red o en Tailscale?")
    }

    public func unpair(_ peer: Peer) {
        Task {
            if let host = await resolve(peer) {
                var req = authed(peer, host: host, path: "/v1/unpair"); req.timeoutInterval = 3
                _ = try? await session.data(for: req)
            }
        }
        db.deletePeer(peer.id); peers = db.peers(); online.remove(peer.id)
    }

    // MARK: server

    private nonisolated func handle(_ req: HTTPServer.Request, _ body: HTTPServer.Body) async -> HTTPServer.Response {
        let path = req.path.components(separatedBy: "?")[0]
        if req.method != "POST" && path != "/local/status" { return .error("method", 404) }
        if path.hasPrefix("/local/") {
            guard Self.platform == "mac" else { return .error("not_found", 404) }
            return await handleLocal(path, req, body)
        }
        if path == "/v1/pair" { return await handlePair(body) }
        guard let peer = await authorize(req) else { return .error("unauthorized", 401) }
        switch path {
        case "/v1/hello":
            let obj = await body.readAll().flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            return await MainActor.run {
                var p = peer
                if let n = obj["name"] as? String, !n.isEmpty { p.name = n }
                if let port = obj["port"] as? Int { p.port = port }
                if let a = obj["addrs"] as? [String], !a.isEmpty { p.addrs = a }
                p.lastSeen = .now; p.lastAddr = req.remoteHost.isEmpty ? p.lastAddr : req.remoteHost
                self.db.savePeer(p); self.peers = self.db.peers(); self.online.insert(p.id)
                return .json(self.selfInfo())
            }
        case "/v1/offer": return await handleOffer(peer, body)
        case "/v1/files": return await handleFile(peer, req, body)
        case "/v1/text": return await handleText(peer, body)
        case "/v1/unpair":
            await MainActor.run { self.db.deletePeer(peer.id); self.peers = self.db.peers(); self.online.remove(peer.id) }
            return .json(["ok": true])
        default: return .error("not_found", 404)
        }
    }

    private func selfInfo() -> [String: Any] {
        ["id": deviceId, "name": deviceName, "platform": Self.platform, "port": port, "addrs": addrs,
         "collections": collections.map { ["id": $0.id, "name": $0.name] }]
    }

    private nonisolated func authorize(_ req: HTTPServer.Request) async -> Peer? {
        guard let from = req.header("X-Pasala-From"), let auth = req.header("Authorization"), auth.hasPrefix("Bearer ") else { return nil }
        let secret = String(auth.dropFirst(7))
        return await MainActor.run {
            guard let p = self.peers.first(where: { $0.id == from }), constantTimeEquals(p.secret, secret) else { return nil }
            self.online.insert(p.id)
            return p
        }
    }

    private nonisolated func handlePair(_ body: HTTPServer.Body) async -> HTTPServer.Response {
        guard let data = await body.readAll(),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = o["code"] as? String, let id = o["id"] as? String else { return .error("bad_request", 400) }
        return await MainActor.run {
            guard let exp = self.codes[code], exp > .now else { return .error("bad_code", 403) }
            self.codes[code] = nil
            if code == self.pairCode { self.newPairCode() }
            let secret = Rand.base64url(bytes: 32)
            let p = Peer(id: id, name: o["name"] as? String ?? "Dispositivo", platform: o["platform"] as? String ?? "android",
                         port: o["port"] as? Int ?? 47820, addrs: o["addrs"] as? [String] ?? [], secret: secret, lastSeen: .now)
            self.db.savePeer(p); self.peers = self.db.peers(); self.online.insert(id)
            self.justPaired = p
            var info = self.selfInfo(); info["secret"] = secret
            return .json(info)
        }
    }

    private nonisolated func handleOffer(_ peer: Peer, _ body: HTTPServer.Body) async -> HTTPServer.Response {
        guard let data = await body.readAll(),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let batch = o["batch"] as? String, let files = o["files"] as? [[String: Any]] else { return .error("bad_request", 400) }
        let collectionId = o["collection"] as? String
        let list = files.map { (name: $0["name"] as? String ?? "archivo", size: ($0["size"] as? NSNumber)?.int64Value ?? 0,
                                mime: $0["mime"] as? String ?? "application/octet-stream") }
        let ask = await MainActor.run { self.askBeforeReceiving }
        var accepted = true
        if ask {
            accepted = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                Task { @MainActor in
                    self.offerWaiters[batch] = cont
                    self.offers.append(PendingOffer(id: batch, peerName: peer.name, platform: peer.platform, files: list))
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(60))
                        self.answerOffer(batch, accept: false)
                    }
                }
            }
        }
        if accepted {
            await MainActor.run {
                self.acceptedBatches[batch] = peer.id
                self.batchActivity[batch] = .now
                let col = self.collections.first { $0.id == collectionId }
                self.batchCollection[batch] = col?.id
                let items = list.map { TransferItem(name: $0.name, size: $0.size, mime: $0.mime) }
                self.transfers.removeAll { $0.id == batch }
                self.transfers.insert(Transfer(id: batch, direction: .incoming, peerId: peer.id, peerName: peer.name, items: items,
                                               collection: col?.name), at: 0)
            }
        }
        return .json(["accepted": accepted])
    }

    /// Stops receiving a batch: drops the uploads in progress and refuses the rest. What already arrived stays.
    public func cancelIncoming(_ batch: String, reason: String? = nil) {
        acceptedBatches[batch] = nil
        batchCollection[batch] = nil
        batchActivity[batch] = nil
        skippedItems[batch] = nil
        for b in (batchBodies.removeValue(forKey: batch) ?? [:]).values { b.cancel() }
        guard let t = transfers.firstIndex(where: { $0.id == batch }), transfers[t].isRunning else { return }
        for i in transfers[t].items.indices where !transfers[t].items[i].finished { transfers[t].items[i].failed = true }
        transfers[t].state = .failed(reason ?? String(localized: "Cancelaste lo que estaba llegando"))
        transfers[t].finishedAt = .now
    }

    /// Stops receiving one file of a batch; the rest keeps arriving.
    public func cancelIncoming(_ batch: String, index: Int) {
        guard acceptedBatches[batch] != nil, let t = transfers.firstIndex(where: { $0.id == batch }),
              transfers[t].items.indices.contains(index), !transfers[t].items[index].finished else { return }
        skippedItems[batch, default: []].insert(index)
        batchBodies[batch]?.removeValue(forKey: index)?.cancel()
        transfers[t].items[index].failed = true
        finishIfDone(batch)
    }

    public func answerOffer(_ batch: String, accept: Bool) {
        offers.removeAll { $0.id == batch }
        offerWaiters.removeValue(forKey: batch)?.resume(returning: accept)
    }

    private nonisolated func handleFile(_ peer: Peer, _ req: HTTPServer.Request, _ body: HTTPServer.Body) async -> HTTPServer.Response {
        guard let batch = req.header("X-Pasala-Batch") else { return .error("bad_request", 400) }
        let index = Int(req.header("X-Pasala-Index") ?? "0") ?? 0
        let gate = await MainActor.run { () -> Int in
            guard self.acceptedBatches[batch] == peer.id else { return 409 }
            if self.skippedItems[batch]?.contains(index) == true { return 410 }
            self.batchBodies[batch, default: [:]][index] = body
            self.batchActivity[batch] = .now
            return 200
        }
        if gate == 409 { return .error("not_accepted", 409) }
        if gate == 410 { return .error("skipped", 410) }
        let name = (req.header("X-Pasala-Name") ?? "archivo").removingPercentEncoding ?? "archivo"
        let mime = req.header("X-Pasala-Mime") ?? "application/octet-stream"
        let count = Int(req.header("X-Pasala-Count") ?? "1") ?? 1
        let size = req.contentLength
        let (dir, col): (URL, FileCollection?) = await MainActor.run {
            if let cid = self.batchCollection[batch], let c = self.collections.first(where: { $0.id == cid }) { return (c.url, c) }
            return (peer.folder.map { URL(fileURLWithPath: $0) } ?? self.inbox, nil)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(".pasala-\(UUID().uuidString).part")

        await MainActor.run { self.updateItem(batch, index: index, peer: peer, count: count) { $0.name = name; $0.size = size; $0.mime = mime } }
        let complete = await body.stream(to: tmp) { written in
            Task { @MainActor in self.updateItem(batch, index: index, peer: peer, count: count) { $0.done = written } }
        }
        let stillAccepted = await MainActor.run { () -> Bool in
            if self.batchBodies[batch]?[index] === body { self.batchBodies[batch]?[index] = nil }
            return self.acceptedBatches[batch] == peer.id && self.skippedItems[batch]?.contains(index) != true
        }
        guard complete, stillAccepted else {
            try? FileManager.default.removeItem(at: tmp)
            await MainActor.run { self.updateItem(batch, index: index, peer: peer, count: count) { $0.failed = true }; self.finishIfDone(batch) }
            return .error("incomplete", 400)
        }
        let dest = uniqueURL(in: dir, name: name)
        do { try FileManager.default.moveItem(at: tmp, to: dest) } catch { return .error("write_failed", 500) }
        if let ms = req.header("X-Pasala-Modified").flatMap(Double.init) {
            try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: ms / 1000)], ofItemAtPath: dest.path)
        }
        let kept = await MainActor.run { () -> Bool in
            guard self.acceptedBatches[batch] == peer.id, self.skippedItems[batch]?.contains(index) != true else { return false }
            self.db.addFile(batch: batch, direction: "in", peerId: peer.id, peerName: peer.name, name: dest.lastPathComponent,
                            path: dest.path, mime: mime, size: size, collectionId: col?.id, collection: col?.name)
            self.updateItem(batch, index: index, peer: peer, count: count) { $0.done = size; $0.finished = true; $0.url = dest; $0.name = dest.lastPathComponent }
            self.reloadRecent()
            self.finishIfDone(batch)
            self.onFileReceived?(dest, mime)
            return true
        }
        guard kept else { try? FileManager.default.removeItem(at: dest); return .error("skipped", 410) }
        return .json(["ok": true, "name": dest.lastPathComponent])
    }

    private func updateItem(_ batch: String, index: Int, peer: Peer, count: Int, _ f: (inout TransferItem) -> Void) {
        if acceptedBatches[batch] != nil { batchActivity[batch] = .now }
        if !transfers.contains(where: { $0.id == batch }) {
            transfers.insert(Transfer(id: batch, direction: .incoming, peerId: peer.id, peerName: peer.name,
                                      items: (0..<max(count, 1)).map { _ in TransferItem(name: "", size: 0, mime: "") }), at: 0)
        }
        guard let t = transfers.firstIndex(where: { $0.id == batch }) else { return }
        while transfers[t].items.count <= index { transfers[t].items.append(TransferItem(name: "", size: 0, mime: "")) }
        f(&transfers[t].items[index])
    }

    private func finishIfDone(_ batch: String) {
        guard let t = transfers.firstIndex(where: { $0.id == batch }), transfers[t].isRunning else { return }
        if transfers[t].items.allSatisfy({ $0.finished || $0.failed }) {
            let skipped = skippedItems[batch] ?? []
            let broken = transfers[t].items.indices.contains { transfers[t].items[$0].failed && !skipped.contains($0) }
            transfers[t].state = broken ? .failed(String(localized: "Algunos archivos no llegaron completos")) : .done
            transfers[t].finishedAt = .now
            acceptedBatches[batch] = nil
            batchCollection[batch] = nil
            batchActivity[batch] = nil
            skippedItems[batch] = nil
            batchBodies[batch] = nil
        }
    }

    // MARK: local control (used by pasala-mcp on this Mac)

    private nonisolated func handleLocal(_ path: String, _ req: HTTPServer.Request, _ body: HTTPServer.Body) async -> HTTPServer.Response {
        let loopback = req.remoteHost == "127.0.0.1" || req.remoteHost == "::1"
        let token = await MainActor.run { self.localToken }
        guard loopback, constantTimeEquals(req.header("X-Pasala-Local") ?? "", token) else { return .error("unauthorized", 401) }
        switch path {
        case "/local/status":
            return await MainActor.run {
                .json(["device": self.selfInfo(), "inbox": self.inbox.path,
                       "devices": self.peers.map { ["id": $0.id, "name": $0.name, "platform": $0.platform,
                                                    "online": self.online.contains($0.id)] }])
            }
        case "/local/pair":
            guard let data = await body.readAll(), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let link = o["link"] as? String else { return .error("bad_request", 400) }
            let err = await self.pair(withPayload: link)
            let name = await MainActor.run { self.justPaired?.name ?? "" }
            return err == nil ? .json(["ok": true, "device": name]) : .json(["error": err!], status: 400)
        case "/local/text":
            guard let data = await body.readAll(max: 1 << 20), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let text = o["text"] as? String, let dev = o["device"] as? String else { return .error("bad_request", 400) }
            let peer = await MainActor.run {
                self.peers.first { $0.id == dev } ?? self.peers.first { $0.name.localizedCaseInsensitiveContains(dev) }
            }
            guard let peer else { return .error("unknown_device", 404) }
            let err = await self.sendText(text, to: peer)
            return err == nil ? .json(["ok": true, "device": peer.name]) : .json(["error": err!], status: 500)
        case "/local/send":
            guard let data = await body.readAll(), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let paths = o["paths"] as? [String], let dev = o["device"] as? String else { return .error("bad_request", 400) }
            let peer = await MainActor.run {
                self.peers.first { $0.id == dev } ?? self.peers.first { $0.name.localizedCaseInsensitiveCompare(dev) == .orderedSame }
                    ?? self.peers.first { $0.name.localizedCaseInsensitiveContains(dev) }
            }
            guard let peer else { return .error("unknown_device", 404) }
            let urls = paths.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            let missing = urls.filter { !FileManager.default.fileExists(atPath: $0.path) }
            guard missing.isEmpty else { return .json(["error": "missing_files", "paths": missing.map(\.path)], status: 400) }
            let err = await self.send(urls, to: peer, collection: o["collection"] as? String)
            return err == nil ? .json(["ok": true, "device": peer.name, "count": urls.count]) : .json(["error": err!], status: 500)
        default: return .error("not_found", 404)
        }
    }

    // MARK: client

    private func authed(_ peer: Peer, host: String, path: String) -> URLRequest {
        var r = URLRequest(url: URL(string: "http://\(host):\(peer.port)\(path)")!)
        r.httpMethod = "POST"
        r.setValue(deviceId, forHTTPHeaderField: "X-Pasala-From")
        r.setValue("Bearer \(peer.secret)", forHTTPHeaderField: "Authorization")
        return r
    }

    private func hello(_ peer: Peer, host: String) async -> Bool {
        var r = authed(peer, host: host, path: "/v1/hello")
        r.timeoutInterval = 2.5
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["name": deviceName, "port": port, "addrs": addrs])
        guard let (data, resp) = try? await session.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return false }
        if let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], var p = peers.first(where: { $0.id == peer.id }) {
            if let n = o["name"] as? String, !n.isEmpty { p.name = n }
            if let a = o["addrs"] as? [String], !a.isEmpty { p.addrs = a }
            if let port = o["port"] as? Int { p.port = port }
            p.lastSeen = .now; p.lastAddr = host
            db.savePeer(p); peers = db.peers()
            peerCollections[p.id] = (o["collections"] as? [[String: Any]] ?? []).compactMap { c in
                guard let id = c["id"] as? String, let name = c["name"] as? String else { return nil }
                return RemoteCollection(id: id, name: name)
            }
        }
        return true
    }

    /// Finds an address that answers right now.
    public func resolve(_ peer: Peer) async -> String? {
        var candidates: [String] = []
        for c in [peer.lastAddr, discovered[peer.id]].compactMap({ $0 }) + peer.addrs where !candidates.contains(c) { candidates.append(c) }
        // The last address that worked usually still does: try it alone before waking every interface.
        if let first = candidates.first {
            if await hello(peer, host: first) { return first }
            candidates.removeFirst()
            if candidates.isEmpty { return nil }
        }
        return await withTaskGroup(of: (Int, String?).self) { group in
            for (i, host) in candidates.enumerated() {
                group.addTask { @MainActor in (i, await self.hello(peer, host: host) ? host : nil) }
            }
            var best: (Int, String)?
            for await (i, host) in group {
                if let host, best == nil || i < best!.0 { best = (i, host); if i == 0 { group.cancelAll(); break } }
            }
            return best?.1
        }
    }

    public func refreshOnline() async {
        lastRefresh = .now
        for p in peers {
            let ok = await resolve(p) != nil
            if ok { online.insert(p.id) } else { online.remove(p.id) }
        }
    }

    /// Sends files to one device. Returns an error message for the person, or nil.
    @discardableResult
    public func send(_ input: [URL], to peer: Peer, collection: String? = nil) async -> String? {
        let urls = Self.expand(input)
        guard !urls.isEmpty else { return String(localized: "No hay archivos para mandar.") }
        let batch = UUID().uuidString.lowercased()
        let files = urls.map { u -> TransferItem in
            let size = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? NSNumber)??.int64Value ?? 0
            var it = TransferItem(name: u.lastPathComponent, size: size, mime: Mime.of(u)); it.url = u; return it
        }
        let colName = peerCollections[peer.id]?.first { $0.id == collection }?.name
        transfers.insert(Transfer(id: batch, direction: .outgoing, peerId: peer.id, peerName: peer.name, items: files, collection: colName), at: 0)
        func fail(_ msg: String) -> String {
            if let t = transfers.firstIndex(where: { $0.id == batch }) { transfers[t].state = .failed(msg); transfers[t].finishedAt = .now }
            return msg
        }
        guard let host = await resolve(peer) else { online.remove(peer.id); return fail(String(localized: "\(peer.name) no responde. ¿Tiene Pasala abierta?")) }
        online.insert(peer.id)
        guard let p = peers.first(where: { $0.id == peer.id }) else { return fail(String(localized: "Ese dispositivo ya no está vinculado.")) }

        var offer = authed(p, host: host, path: "/v1/offer")
        offer.setValue("application/json", forHTTPHeaderField: "Content-Type")
        offer.timeoutInterval = 90   // See HISTORY.md#offer-timeout
        var offerBody: [String: Any] = ["batch": batch, "files": files.map { ["name": $0.name, "size": $0.size, "mime": $0.mime] }]
        if let collection { offerBody["collection"] = collection }
        offer.httpBody = try? JSONSerialization.data(withJSONObject: offerBody)
        guard let (od, _) = try? await session.data(for: offer),
              let oo = try? JSONSerialization.jsonObject(with: od) as? [String: Any] else { return fail(String(localized: "Se cortó la conexión con \(p.name).")) }
        guard oo["accepted"] as? Bool == true else { return fail(String(localized: "\(p.name) no aceptó los archivos.")) }

        var skippedAny = false
        for (i, item) in files.enumerated() {
            guard let src = item.url else { continue }
            var r = authed(p, host: host, path: "/v1/files")
            r.timeoutInterval = 120
            r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            r.setValue(batch, forHTTPHeaderField: "X-Pasala-Batch")
            r.setValue(String(i), forHTTPHeaderField: "X-Pasala-Index")
            r.setValue(String(files.count), forHTTPHeaderField: "X-Pasala-Count")
            r.setValue(item.name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "archivo", forHTTPHeaderField: "X-Pasala-Name")
            r.setValue(item.mime, forHTTPHeaderField: "X-Pasala-Mime")
            if let m = (try? FileManager.default.attributesOfItem(atPath: src.path)[.modificationDate]) as? Date {
                r.setValue(String(Int64(m.timeIntervalSince1970 * 1000)), forHTTPHeaderField: "X-Pasala-Modified")
            }
            let delegate = UploadProgress { [weak self] sent in
                Task { @MainActor in
                    guard let self, let t = self.transfers.firstIndex(where: { $0.id == batch }) else { return }
                    self.transfers[t].items[i].done = sent
                }
            }
            do {
                let (_, resp) = try await session.upload(for: r, fromFile: src, delegate: delegate)
                if (resp as? HTTPURLResponse)?.statusCode == 410 {
                    if let t = transfers.firstIndex(where: { $0.id == batch }) { transfers[t].items[i].failed = true }
                    skippedAny = true; continue
                }
                if (resp as? HTTPURLResponse)?.statusCode == 409 {
                    if let t = transfers.firstIndex(where: { $0.id == batch }) {
                        for j in transfers[t].items.indices where !transfers[t].items[j].finished { transfers[t].items[j].failed = true }
                    }
                    reloadRecent()
                    return fail(String(localized: "\(p.name) dejó de recibir."))
                }
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                if let t = transfers.firstIndex(where: { $0.id == batch }) { transfers[t].items[i].done = item.size; transfers[t].items[i].finished = true }
                db.addFile(batch: batch, direction: "out", peerId: p.id, peerName: p.name, name: item.name, path: src.path, mime: item.mime,
                           size: item.size, collectionId: collection, collection: colName)
            } catch {
                if let t = transfers.firstIndex(where: { $0.id == batch }) { transfers[t].items[i].failed = true }
                reloadRecent()
                // The other side may have cancelled just this file. See HISTORY.md#incoming-stall
                if i < files.count - 1, await hello(p, host: host) { skippedAny = true; continue }
                return fail(String(localized: "No pude terminar de mandar \(item.name)."))
            }
        }
        if let t = transfers.firstIndex(where: { $0.id == batch }) { transfers[t].state = .done; transfers[t].finishedAt = .now }
        reloadRecent()
        return skippedAny ? fail(String(localized: "\(p.name) no quiso algunos archivos.")) : nil
    }

    /// Folders become the files inside them (hidden files skipped).
    public static func expand(_ urls: [URL]) -> [URL] {
        var out: [URL] = []
        for u in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            if !isDir.boolValue { out.append(u); continue }
            let e = FileManager.default.enumerator(at: u, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
            while let f = e?.nextObject() as? URL {
                if (try? f.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { out.append(f) }
            }
        }
        return out
    }

    // MARK: text

    public static let snippetMime = "text/x-pasala-snippet"

    static var textsDir: URL {
        let d = PasalaPaths.supportDir.appendingPathComponent("Texts", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// One-line preview used as the record's name.
    static func preview(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.count > 80 ? String(t.prefix(80)) + "…" : (t.isEmpty ? "…" : t)
    }

    /// The full text of a received or sent snippet.
    public func snippetText(_ f: FileRecord) -> String? {
        guard f.mime == Self.snippetMime else { return nil }
        return try? String(contentsOf: f.url, encoding: .utf8)
    }

    @discardableResult
    private func recordText(_ text: String, id: String, direction: String, peer: Peer) -> FileRecord? {
        let url = Self.textsDir.appendingPathComponent("\(id).txt")
        guard (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
        db.addFile(batch: id, direction: direction, peerId: peer.id, peerName: peer.name, name: Self.preview(text),
                   path: url.path, mime: Self.snippetMime, size: Int64(text.utf8.count))
        reloadRecent()
        return recent.first { $0.batch == id && $0.direction == direction }
    }

    private nonisolated func handleText(_ peer: Peer, _ body: HTTPServer.Body) async -> HTTPServer.Response {
        guard let data = await body.readAll(max: 1 << 20) else { return .error("too_large", 413) }
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = o["id"] as? String, let text = o["text"] as? String, !text.isEmpty else { return .error("bad_request", 400) }
        return await MainActor.run {
            if self.recent.contains(where: { $0.batch == id && $0.direction == "in" }) { return .json(["ok": true]) }
            self.lastText = self.recordText(text, id: id, direction: "in", peer: peer)
            return .json(["ok": true])
        }
    }

    /// Sends a text to be copied on the other device. Returns an error message for the person, or nil.
    @discardableResult
    public func sendText(_ text: String, to peer: Peer) async -> String? {
        let id = UUID().uuidString.lowercased()
        var item = TransferItem(name: Self.preview(text), size: Int64(text.utf8.count), mime: Self.snippetMime)
        transfers.insert(Transfer(id: id, direction: .outgoing, peerId: peer.id, peerName: peer.name, items: [item]), at: 0)
        func finish(_ err: String?) -> String? {
            if let t = transfers.firstIndex(where: { $0.id == id }) {
                if err == nil { item.done = item.size; item.finished = true } else { item.failed = true }
                transfers[t].items = [item]
                transfers[t].state = err.map { .failed($0) } ?? .done
                transfers[t].finishedAt = .now
            }
            return err
        }
        guard let host = await resolve(peer), let p = peers.first(where: { $0.id == peer.id }) else {
            online.remove(peer.id); return finish(String(localized: "\(peer.name) no responde. ¿Tiene Pasala abierta?"))
        }
        var r = authed(p, host: host, path: "/v1/text")
        r.timeoutInterval = 20
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["id": id, "text": text])
        guard let (_, resp) = try? await session.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else {
            return finish(String(localized: "Se cortó la conexión con \(p.name)."))
        }
        recordText(text, id: id, direction: "out", peer: p)
        return finish(nil)
    }

    // MARK: discovery

    private func startBrowsing() {
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: "_pasala._tcp", domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            for r in results {
                guard case let .bonjour(txt) = r.metadata, let id = txt["id"] else { continue }
                Task { @MainActor in
                    guard let self, id != self.deviceId, self.peers.contains(where: { $0.id == id }) else { return }
                    self.resolveEndpoint(r.endpoint, for: id)
                }
            }
        }
        b.start(queue: .main)
        browser = b
    }

    private func resolveEndpoint(_ ep: NWEndpoint, for id: String) {
        let params = NWParameters.tcp
        if let ip = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
        let c = NWConnection(to: ep, using: params)
        c.stateUpdateHandler = { [weak self] st in
            if case .ready = st, case let .hostPort(host, _)? = c.currentPath?.remoteEndpoint {
                var h = "\(host)"; if let pct = h.firstIndex(of: "%") { h = String(h[..<pct]) }
                Task { @MainActor in self?.discovered[id] = h; self?.online.insert(id) }
                c.cancel()
            } else if case .failed = st { c.cancel() }
        }
        c.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { c.cancel() }
    }
}

public struct RemoteCollection: Hashable, Identifiable { public let id: String; public let name: String }

public final class UploadProgress: NSObject, URLSessionTaskDelegate {
    public let onSent: (Int64) -> Void
    public init(_ f: @escaping (Int64) -> Void) { onSent = f }
    public func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        onSent(totalBytesSent)
    }
}
