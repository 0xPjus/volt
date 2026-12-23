import Foundation

/// Made-up numbers for pictures and for trying out the panel: `Volt --demo draining`.
struct PowerDemo {
    var snapshot: PowerSnapshot

    init?(name: String) {
        guard let kind = FlowKind(rawValue: name) else { return nil }
        self.init(kind: kind)
    }

    init(kind: FlowKind) {
        var status = PowerStatus()
        status.hasBattery = true
        let limit = 80
        let flow: PowerFlow
        var apps: [(owner: String, watts: Double)] = [
            ("/System/Applications/Music.app", 0.212), (AppEnergy.system, 0.148), ("/Applications/Safari.app", 0.096),
            ("/System/Applications/Notes.app", 0.031), ("/System/Applications/Calendar.app", 0.006),
        ]
        switch kind {
        case .charging:
            (status.state, status.percent, status.adapterWatts) = (.charging, 52, 30)
            flow = PowerFlow(charger: 27.4, battery: 18.4, mac: 9)
        case .resting:
            (status.state, status.percent, status.adapterWatts) = (.pluggedIn, limit, 30)
            flow = PowerFlow(charger: 7.6, battery: 0, mac: 7.6)
        case .draining:
            (status.state, status.percent, status.adapterWatts) = (.pluggedIn, 48, 13)
            flow = PowerFlow(charger: 12.9, battery: -4.2, mac: 17.1)
            apps[0] = ("/System/Applications/Chess.app", 5.4)
        case .onBattery:
            (status.state, status.percent, status.minutesToEmpty) = (.onBattery, 71, 290)
            flow = PowerFlow(charger: 0, battery: -5.3, mac: 5.3)
        }
        let facts = PowerWords.Facts(
            kind: kind, pluggedIn: status.state != .onBattery, percent: status.percent, limit: limit,
            minutesToEmpty: status.minutesToEmpty, battery: flow.battery, charger: flow.charger,
            chargerRating: status.adapterWatts, capacity: 36.5)
        let faces = AppFaces()
        snapshot = PowerSnapshot(
            flow: flow, kind: kind, status: status, limit: limit, maximumCapacity: 100, cycleCount: 12,
            detail: PowerWords.detail(facts),
            apps: apps.map { EnergyMonitor.Use(owner: $0.owner, amount: $0.watts, unit: .watts, face: faces.face(of: $0.owner)) })
    }
}
