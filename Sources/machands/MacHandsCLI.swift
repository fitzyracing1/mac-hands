import MacHandsCore

#if os(macOS)
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit

// MARK: - Output / errors

enum ExitCode: Int32 { case ok = 0, failure = 1, usage = 2, permission = 3 }

struct CLIError: Error {
    let code: ExitCode
    let message: String
    var hint: String? = nil
}

func emit(_ v: JSONValue) {
    print(v.render(pretty: false))
}

func fail(_ code: ExitCode, _ message: String, hint: String? = nil) -> Never {
    var obj: [(String, JSONValue)] = [("ok", .bool(false)), ("error", .string(message))]
    if let hint { obj.append(("hint", .string(hint))) }
    FileHandle.standardError.write((JSONValue.object(obj).render() + "\n").data(using: .utf8)!)
    exit(code.rawValue)
}

func pt(_ p: CGPoint) -> JSONValue { .object([("x", .number(Double(p.x))), ("y", .number(Double(p.y)))]) }
func rectJSON(_ r: CGRect) -> JSONValue {
    .object([("x", .number(Double(r.origin.x))), ("y", .number(Double(r.origin.y))),
             ("width", .number(Double(r.size.width))), ("height", .number(Double(r.size.height)))])
}

// MARK: - Permissions

func accessibilityGranted(prompt: Bool) -> Bool {
    let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
}

func screenRecordingGranted() -> Bool { CGPreflightScreenCaptureAccess() }

let settingsAccessibilityURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
let settingsScreenURL = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"

/// macOS attributes TCC permissions to the "responsible" app that launched us
/// (Terminal, iTerm, an agent host, ...). Walk our parent processes and report
/// the first one that is a real .app so the user knows what to tick.
func processInfo(_ pid: pid_t) -> (ppid: pid_t, name: String)? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
    let name = withUnsafeBytes(of: info.kp_proc.p_comm) { raw -> String in
        let bytes = raw.prefix { $0 != 0 }
        return String(decoding: bytes, as: UTF8.self)
    }
    return (info.kp_eproc.e_ppid, name)
}

func hostChain() -> (chain: [JSONValue], app: JSONValue) {
    var chain: [JSONValue] = []
    var app: JSONValue = .null
    var pid = getppid()
    var guardCount = 0
    while pid > 1 && guardCount < 32 {
        guardCount += 1
        guard let info = processInfo(pid) else { break }
        var path: String? = nil
        if let ra = NSRunningApplication(processIdentifier: pid) {
            path = ra.bundleURL?.path ?? ra.executableURL?.path
            if case .null = app, let url = ra.bundleURL, url.pathExtension == "app" {
                app = .object([
                    ("name", .string(ra.localizedName ?? url.deletingPathExtension().lastPathComponent)),
                    ("bundle_id", ra.bundleIdentifier.map(JSONValue.string) ?? .null),
                    ("path", .string(url.path)),
                    ("pid", .int(Int(pid))),
                ])
            }
        }
        chain.append(.object([("pid", .int(Int(pid))), ("name", .string(info.name)),
                              ("path", path.map(JSONValue.string) ?? .null)]))
        pid = info.ppid
    }
    return (chain, app)
}

func permissionReport(ax: Bool, screen: Bool) -> [(String, JSONValue)] {
    let host = hostChain()
    var fields: [(String, JSONValue)] = [
        ("ok", .bool(true)),
        ("accessibility", .bool(ax)),
        ("screen_recording", .bool(screen)),
        ("all_granted", .bool(ax && screen)),
        ("binary", .string(CommandLine.arguments[0])),
        ("permission_host_app", host.app),
        ("parent_processes", .array(host.chain)),
    ]
    if !(ax && screen) {
        fields.append(("how_to_fix", .string(
            "Open System Settings > Privacy & Security > Accessibility and > Screen & System Audio Recording, " +
            "turn ON the app that runs machands (see permission_host_app; e.g. Terminal), then quit and reopen that app.")))
        fields.append(("settings_urls", .array([.string(settingsAccessibilityURL), .string(settingsScreenURL)])))
    }
    return fields
}

