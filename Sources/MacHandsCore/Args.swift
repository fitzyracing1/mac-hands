/// Minimal argument parser: positionals plus `--flag` and `--opt value` /
/// `--opt=value`. A bare "--" ends option parsing (so `type -- --help` types
/// the literal text "--help"). Negative numbers are positionals.

public struct ParsedArgs: Equatable {
    public var positionals: [String] = []
    public var flags: Set<String> = []
    public var options: [String: String] = [:]

    public func has(_ flag: String) -> Bool { flags.contains(flag) }

    public func double(_ i: Int, _ name: String) throws -> Double {
        guard i < positionals.count else { throw UsageError("missing <\(name)>") }
        guard let v = Double(positionals[i]), v.isFinite else {
            throw UsageError("<\(name)> must be a number, got '\(positionals[i])'")
        }
        return v
    }

    public func int(option: String, default d: Int) throws -> Int {
        guard let s = options[option] else { return d }
        guard let v = Int(s) else { throw UsageError("--\(option) must be an integer, got '\(s)'") }
        return v
    }

    public func double(option: String, default d: Double) throws -> Double {
        guard let s = options[option] else { return d }
        guard let v = Double(s), v.isFinite else { throw UsageError("--\(option) must be a number, got '\(s)'") }
        return v
    }
}

public struct UsageError: Error, CustomStringConvertible {
    public let description: String
    public init(_ d: String) { description = d }
}

public enum ArgParser {
    /// - valueOptions: option names that take a value (e.g. ["max", "display"]).
    public static func parse(_ argv: [String], valueOptions: Set<String> = []) throws -> ParsedArgs {
        var out = ParsedArgs()
        var i = 0
        var endOfOptions = false
        while i < argv.count {
            let a = argv[i]
            i += 1
            if endOfOptions { out.positionals.append(a); continue }
            if a == "--" { endOfOptions = true; continue }
            if a.hasPrefix("--") && a.count > 2 {
                let body = String(a.dropFirst(2))
                if let eq = body.firstIndex(of: "=") {
                    let name = String(body[..<eq])
                    out.options[name] = String(body[body.index(after: eq)...])
                } else if valueOptions.contains(body) {
                    guard i < argv.count else { throw UsageError("--\(body) needs a value") }
                    out.options[body] = argv[i]
                    i += 1
                } else {
                    out.flags.insert(body)
                }
                continue
            }
            if a.hasPrefix("-") && a.count > 1 && Double(a) == nil {
                // Short flags: -h, -r, -d
                out.flags.insert(String(a.dropFirst()))
                continue
            }
            out.positionals.append(a)
        }
        return out
    }
}
