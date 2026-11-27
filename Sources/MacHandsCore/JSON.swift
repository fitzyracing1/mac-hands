/// Tiny dependency-free JSON writer with stable key order.

public indirect enum JSONValue: Equatable {
    case string(String)
    case number(Double)
    case int(Int)
    case bool(Bool)
    case null
    case array([JSONValue])
    case object([(String, JSONValue)])

    public static func == (a: JSONValue, b: JSONValue) -> Bool { a.render() == b.render() }

    public func render(pretty: Bool = false, indent: Int = 0) -> String {
        let pad = pretty ? String(repeating: "  ", count: indent + 1) : ""
        let endPad = pretty ? String(repeating: "  ", count: indent) : ""
        let nl = pretty ? "\n" : ""
        let colon = pretty ? ": " : ":"
        switch self {
        case .string(let s): return JSONValue.quote(s)
        case .int(let i): return String(i)
        case .number(let d):
            if d.isNaN || d.isInfinite { return "null" }
            if d == d.rounded() && abs(d) < 1e15 { return String(Int(d)) }
            // Keep output short and stable: up to 6 decimals, trailing zeros trimmed.
            var s = String(format6(d))
            while s.contains(".") && (s.hasSuffix("0") || s.hasSuffix(".")) { s.removeLast() }
            return s
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        case .array(let a):
            if a.isEmpty { return "[]" }
            return "[" + nl + a.map { pad + $0.render(pretty: pretty, indent: indent + 1) }.joined(separator: "," + nl) + nl + endPad + "]"
        case .object(let o):
            if o.isEmpty { return "{}" }
            return "{" + nl + o.map { pad + JSONValue.quote($0.0) + colon + $0.1.render(pretty: pretty, indent: indent + 1) }.joined(separator: "," + nl) + nl + endPad + "}"
        }
    }

    static func quote(_ s: String) -> String {
        var r = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": r += "\\\""
            case "\\": r += "\\\\"
            case "\n": r += "\\n"
            case "\r": r += "\\r"
            case "\t": r += "\\t"
            default:
                if u.value < 0x20 {
                    let hex = String(u.value, radix: 16)
                    r += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                } else {
                    r.unicodeScalars.append(u)
                }
            }
        }
        return r + "\""
    }
}

/// Fixed 6-decimal formatting without Foundation.
func format6(_ d: Double) -> String {
    let neg = d < 0
    let scaled = (abs(d) * 1_000_000).rounded()
    let whole = Int(scaled / 1_000_000)
    let frac = Int(scaled.truncatingRemainder(dividingBy: 1_000_000))
    let f = String(frac)
    return (neg ? "-" : "") + String(whole) + "." + String(repeating: "0", count: 6 - f.count) + f
}