func requireAccessibility() {
    if !accessibilityGranted(prompt: false) {
        let host = hostChain().app
        var who = "the app that launched machands"
        if case .object(let o) = host, let n = o.first(where: { $0.0 == "name" }), case .string(let s) = n.1 { who = s }
        fail(.permission, "Accessibility permission is not granted, so macOS would silently drop mouse/keyboard events.",
             hint: "System Settings > Privacy & Security > Accessibility: enable \(who), then restart it. Or run `machands request`.")
    }
}

// MARK: - Events

let eventSource = CGEventSource(stateID: .hidSystemState)

func post(_ e: CGEvent?) {
    guard let e else { fail(.failure, "could not create CGEvent") }
    e.post(tap: .cghidEventTap)
}

func pause(_ ms: Double) { if ms > 0 { usleep(useconds_t(ms * 1000)) } }

func currentCursor() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }

enum Button { case left, right, middle
    var cg: CGMouseButton { self == .left ? .left : self == .right ? .right : .center }
    var down: CGEventType { self == .left ? .leftMouseDown : self == .right ? .rightMouseDown : .otherMouseDown }
    var up: CGEventType { self == .left ? .leftMouseUp : self == .right ? .rightMouseUp : .otherMouseUp }
    var dragged: CGEventType { self == .left ? .leftMouseDragged : self == .right ? .rightMouseDragged : .otherMouseDragged }
}

func button(_ a: ParsedArgs) -> Button {
    a.has("right") || a.has("r") ? .right : (a.has("middle") ? .middle : .left)
}

func mouse(_ type: CGEventType, _ p: CGPoint, _ b: Button, clickState: Int64 = 1) {
    let e = CGEvent(mouseEventSource: eventSource, mouseType: type, mouseCursorPosition: p, mouseButton: b.cg)
    e?.setIntegerValueField(.mouseEventClickState, value: clickState)
    e?.flags = []
    post(e)
}

func moveTo(_ p: CGPoint) {
    mouse(.mouseMoved, p, .left)
    // Also warp, so the move lands even if the event is coalesced.
    CGWarpMouseCursorPosition(p)
    CGAssociateMouseAndMouseCursorPosition(1)
}

func keyEvent(_ code: CGKeyCode, down: Bool, flags: CGEventFlags) {
    let e = CGEvent(keyboardEventSource: eventSource, virtualKey: code, keyDown: down)
    e?.flags = flags
    post(e)
}

func cgFlags(_ m: Modifiers) -> CGEventFlags {
    var f: CGEventFlags = []
    if m.contains(.command) { f.insert(.maskCommand) }
    if m.contains(.shift) { f.insert(.maskShift) }
    if m.contains(.option) { f.insert(.maskAlternate) }
    if m.contains(.control) { f.insert(.maskControl) }
    if m.contains(.function) { f.insert(.maskSecondaryFn) }
    return f
}

func pressChord(_ chord: KeyChord, holdMs: Double = 20) {
    var held: Modifiers = []
    let order = Modifiers.pressOrder.filter { chord.modifiers.contains($0) }
    for m in order {
        held.insert(m)
        keyEvent(m.keyCode!, down: true, flags: cgFlags(held))
        pause(8)
    }
    let flags = cgFlags(chord.modifiers)
    // Arrow/navigation keys carry the numeric-pad + fn flags on real keyboards.
    var keyFlags = flags
    if (115...126).contains(chord.keyCode) { keyFlags.insert(.maskSecondaryFn); if chord.keyCode >= 123 { keyFlags.insert(.maskNumericPad) } }
    if chord.modifiers.contains(.function) == false && !(115...126).contains(chord.keyCode) { keyFlags.remove(.maskSecondaryFn) }
    keyEvent(chord.keyCode, down: true, flags: keyFlags)
    pause(holdMs)
    keyEvent(chord.keyCode, down: false, flags: keyFlags)
    for m in order.reversed() {
        pause(8)
        held.remove(m)
        keyEvent(m.keyCode!, down: false, flags: cgFlags(held))
    }
}

func typeText(_ text: String, delayMs: Double) {
    for chunk in TextChunker.chunks(text) {
        if chunk == "\n" || chunk == "\r" || chunk == "\r\n" {
            pressChord(KeyChord(modifiers: [], keyCode: 36, keyName: "return"))
        } else if chunk == "\t" {
            pressChord(KeyChord(modifiers: [], keyCode: 48, keyName: "tab"))
        } else {
            let units = Array(chunk.utf16)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: down)
                e?.flags = []
                units.withUnsafeBufferPointer { buf in
                    e?.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: buf.baseAddress)
                }
                post(e)
                pause(4)
            }
        }
        pause(delayMs)
    }
}

