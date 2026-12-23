import Foundation
import IOKit

/// Asks the SMC for sensor readings. It can only read: Volt has no code that changes anything
/// in there.
///
/// Every question goes through the kernel, so this belongs on a background queue. Use one
/// instance from one queue.
final class SMC: @unchecked Sendable {
    private struct Layout {
        var size: Int
        var type: String
    }

    /// The message the SMC driver takes and returns is 80 bytes long. These are the places in it
    /// that matter here.
    private enum Place {
        static let key = 0
        static let size = 28
        static let type = 32
        static let result = 40
        static let command = 42
        static let bytes = 48
        static let length = 80
    }

    private static let readBytes: UInt8 = 5
    private static let readLayout: UInt8 = 9
    private static let keyNotFound: UInt8 = 0x84

    private var connection: io_connect_t = 0
    private var failures = 0
    /// Size and type of each key. They never change, so each is only asked for once.
    private var layouts: [String: Layout] = [:]
    /// Keys this Mac doesn't have.
    private var missing: Set<String> = []

    deinit {
        disconnect()
    }

    func number(_ key: String) -> Double? {
        value(key)?.number()
    }

    func value(_ key: String) -> SMCValue? {
        guard !missing.contains(key), let layout = layout(of: key) else { return nil }
        var message = Self.message(for: key, command: Self.readBytes)
        Self.put(UInt32(layout.size), into: &message, at: Place.size)
        guard let reply = send(message), reply[Place.result] == 0 else { return nil }
        let end = min(Place.bytes + layout.size, Place.length)
        return SMCValue(type: layout.type, bytes: Array(reply[Place.bytes..<end]))
    }

    private func layout(of key: String) -> Layout? {
        if let known = layouts[key] { return known }
        guard let reply = send(Self.message(for: key, command: Self.readLayout)) else { return nil }
        guard reply[Place.result] == 0 else {
            if reply[Place.result] == Self.keyNotFound { missing.insert(key) }
            return nil
        }
        let layout = Layout(size: Int(Self.get(from: reply, at: Place.size)), type: Self.letters(Self.get(from: reply, at: Place.type)))
        guard layout.size > 0, layout.size <= Place.length - Place.bytes else { return nil }
        layouts[key] = layout
        return layout
    }

    // MARK: - Talking to the driver

    private func send(_ message: [UInt8]) -> [UInt8]? {
        guard connect() else { return nil }
        var reply = [UInt8](repeating: 0, count: Place.length)
        var replySize = Place.length
        let status = IOConnectCallStructMethod(connection, 2, message, message.count, &reply, &replySize)
        guard status == kIOReturnSuccess else {
            // The connection can go stale while the Mac sleeps. A new one fixes that.
            failures += 1
            if failures >= 3 { disconnect() }
            return nil
        }
        failures = 0
        return reply
    }

    private func connect() -> Bool {
        if connection != 0 { return true }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        var opened: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &opened) == kIOReturnSuccess else { return false }
        connection = opened
        failures = 0
        return true
    }

    private func disconnect() {
        if connection != 0 { IOServiceClose(connection) }
        connection = 0
    }

    // MARK: - The message

    private static func message(for key: String, command: UInt8) -> [UInt8] {
        var message = [UInt8](repeating: 0, count: Place.length)
        // The key's four letters make one number, first letter highest.
        var code: UInt32 = 0
        for letter in key.utf8.prefix(4) {
            code = code << 8 | UInt32(letter)
        }
        put(code, into: &message, at: Place.key)
        message[Place.command] = command
        return message
    }

    private static func put(_ value: UInt32, into message: inout [UInt8], at place: Int) {
        for index in 0..<4 {
            message[place + index] = UInt8(truncatingIfNeeded: value >> UInt32(8 * index))
        }
    }

    private static func get(from message: [UInt8], at place: Int) -> UInt32 {
        var value: UInt32 = 0
        for index in (0..<4).reversed() {
            value = value << 8 | UInt32(message[place + index])
        }
        return value
    }

    private static func letters(_ code: UInt32) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> UInt32($0)) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
