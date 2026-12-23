import Foundation

/// One reading from the SMC, the chip that looks after power in a Mac: a four-letter type and
/// the bytes that belong to it.
struct SMCValue: Equatable {
    var type: String
    var bytes: [UInt8]

    #if arch(arm64)
    static let lowByteFirst = true
    #else
    static let lowByteFirst = false
    #endif

    /// The reading as a number. nil for types that aren't numbers, or that Volt doesn't need.
    ///
    /// Whole numbers are stored low byte first on Apple silicon and high byte first on Intel.
    /// Decimal numbers ("flt ") are low byte first on both.
    func number(lowByteFirst: Bool = SMCValue.lowByteFirst) -> Double? {
        switch type {
        case "flt ":
            guard let bits = whole(count: 4, lowByteFirst: true) else { return nil }
            let value = Float(bitPattern: UInt32(truncatingIfNeeded: bits))
            return value.isFinite ? Double(value) : nil
        case "ui8 ": return whole(count: 1, lowByteFirst: lowByteFirst).map { Double($0) }
        case "ui16": return whole(count: 2, lowByteFirst: lowByteFirst).map { Double($0) }
        case "ui32": return whole(count: 4, lowByteFirst: lowByteFirst).map { Double($0) }
        case "si8 ": return whole(count: 1, lowByteFirst: lowByteFirst).map { Double(Int8(truncatingIfNeeded: $0)) }
        case "si16": return whole(count: 2, lowByteFirst: lowByteFirst).map { Double(Int16(truncatingIfNeeded: $0)) }
        case "si32": return whole(count: 4, lowByteFirst: lowByteFirst).map { Double(Int32(truncatingIfNeeded: $0)) }
        default: return fixedPoint
        }
    }

    private func whole(count: Int, lowByteFirst: Bool) -> UInt64? {
        guard bytes.count >= count else { return nil }
        let used = bytes.prefix(count)
        let highToLow: [UInt8] = lowByteFirst ? used.reversed() : Array(used)
        var value: UInt64 = 0
        for byte in highToLow {
            value = value << 8 | UInt64(byte)
        }
        return value
    }

    /// Older Macs store many sensors in 16 bits, high byte first, with the split between whole
    /// and fraction bits in the type's name: "sp78" is signed with 8 fraction bits, "fpe2" is
    /// unsigned with 2.
    private var fixedPoint: Double? {
        let letters = Array(type)
        guard letters.count == 4, letters[1] == "p", letters[0] == "s" || letters[0] == "f",
              let fractionBits = letters[3].hexDigitValue,
              let raw = whole(count: 2, lowByteFirst: false) else { return nil }
        let scale = Double(UInt64(1) << UInt64(fractionBits))
        if letters[0] == "s" {
            return Double(Int16(truncatingIfNeeded: raw)) / scale
        }
        return Double(raw) / scale
    }
}