// MARK: - Displays / screenshots

struct DisplayInfo {
    let index: Int
    let id: CGDirectDisplayID
    let bounds: CGRect   // global points, top-left origin
    let scale: Double    // backing pixels per point
    let isMain: Bool
}

func displays() -> [DisplayInfo] {
    var count: UInt32 = 0
    CGGetActiveDisplayList(0, nil, &count)
    var ids = [CGDirectDisplayID](repeating: 0, count: Int(max(count, 1)))
    CGGetActiveDisplayList(count, &ids, &count)
    ids = Array(ids.prefix(Int(count)))
    let main = CGMainDisplayID()
    ids.sort { ($0 == main ? 0 : 1, $0) < ($1 == main ? 0 : 1, $1) }
    return ids.enumerated().map { i, id in
        let b = CGDisplayBounds(id)
        var scale = 1.0
        if let mode = CGDisplayCopyDisplayMode(id), b.width > 0 {
            scale = Double(mode.pixelWidth) / Double(b.width)
        }
        return DisplayInfo(index: i, id: id, bounds: b, scale: scale, isMain: id == main)
    }
}

func displayJSON(_ d: DisplayInfo) -> JSONValue {
    .object([("index", .int(d.index)), ("display_id", .int(Int(d.id))), ("main", .bool(d.isMain)),
             ("bounds_points", rectJSON(d.bounds)), ("backing_scale", .number(d.scale))])
}

func resize(_ img: CGImage, to size: ImageSize) -> CGImage? {
    if img.width == size.width && img.height == size.height { return img }
    let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
                              space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.interpolationQuality = .high
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
    return ctx.makeImage()
}

func captureWithScreenCaptureKit(_ d: DisplayInfo, size: ImageSize, cursor: Bool) async throws -> CGImage {
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    guard let scd = content.displays.first(where: { $0.displayID == d.id }) else {
        throw CLIError(code: .failure, message: "ScreenCaptureKit did not list display \(d.id)")
    }
    let filter = SCContentFilter(display: scd, excludingWindows: [])
    let config = SCStreamConfiguration()
    config.width = size.width
    config.height = size.height
    config.showsCursor = cursor
    config.captureResolution = .best
    config.scalesToFit = true
    return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
}

func captureWithScreencapture(_ d: DisplayInfo, cursor: Bool) throws -> CGImage {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("machands-\(getpid())-\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: tmp) }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    var args = ["-x", "-D", String(d.index + 1), "-t", "png"]
    if cursor { args.append("-C") }
    args.append(tmp.path)
    p.arguments = args
    try p.run()
    p.waitUntilExit()
    guard p.terminationStatus == 0,
          let src = CGImageSourceCreateWithURL(tmp as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        throw CLIError(code: .failure, message: "screencapture fallback failed (status \(p.terminationStatus))")
    }
    return img
}

func writeImage(_ img: CGImage, to url: URL) throws {
    let ext = url.pathExtension.lowercased()
    let type = (ext == "jpg" || ext == "jpeg") ? "public.jpeg" : "public.png"
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil) else {
        throw CLIError(code: .failure, message: "cannot write \(url.path)")
    }
    let props: [CFString: Any] = type == "public.jpeg" ? [kCGImageDestinationLossyCompressionQuality: 0.85] : [:]
    CGImageDestinationAddImage(dest, img, props as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw CLIError(code: .failure, message: "cannot write \(url.path)") }
}

