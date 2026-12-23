#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Where everything in the power picture goes, in points with (0, 0) at the top left: sources on
/// the left, what they feed on the right, and a ribbon for each stream of power in between. A
/// ribbon is as wide as its share of the power.
struct FlowLayout: Equatable {
    enum Part: String { case charger, battery, mac }
    enum Side { case left, right }

    struct Node: Equatable {
        var part: Part
        var side: Side
        var watts: Double
        /// Center of its tile.
        var center: CGPoint
    }

    struct Ribbon: Equatable {
        var source: Part
        var target: Part
        var watts: Double
        /// Middle of the ribbon at both ends.
        var start: CGPoint
        var end: CGPoint
        var width: CGFloat

        /// Nothing flows here right now.
        var isIdle: Bool { watts <= 0 }
    }

    static let size = CGSize(width: 308, height: 112)
    static let tile: CGFloat = 32
    static let tileRadius: CGFloat = 9
    /// Outer edge of the tiles, from the left and from the right.
    static let tileInset: CGFloat = 78
    /// Space between a tile and its number.
    static let labelGap: CGFloat = 8
    /// Space between a tile and its ribbon.
    static let ribbonGap: CGFloat = 4
    /// Width of all ribbons on one side together.
    static let ribbonWidth: CGFloat = 22
    static let thinnest: CGFloat = 2.5
    private static let upper: CGFloat = 30
    private static let middle: CGFloat = 56
    private static let lower: CGFloat = 82

    private(set) var nodes: [Node] = []
    private(set) var ribbons: [Ribbon] = []

    init(flow: PowerFlow, kind: FlowKind) {
        switch kind {
        case .charging, .resting:
            // One source, two places to go. The battery's ribbon stays, even with nothing on it.
            add(.charger, .left, flow.charger, Self.middle)
            add(.battery, .right, flow.battery, Self.upper)
            add(.mac, .right, flow.mac, Self.lower)
            let widths = Self.widths(flow.battery, flow.mac)
            let top = Self.middle - (widths.0 + widths.1) / 2
            connect(.charger, .battery, flow.battery, top + widths.0 / 2, Self.upper, widths.0)
            connect(.charger, .mac, flow.mac, top + widths.0 + widths.1 / 2, Self.lower, widths.1)
        case .draining:
            // Two sources for the Mac.
            add(.charger, .left, flow.charger, Self.upper)
            add(.battery, .left, -flow.battery, Self.lower)
            add(.mac, .right, flow.mac, Self.middle)
            let widths = Self.widths(flow.charger, -flow.battery)
            let top = Self.middle - (widths.0 + widths.1) / 2
            connect(.charger, .mac, flow.charger, Self.upper, top + widths.0 / 2, widths.0)
            connect(.battery, .mac, -flow.battery, Self.lower, top + widths.0 + widths.1 / 2, widths.1)
        case .onBattery:
            add(.battery, .left, flow.mac, Self.middle)
            add(.mac, .right, flow.mac, Self.middle)
            connect(.battery, .mac, flow.mac, Self.middle, Self.middle, Self.ribbonWidth)
        }
    }

    private mutating func add(_ part: Part, _ side: Side, _ watts: Double, _ y: CGFloat) {
        let x = side == .left ? Self.tileInset + Self.tile / 2 : Self.size.width - Self.tileInset - Self.tile / 2
        nodes.append(Node(part: part, side: side, watts: max(0, watts), center: CGPoint(x: x, y: y)))
    }

    private mutating func connect(_ source: Part, _ target: Part, _ watts: Double, _ startY: CGFloat, _ endY: CGFloat, _ width: CGFloat) {
        let edge = Self.tileInset + Self.tile + Self.ribbonGap
        ribbons.append(Ribbon(source: source, target: target, watts: max(0, watts),
                              start: CGPoint(x: edge, y: startY), end: CGPoint(x: Self.size.width - edge, y: endY), width: width))
    }

    /// Splits the full width between two streams by their watts. A small stream stays visible, and
    /// one that carries nothing takes no room.
    private static func widths(_ first: Double, _ second: Double) -> (CGFloat, CGFloat) {
        let first = max(0, first), second = max(0, second)
        guard first + second > 0 else { return (0, ribbonWidth) }
        func width(_ watts: Double) -> CGFloat {
            watts <= 0 ? 0 : max(thinnest, ribbonWidth * CGFloat(watts / (first + second)))
        }
        return (width(first), width(second))
    }

    // MARK: - Dots

    static let dotSpacing: CGFloat = 11

    /// How fast the dots move, in points per second. More watts, more speed, but 100 watts
    /// shouldn't be a blur next to one.
    static func dotSpeed(watts: Double) -> Double {
        10 + 9 * log2(1 + max(0, watts))
    }

    static func dotSize(ribbonWidth: CGFloat) -> CGFloat {
        min(3.4, max(2, ribbonWidth / 2))
    }

    /// The point a share (0...1) of the way along the middle of a ribbon.
    static func point(on ribbon: Ribbon, at share: CGFloat) -> CGPoint {
        let bend = (ribbon.start.x + ribbon.end.x) / 2
        let left = 1 - share
        let a = left * left * left, b = 3 * left * left * share, c = 3 * left * share * share, d = share * share * share
        return CGPoint(x: a * ribbon.start.x + (b + c) * bend + d * ribbon.end.x,
                       y: (a + b) * ribbon.start.y + (c + d) * ribbon.end.y)
    }

    static func length(of ribbon: Ribbon) -> CGFloat {
        distances(along: ribbon).last ?? 0
    }

    /// Dots at even distances down the middle of a ribbon.
    static func dots(on ribbon: Ribbon, spacing: CGFloat) -> [CGPoint] {
        let distances = distances(along: ribbon)
        guard let length = distances.last, length > 0 else { return [] }
        let count = max(1, Int((length / spacing).rounded()))
        var step = 1
        return (0..<count).map { index in
            let distance = length * (CGFloat(index) + 0.5) / CGFloat(count)
            while step < steps, distances[step] < distance { step += 1 }
            let before = distances[step - 1]
            let part = (distance - before) / max(distances[step] - before, 0.001)
            return point(on: ribbon, at: (CGFloat(step - 1) + part) / CGFloat(steps))
        }
    }

    private static let steps = 24

    /// How far along the ribbon each of its steps is.
    private static func distances(along ribbon: Ribbon) -> [CGFloat] {
        var distances: [CGFloat] = [0]
        var last = ribbon.start
        for step in 1...steps {
            let next = point(on: ribbon, at: CGFloat(step) / CGFloat(steps))
            distances.append(distances[step - 1] + hypot(next.x - last.x, next.y - last.y))
            last = next
        }
        return distances
    }
}
