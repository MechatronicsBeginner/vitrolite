import Foundation

enum ProtobufError: Error { case truncated, unknownWireType(Int) }

/// A minimal Protocol Buffers reader. A message is a run of (field number,
/// wire type, value) triples; callers look at the fields they care about.
struct ProtobufMessage {
    enum Value {
        case number(UInt64)
        case float(Float)
        case bytes(ProtobufMessage)

        var int: Int { if case .number(let n) = self { Int(truncatingIfNeeded: n) } else { 0 } }
        var double: Double { if case .float(let f) = self { Double(f) } else { 0 } }
        var message: ProtobufMessage? { if case .bytes(let m) = self { m } else { nil } }
        var string: String { message?.string ?? "" }
    }

    private let data: [UInt8]
    private let range: Range<Int>

    init(_ data: Data) { self.data = [UInt8](data); range = 0..<data.count }
    private init(data: [UInt8], range: Range<Int>) { self.data = data; self.range = range }

    var string: String { String(decoding: data[range], as: UTF8.self) }

    func forEach(_ body: (_ field: Int, _ value: Value) throws -> Void) throws {
        var at = range.lowerBound

        func varint() throws -> UInt64 {
            var result: UInt64 = 0, shift: UInt64 = 0
            while true {
                guard at < range.upperBound, shift < 64 else { throw ProtobufError.truncated }
                let byte = data[at]
                at += 1
                result |= UInt64(byte & 127) << shift
                if byte & 128 == 0 { return result }
                shift += 7
            }
        }
        func fixed(_ count: Int) throws -> UInt64 {
            guard at + count <= range.upperBound else { throw ProtobufError.truncated }
            defer { at += count }
            return (0..<count).reduce(0) { $0 | UInt64(data[at + $1]) << UInt64(8 * $1) }
        }

        while at < range.upperBound {
            let key = try varint()
            let field = Int(key >> 3)
            switch Int(key & 7) {
            case 0: try body(field, .number(try varint()))
            case 1: try body(field, .number(try fixed(8)))
            case 5: try body(field, .float(Float(bitPattern: UInt32(try fixed(4)))))
            case 2:
                let count = try varint()
                guard count <= UInt64(range.upperBound - at) else { throw ProtobufError.truncated }
                let end = at + Int(count)
                try body(field, .bytes(ProtobufMessage(data: data, range: at..<end)))
                at = end
            case let other: throw ProtobufError.unknownWireType(other)
            }
        }
    }
}