func screenshot(_ a: ParsedArgs) async {
    guard let path = a.positionals.first else { fail(.usage, "usage: machands screenshot <path> [--max 1600] [--display N]") }
    let maxSide: Int
    let index: Int
    do {
        maxSide = try a.int(option: "max", default: 1600)
        index = try a.int(option: "display", default: 0)
    } catch { fail(.usage, "\(error)") }
    if !screenRecordingGranted() && !a.has("force") {
        fail(.permission, "Screen Recording permission is not granted; macOS would return only the wallpaper.",
             hint: "System Settings > Privacy & Security > Screen & System Audio Recording: enable the app that runs machands, then restart it. Or run `machands request`. Use --force to capture anyway.")
    }
    let all = displays()
    guard index >= 0 && index < all.count else { fail(.usage, "no display \(index); have \(all.count) (see `machands displays`)") }
    let d = all[index]
    let size = Mapping.targetSize(pointsWidth: Double(d.bounds.width), pointsHeight: Double(d.bounds.height),
                                  backingScale: d.scale, maxSide: maxSide)
    let cursor = a.has("cursor")
    var method = "screencapturekit"
    var image: CGImage
    var warning: String? = nil
    do {
        image = try await captureWithScreenCaptureKit(d, size: size, cursor: cursor)
    } catch {
        warning = "ScreenCaptureKit failed (\(error.localizedDescription)); used /usr/sbin/screencapture"
        method = "screencapture"
        do { image = try captureWithScreencapture(d, cursor: cursor) } catch { fail(.failure, "screenshot failed: \(error)") }
    }
    if image.width != size.width || image.height != size.height, let r = resize(image, to: size) { image = r }
    let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    do { try writeImage(image, to: url) } catch { fail(.failure, "\((error as? CLIError)?.message ?? "\(error)")") }

    let img = ImageSize(width: image.width, height: image.height)
    let disp = Rect(x: Double(d.bounds.origin.x), y: Double(d.bounds.origin.y),
                    width: Double(d.bounds.width), height: Double(d.bounds.height))
    let ppp = Mapping.pointsPerPixel(display: disp, image: img)
    var fields: [(String, JSONValue)] = [
        ("ok", .bool(true)),
        ("path", .string(url.path)),
        ("method", .string(method)),
        ("display", .int(d.index)),
        ("display_id", .int(Int(d.id))),
        ("display_bounds_points", rectJSON(d.bounds)),
        ("backing_scale", .number(d.scale)),
        ("image_width", .int(img.width)),
        ("image_height", .int(img.height)),
        ("scale", .number(Double(img.width) / disp.width)),
        ("points_per_pixel_x", .number(ppp.x)),
        ("points_per_pixel_y", .number(ppp.y)),
        ("mapping", .string("screen_x = \(JSONValue.number(disp.x).render()) + img_x * \(JSONValue.number(ppp.x).render()); " +
                            "screen_y = \(JSONValue.number(disp.y).render()) + img_y * \(JSONValue.number(ppp.y).render())")),
    ]
    if let warning { fields.append(("warning", .string(warning))) }
    let meta = JSONValue.object(fields)
    if !a.has("no-meta") {
        try? (meta.render(pretty: true) + "\n").write(toFile: url.path + ".json", atomically: true, encoding: .utf8)
    }
    emit(meta)
}

func mapCommand(_ a: ParsedArgs) {
    do {
        let ix = try a.double(0, "ix"), iy = try a.double(1, "iy")
        guard let metaPath = a.options["meta"] else { throw UsageError("--meta <screenshot.png.json> is required") }
        let data = try Data(contentsOf: URL(fileURLWithPath: (metaPath as NSString).expandingTildeInPath))
        guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let b = o["display_bounds_points"] as? [String: Double],
              let w = o["image_width"] as? Int, let h = o["image_height"] as? Int,
              let bx = b["x"], let by = b["y"], let bw = b["width"], let bh = b["height"] else {
            throw UsageError("\(metaPath) is not a machands screenshot metadata file")
        }
        let p = Mapping.imageToScreen(ix, iy, display: Rect(x: bx, y: by, width: bw, height: bh), image: ImageSize(width: w, height: h))
        emit(.object([("ok", .bool(true)), ("x", .number(p.x.rounded())), ("y", .number(p.y.rounded())),
                      ("x_exact", .number(p.x)), ("y_exact", .number(p.y))]))
    } catch let e as UsageError { fail(.usage, e.description) } catch { fail(.failure, "\(error)") }
}

// MARK: - Windows / apps

