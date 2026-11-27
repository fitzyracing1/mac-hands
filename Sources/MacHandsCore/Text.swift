/// Splits text into chunks of at most `maxUnits` UTF-16 code units without
/// breaking a grapheme cluster, so each chunk can be sent in one
/// CGEventKeyboardSetUnicodeString call (which accepts ~20 units reliably).
public enum TextChunker {
    public static func chunks(_ text: String, maxUnits: Int = 16) -> [String] {
        var out: [String] = []
        var cur = ""
        var curUnits = 0
        for ch in text {
            let n = String(ch).utf16.count
            // Newlines and tabs are sent as real Return/Tab key presses.
            if ch == "\n" || ch == "\r\n" || ch == "\r" || ch == "\t" {
                if !cur.isEmpty { out.append(cur); cur = ""; curUnits = 0 }
                out.append(String(ch))
                continue
            }
            if curUnits + n > maxUnits && !cur.isEmpty {
                out.append(cur); cur = ""; curUnits = 0
            }
            cur.append(ch); curUnits += n
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
}
