/// Key chord parsing ("cmd+shift+4", "return", "ctrl+c") into macOS virtual
/// key codes (US ANSI layout) and modifier flags. Pure Swift so it can be
/// unit-tested anywhere.

public struct Modifiers: OptionSet, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let command = Modifiers(rawValue: 1 << 0)
    public static let shift   = Modifiers(rawValue: 1 << 1)
    public static let option  = Modifiers(rawValue: 1 << 2)
    public static let control = Modifiers(rawValue: 1 << 3)
    public static let function = Modifiers(rawValue: 1 << 4)

    /// Order in which modifier keys are pressed (and released in reverse).
    public static let pressOrder: [Modifiers] = [.control, .option, .shift, .command, .function]

    /// Virtual key code of the left-hand modifier key.
    public var keyCode: UInt16? {
        switch self {
        case .command: return 55
        case .shift: return 56
        case .option: return 58
        case .control: return 59
        case .function: return 63
        default: return nil
        }
    }
}

public struct KeyChord: Equatable, Sendable {
    public var modifiers: Modifiers
    public var keyCode: UInt16
    public var keyName: String
    public init(modifiers: Modifiers, keyCode: UInt16, keyName: String) {
        self.modifiers = modifiers
        self.keyCode = keyCode
        self.keyName = keyName
    }
}

public enum KeyParseError: Error, Equatable, CustomStringConvertible {
    case empty
    case unknownKey(String)
    case onlyModifiers(String)
    case multipleKeys(String)

    public var description: String {
        switch self {
        case .empty: return "empty key chord"
        case .unknownKey(let k): return "unknown key '\(k)' (try: \(KeyMap.sampleNames))"
        case .onlyModifiers(let c): return "chord '\(c)' has modifiers but no key"
        case .multipleKeys(let c): return "chord '\(c)' has more than one non-modifier key"
        }
    }
}

public enum KeyMap {
    public static let modifierNames: [String: Modifiers] = [
        "cmd": .command, "command": .command, "meta": .command, "super": .command, "⌘": .command,
        "shift": .shift, "⇧": .shift,
        "alt": .option, "opt": .option, "option": .option, "⌥": .option,
        "ctrl": .control, "control": .control, "ctl": .control, "⌃": .control,
        "fn": .function,
    ]

    /// macOS virtual key codes (kVK_* from HIToolbox/Events.h), ANSI layout.
    public static let keyCodes: [String: UInt16] = {
        var m: [String: UInt16] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
            "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
            "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26,
            "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
            "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44,
            "n": 45, "m": 46, ".": 47, "`": 50,
            "return": 36, "enter": 36, "ret": 36,
            "kpenter": 76,
            "tab": 48,
            "space": 49, "spc": 49,
            "delete": 51, "backspace": 51, "bksp": 51,
            "forwarddelete": 117, "fwddelete": 117, "del": 117,
            "esc": 53, "escape": 53,
            "home": 115, "end": 119, "pageup": 116, "pgup": 116, "pagedown": 121, "pgdn": 121,
            "left": 123, "right": 124, "down": 125, "up": 126,
            "capslock": 57,
            "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100,
            "f9": 101, "f10": 109, "f11": 103, "f12": 111,
            "f13": 105, "f14": 107, "f15": 113, "f16": 106, "f17": 64, "f18": 79, "f19": 80, "f20": 90,
            "volumeup": 72, "volumedown": 73, "mute": 74,
            "help": 114,
        ]
        m["minus"] = 27; m["equal"] = 24; m["equals"] = 24; m["comma"] = 43; m["period"] = 47
        m["slash"] = 44; m["backslash"] = 42; m["semicolon"] = 41; m["quote"] = 39
        m["grave"] = 50; m["backtick"] = 50; m["leftbracket"] = 33; m["rightbracket"] = 30
        m["plus"] = 24 // "cmd+plus" == cmd+= on ANSI
        m["arrowleft"] = 123; m["arrowright"] = 124; m["arrowup"] = 126; m["arrowdown"] = 125
        return m
    }()

    public static let sampleNames = "a-z, 0-9, return, tab, esc, space, delete, forwarddelete, up, down, left, right, home, end, pageup, pagedown, f1-f20, plus cmd/shift/alt/ctrl/fn"

    /// Parse a chord such as "cmd+shift+4", "Return", "ctrl+c", "cmd++" .
    public static func parse(_ chord: String) throws -> KeyChord {
        let trimmed = chord.trimmingSpaces()
        guard !trimmed.isEmpty else { throw KeyParseError.empty }

        // Split on "+", but allow a literal "+" key at the end ("cmd++").
        var parts: [String] = []
        var current = ""
        for ch in trimmed {
            if ch == "+" {
                if current.isEmpty {
                    // "++" or leading "+": treat as the plus key.
                    parts.append("plus")
                } else {
                    parts.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { parts.append(current) }
        // "cmd++" yields ["cmd", "plus"]; a lone "+" yields ["plus"].

        var mods: Modifiers = []
        var key: (String, UInt16)?
        for raw in parts {
            let p = raw.trimmingSpaces().lowercased()
            if p.isEmpty { continue }
            if let m = modifierNames[p] {
                mods.insert(m)
                continue
            }
            guard let code = keyCodes[p] else { throw KeyParseError.unknownKey(raw) }
            if key != nil { throw KeyParseError.multipleKeys(chord) }
            key = (p, code)
        }
        guard let (name, code) = key else { throw KeyParseError.onlyModifiers(chord) }
        return KeyChord(modifiers: mods, keyCode: code, keyName: name)
    }
}

extension String {
    func trimmingSpaces() -> String {
        var s = Substring(self)
        while let f = s.first, f == " " || f == "\t" || f == "\n" { s = s.dropFirst() }
        while let l = s.last, l == " " || l == "\t" || l == "\n" { s = s.dropLast() }
        return String(s)
    }
}