func windows(_ a: ParsedArgs) {
    let opts: CGWindowListOption = a.has("all") ? [.optionOnScreenOnly] : [.optionOnScreenOnly, .excludeDesktopElements]
    guard let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else {
        fail(.failure, "CGWindowListCopyWindowInfo returned nothing")
    }
    var out: [JSONValue] = []
    for w in list {
        let layer = w[kCGWindowLayer as String] as? Int ?? 0
        if !a.has("all") && layer != 0 { continue }
        var bounds = CGRect.zero
        if let bd = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: bd as CFDictionary) { bounds = r }
        if !a.has("all") && (bounds.width < 2 || bounds.height < 2) { continue }
        let title = w[kCGWindowName as String] as? String
        out.append(.object([
            ("app", .string(w[kCGWindowOwnerName as String] as? String ?? "")),
            ("pid", .int(w[kCGWindowOwnerPID as String] as? Int ?? 0)),
            ("window_id", .int(w[kCGWindowNumber as String] as? Int ?? 0)),
            ("title", title.map(JSONValue.string) ?? .null),
            ("layer", .int(layer)),
            ("bounds", rectJSON(bounds)),
        ]))
    }
    var fields: [(String, JSONValue)] = [("ok", .bool(true)), ("count", .int(out.count)), ("windows", .array(out))]
    if !screenRecordingGranted() {
        fields.append(("note", .string("Window titles are hidden by macOS until Screen Recording is granted.")))
    }
    emit(.object(fields))
}

func appJSON(_ app: NSRunningApplication?) -> JSONValue {
    guard let app else { return .null }
    return .object([("name", .string(app.localizedName ?? "")), ("bundle_id", app.bundleIdentifier.map(JSONValue.string) ?? .null),
                    ("pid", .int(Int(app.processIdentifier)))])
}

