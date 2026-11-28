import Foundation

/// Debug/demo: PASALA_DEMO=transfers fakes two phones sending at once, to look at the island without real devices.
@MainActor
public enum DemoTransfers {
    public static func start(_ engine: Engine) {
        let mb: Int64 = 1_000_000
        engine.transfers = [
            Transfer(id: "demo-b", direction: .incoming, peerId: "demo-b", peerName: "Pixel de prueba",
                     items: [TransferItem(name: "IMG_2041.jpg", size: 4 * mb, mime: "image/jpeg"),
                             TransferItem(name: "VID_20261128_reunion_con_el_equipo.mp4", size: 120 * mb, mime: "video/mp4")]),
            Transfer(id: "demo-a", direction: .incoming, peerId: "demo-a", peerName: "Galaxy de prueba",
                     items: [TransferItem(name: "VID_20261128_101530.mp4", size: 170 * mb, mime: "video/mp4")]),
        ]
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { timer in
            Task { @MainActor in
                var all = engine.transfers
                for t in all.indices where all[t].isRunning {
                    if let i = all[t].items.firstIndex(where: { !$0.finished }) {
                        all[t].items[i].done = min(all[t].items[i].size, all[t].items[i].done + (t == 0 ? 1_000_000 : 600_000))
                        if all[t].items[i].done >= all[t].items[i].size { all[t].items[i].finished = true }
                    } else { all[t].state = .done; all[t].finishedAt = .now }
                }
                engine.transfers = all
                if !all.contains(where: \.isRunning) { timer.invalidate() }
            }
        }
    }
}