func spin(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

func runTool(_ path: String, _ args: [String]) -> String? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { return nil }
    return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// The focused app, asked fresh each time. NSWorkspace.frontmostApplication is
/// only refreshed by run-loop notifications, so in a short-lived CLI it is often
/// stale; prefer the Accessibility API, then Launch Services (lsappinfo).
func frontmostPID() -> pid_t? {
    if AXIsProcessTrusted() {
        let sys = AXUIElementCreateSystemWide()
        var v: CFTypeRef?
        if AXUIElementCopyAttributeValue(sys, kAXFocusedApplicationAttribute as CFString, &v) == .success,
           let el = v, CFGetTypeID(el) == AXUIElementGetTypeID() {
            var pid: pid_t = 0
            if AXUIElementGetPid(el as! AXUIElement, &pid) == .success, pid > 0 { return pid }
        }
    }
    if let asn = runTool("/usr/bin/lsappinfo", ["front"]), !asn.isEmpty,
       let info = runTool("/usr/bin/lsappinfo", ["info", "-only", "pid", asn]),
       let eq = info.lastIndex(of: "=") {
        let digits = info[info.index(after: eq)...].filter(\.isNumber)
        if let pid = pid_t(digits), pid > 0 { return pid }
    }
    return nil
}

func frontmostApp() -> NSRunningApplication? {
    if let pid = frontmostPID(), let app = NSRunningApplication(processIdentifier: pid) { return app }
    spin(0.05)
    return NSWorkspace.shared.frontmostApplication
}

func focus(_ a: ParsedArgs) {
    guard let name = a.positionals.first, !name.isEmpty else { fail(.usage, "usage: machands focus <AppName|bundle.id>") }
    let lower = name.lowercased()
    let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited }
    let match = apps.first { ($0.localizedName ?? "").lowercased() == lower || ($0.bundleIdentifier ?? "").lowercased() == lower }
        ?? apps.first { ($0.localizedName ?? "").lowercased().hasPrefix(lower) }
    var launched = false
    if let app = match {
        if app.isHidden { app.unhide() }
        app.activate(options: [.activateAllWindows])
        spin(0.4)
    }
    if frontmostApp()?.processIdentifier != match?.processIdentifier || match == nil {
        // Fallback (also launches apps that aren't running): `open -a` / `open -b`.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        if let bid = match?.bundleIdentifier { p.arguments = ["-b", bid] }
        else if name.contains(".") && !name.contains(" ") && !name.hasSuffix(".app") { p.arguments = ["-b", name] }
        else { p.arguments = ["-a", name] }
        let errPipe = Pipe()
        p.standardError = errPipe
        do { try p.run() } catch { fail(.failure, "could not run open: \(error)") }
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            let msg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            fail(.failure, "no running app or installed app named '\(name)'", hint: msg.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        launched = match == nil
        // Wait up to ~10s for it to come to the front (cold launches can be slow).
        for _ in 0..<50 {
            spin(0.2)
            if let f = frontmostApp(), (f.localizedName ?? "").lowercased() == lower || (f.bundleIdentifier ?? "").lowercased() == lower
                || f.processIdentifier == match?.processIdentifier { break }
        }
    }
    let front = frontmostApp()
    let ok = front.map { f in
        f.processIdentifier == match?.processIdentifier || (f.localizedName ?? "").lowercased().hasPrefix(lower)
            || (f.bundleIdentifier ?? "").lowercased() == lower
    } ?? false
    let result = JSONValue.object([("ok", .bool(ok)), ("requested", .string(name)), ("launched", .bool(launched)), ("frontmost", appJSON(front))])
    if ok { emit(result) } else {
        print(result.render())
        exit(ExitCode.failure.rawValue)
    }
}

// MARK: - Entry point

@main
struct MacHandsCLI {
    static func main() async {
        var argv = Array(CommandLine.arguments.dropFirst())
        guard let cmd = argv.first else {
            print(MacHands.usage)
            exit(ExitCode.usage.rawValue)
        }
        argv.removeFirst()
        switch cmd {
        case "-h", "--help", "help":
            print(MacHands.usage)
        case "-v", "--version", "version":
            print("machands \(MacHands.version)")
        default:
            await run(cmd, argv)
        }
        exit(ExitCode.ok.rawValue)
    }

    static func parse(_ argv: [String], _ valueOptions: Set<String> = []) -> ParsedArgs {
        do { return try ArgParser.parse(argv, valueOptions: valueOptions) } catch { fail(.usage, "\(error)") }
    }

    static func point(_ a: ParsedArgs, _ i: Int) -> CGPoint {
        do { return CGPoint(x: try a.double(i, "x"), y: try a.double(i + 1, "y")) } catch { fail(.usage, "\(error)") }
    }

    static func run(_ cmd: String, _ argv: [String]) async {
        switch cmd {
        case "check":
            let a = parse(argv)
            let ax = accessibilityGranted(prompt: false), sr = screenRecordingGranted()
            emit(.object(permissionReport(ax: ax, screen: sr)))
            if a.has("strict") && !(ax && sr) { exit(ExitCode.permission.rawValue) }

        case "request":
            let a = parse(argv)
            let ax = accessibilityGranted(prompt: true)
            let sr = screenRecordingGranted() || CGRequestScreenCaptureAccess()
            if a.has("open") {
                if !ax, let u = URL(string: settingsAccessibilityURL) { NSWorkspace.shared.open(u) }
                if !sr, let u = URL(string: settingsScreenURL) { NSWorkspace.shared.open(u) }
            }
            var r = permissionReport(ax: ax, screen: sr)
            r.append(("note", .string("If prompts appeared, enable the app in System Settings, then quit and reopen it; macOS only re-reads these permissions on relaunch.")))
            emit(.object(r))

        case "screenshot", "shot":
            await screenshot(parse(argv, ["max", "display"]))

        case "map":
            mapCommand(parse(argv, ["meta"]))

        case "displays":
            emit(.object([("ok", .bool(true)), ("displays", .array(displays().map(displayJSON)))]))

        case "cursor", "pos":
            let p = currentCursor()
            let d = displays().first { $0.bounds.contains(p) }
            emit(.object([("ok", .bool(true)), ("x", .number(Double(p.x))), ("y", .number(Double(p.y))),
                          ("display", d.map { .int($0.index) } ?? .null)]))

        case "move":
            let a = parse(argv); requireAccessibility()
            let p = point(a, 0); moveTo(p)
            emit(.object([("ok", .bool(true)), ("moved_to", pt(p))]))

        case "click":
            let a = parse(argv, ["count"]); requireAccessibility()
            let p = point(a, 0); let b = button(a)
            var count = (try? a.int(option: "count", default: 1)) ?? 1
            if a.has("double") || a.has("d") { count = 2 }
            if a.has("triple") { count = 3 }
            moveTo(p); pause(30)
            for i in 1...max(1, count) {
                mouse(b.down, p, b, clickState: Int64(i)); pause(25)
                mouse(b.up, p, b, clickState: Int64(i)); pause(40)
            }
            emit(.object([("ok", .bool(true)), ("clicked", pt(p)),
                          ("button", .string(b == .left ? "left" : b == .right ? "right" : "middle")), ("count", .int(max(1, count)))]))

        case "down", "up":
            let a = parse(argv); requireAccessibility()
            let p = point(a, 0); let b = button(a)
            if cmd == "down" { moveTo(p); pause(20) }
            mouse(cmd == "down" ? b.down : b.up, p, b)
            emit(.object([("ok", .bool(true)), (cmd, pt(p))]))

        case "drag":
            let a = parse(argv, ["steps", "duration"]); requireAccessibility()
            let p1 = point(a, 0), p2 = point(a, 2); let b = button(a)
            let steps = max(1, (try? a.int(option: "steps", default: 20)) ?? 20)
            let durMs = ((try? a.double(option: "duration", default: 0.3)) ?? 0.3) * 1000
            moveTo(p1); pause(50)
            mouse(b.down, p1, b); pause(80)
            for i in 1...steps {
                let t = Double(i) / Double(steps)
                let p = CGPoint(x: p1.x + (p2.x - p1.x) * t, y: p1.y + (p2.y - p1.y) * t)
                mouse(b.dragged, p, b)
                pause(durMs / Double(steps))
            }
            pause(50)
            mouse(b.up, p2, b)
            emit(.object([("ok", .bool(true)), ("from", pt(p1)), ("to", pt(p2)), ("steps", .int(steps))]))

        case "scroll":
            let a = parse(argv); requireAccessibility()
            let dx: Double, dy: Double
            do { dx = try a.double(0, "dx"); dy = try a.double(1, "dy") } catch { fail(.usage, "\(error)") }
            let units: CGScrollEventUnit = a.has("lines") ? .line : .pixel
            let e = CGEvent(scrollWheelEvent2Source: eventSource, units: units, wheelCount: 2,
                            wheel1: Int32(clamping: Int(dy.rounded())), wheel2: Int32(clamping: Int(dx.rounded())), wheel3: 0)
            post(e)
            emit(.object([("ok", .bool(true)), ("dx", .number(dx)), ("dy", .number(dy)),
                          ("units", .string(a.has("lines") ? "lines" : "pixels")), ("at", pt(currentCursor()))]))

        case "type":
            let a = parse(argv, ["delay"]); requireAccessibility()
            let text = a.positionals.joined(separator: " ")
            guard !text.isEmpty else { fail(.usage, "usage: machands type \"text\"") }
            typeText(text, delayMs: (try? a.double(option: "delay", default: 10)) ?? 10)
            emit(.object([("ok", .bool(true)), ("typed_chars", .int(text.count))]))

        case "key", "keys":
            let a = parse(argv, ["delay"]); requireAccessibility()
            guard !a.positionals.isEmpty else { fail(.usage, "usage: machands key <chord> [<chord>...]  e.g. cmd+shift+4") }
            var chords: [KeyChord] = []
            for s in a.positionals {
                do { chords.append(try KeyMap.parse(s)) } catch { fail(.usage, "\(error)") }
            }
            let delay = (try? a.double(option: "delay", default: 60)) ?? 60
            for (i, c) in chords.enumerated() {
                pressChord(c)
                if i < chords.count - 1 { pause(delay) }
            }
            emit(.object([("ok", .bool(true)), ("pressed", .array(a.positionals.map(JSONValue.string)))]))

        case "windows":
            windows(parse(argv))

        case "focus", "activate":
            focus(parse(argv))

        case "frontmost":
            emit(.object([("ok", .bool(true)), ("app", appJSON(frontmostApp()))]))

        case "sleep", "wait":
            let a = parse(argv)
            let s = (try? a.double(0, "seconds")) ?? 0.5
            pause(s * 1000)
            emit(.object([("ok", .bool(true)), ("slept", .number(s))]))

        default:
            fail(.usage, "unknown command '\(cmd)'", hint: "run `machands --help`")
        }
    }
}

#else

import Foundation

@main
struct MacHandsCLI {
    static func main() {
        print("machands \(MacHands.version) only runs on macOS.")
    }
}

#endif
