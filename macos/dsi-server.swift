// RNDS-Stream server for macOS. Same protocol as the Linux server by gavff64 (MIT).
// Build and run:
//   swiftc -O -swift-version 5 dsi-server.swift -o dsi-server && ./dsi-server
import AppKit
import ScreenCaptureKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

let width = 205, height = 154      // the DSi client expects exactly this size
let quality = 0.65                 // 0.3 = faster and blurrier, 0.8 = sharper and slower
let mouseSpeed: CGFloat = 2

// DSi button bit -> macOS key code
let keys: [(Int, CGKeyCode)] = [
    (1 << 6, 13),   // Up    -> W
    (1 << 7, 1),    // Down  -> S
    (1 << 5, 0),    // Left  -> A
    (1 << 4, 2),    // Right -> D
    (1 << 0, 49),   // A     -> Space
    (1 << 1, 56),   // B     -> Left Shift
    (1 << 10, 14),  // X     -> E
    (1 << 11, 59),  // Y     -> Left Control
    (1 << 3, 53),   // Start -> Escape
    (1 << 2, 48)    // Select -> Tab
]
let leftButton = 1 << 9, rightButton = 1 << 8   // L and R

// Keeps the newest captured frame
final class Frames: NSObject, SCStreamOutput, SCStreamDelegate {
    private let lock = NSCondition()
    private var latest: CVPixelBuffer?
    private var number = 0
    private var stopped = false

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        lock.lock()
        latest = buffer
        number += 1
        lock.broadcast()
        lock.unlock()
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        print("Capture stopped: \(error.localizedDescription)")
        lock.lock()
        stopped = true
        lock.broadcast()
        lock.unlock()
    }

    // Waits briefly for a new frame; repeats the old one if the picture is still
    func next(after seen: Int) -> (CVPixelBuffer, Int)? {
        lock.lock()
        defer { lock.unlock() }
        let short = Date().addingTimeInterval(0.05)
        while number == seen && !stopped {
            if !lock.wait(until: short) { break }
        }
        let long = Date().addingTimeInterval(5)
        while latest == nil && !stopped {
            if !lock.wait(until: long) { break }
        }
        if stopped { return nil }
        guard let buffer = latest else { return nil }
        return (buffer, number)
    }
}

let context = CIContext()

func jpeg(_ buffer: CVPixelBuffer) -> [UInt8]? {
    let image = CIImage(cvPixelBuffer: buffer)
    guard let cg = context.createCGImage(image, from: image.extent) else { return nil }
    let data = NSMutableData()
    guard let out = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(out, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(out) else { return nil }
    return strip([UInt8](data as Data))
}

// Drops metadata and colour profile blocks the DSi does not need
func strip(_ b: [UInt8]) -> [UInt8] {
    var out: [UInt8] = [0xFF, 0xD8]
    var i = 2
    while i + 3 < b.count, b[i] == 0xFF {
        let marker = b[i + 1]
        if marker == 0xDA { break }
        let end = i + 2 + (Int(b[i + 2]) << 8) + Int(b[i + 3])
        if end > b.count { return b }
        if marker != 0xE1 && marker != 0xE2 { out += b[i..<end] }
        i = end
    }
    out += b[i...]
    return out
}

func sendAll(_ fd: Int32, _ bytes: [UInt8]) -> Bool {
    var sent = 0
    while sent < bytes.count {
        let n = bytes.withUnsafeBytes { send(fd, $0.baseAddress! + sent, bytes.count - sent, 0) }
        if n <= 0 { return false }
        sent += n
    }
    return true
}

func sendText(_ fd: Int32, _ text: String) -> Bool { sendAll(fd, [UInt8](text.utf8)) }

func readLine(_ fd: Int32) -> String? {
    var line: [UInt8] = []
    var c: UInt8 = 0
    while line.count < 4096 {
        if recv(fd, &c, 1, 0) <= 0 { return nil }
        if c == 10 { return String(decoding: line, as: UTF8.self) }
        if c != 13 { line.append(c) }
    }
    return nil
}

let source = CGEventSource(stateID: .hidSystemState)
let shiftBit = 1 << 1, controlBit = 1 << 11

func modifierFlags(_ held: Int) -> CGEventFlags {
    var flags: CGEventFlags = []
    if held & shiftBit != 0 { flags.insert(.maskShift) }
    if held & controlBit != 0 { flags.insert(.maskControl) }
    return flags
}

func key(_ code: CGKeyCode, _ down: Bool, flags: CGEventFlags) {
    guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
    event.flags = flags
    event.post(tap: .cghidEventTap)
}

func mouse(_ type: CGEventType, _ button: CGMouseButton, dx: CGFloat = 0, dy: CGFloat = 0, flags: CGEventFlags) {
    let now = CGEvent(source: nil)?.location ?? .zero
    let point = CGPoint(x: now.x + dx, y: now.y + dy)
    guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button) else { return }
    event.flags = flags
    if type == .leftMouseDown || type == .leftMouseUp || type == .rightMouseDown || type == .rightMouseUp {
        event.setIntegerValueField(.mouseEventClickState, value: 1)
    }
    event.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx))
    event.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy))
    event.post(tap: .cghidEventTap)
}

func apply(_ held: Int, _ previous: Int, _ dx: Int, _ dy: Int) {
    let changed = held ^ previous
    let flags = modifierFlags(held)
    for (bit, code) in keys where changed & bit != 0 { key(code, held & bit != 0, flags: flags) }
    if changed & leftButton != 0 { mouse(held & leftButton != 0 ? .leftMouseDown : .leftMouseUp, .left, flags: flags) }
    if changed & rightButton != 0 { mouse(held & rightButton != 0 ? .rightMouseDown : .rightMouseUp, .right, flags: flags) }
    if dx != 0 || dy != 0 {
        let type: CGEventType = held & leftButton != 0 ? .leftMouseDragged
            : held & rightButton != 0 ? .rightMouseDragged : .mouseMoved
        mouse(type, held & rightButton != 0 ? .right : .left,
              dx: CGFloat(dx) * mouseSpeed, dy: CGFloat(dy) * mouseSpeed, flags: flags)
    }
}

func openWindows() async throws -> [SCWindow] {
    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
    return content.windows.filter {
        $0.windowLayer == 0 && $0.frame.width > 200 && $0.frame.height > 150
            && !($0.title ?? "").isEmpty && $0.owningApplication != nil
    }
}

func serve(_ fd: Int32) async throws {
    while let line = readLine(fd), !line.isEmpty {}   // skip the HTTP request
    let windows = try await openWindows()
    var menu = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nConnection: close\r\n\r\n"
    menu += "\(windows.count)\n"
    for w in windows {
        let name = "\(w.owningApplication!.applicationName): \(w.title!)"
        menu += name.replacingOccurrences(of: "\n", with: " ") + "\n"
    }
    guard sendText(fd, menu), let choice = readLine(fd), choice.hasPrefix("play "),
          let index = Int(choice.dropFirst(5)), windows.indices.contains(index) else { return }

    let window = windows[index]
    NSRunningApplication(processIdentifier: window.owningApplication!.processID)?.activate()

    let config = SCStreamConfiguration()
    config.width = width
    config.height = height
    config.pixelFormat = kCVPixelFormatType_32BGRA
    config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
    config.queueDepth = 5
    config.showsCursor = true
    config.scalesToFit = true
    config.preservesAspectRatio = false

    let frames = Frames()
    let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window),
                          configuration: config, delegate: frames)
    try stream.addStreamOutput(frames, type: .screen, sampleHandlerQueue: DispatchQueue(label: "frames"))
    try await stream.startCapture()
    print("Streaming \(window.owningApplication!.applicationName). Control + C to stop.")

    var previous = 0
    var seen = 0
    while let line = readLine(fd) {
        let parts = line.split(separator: ",").compactMap { Int($0) }
        if parts.count != 3 { break }
        apply(parts[0], previous, parts[1], parts[2])
        previous = parts[0]
        guard let (buffer, number) = frames.next(after: seen), let picture = jpeg(buffer) else { break }
        seen = number
        if !sendAll(fd, picture) { break }
    }
    apply(0, previous, 0, 0)   // let go of everything
    try? await stream.stopCapture()
}

// Start
_ = NSApplication.shared
signal(SIGPIPE, SIG_IGN)

let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
let canType = AXIsProcessTrustedWithOptions(prompt)
let canSee = CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess()
if !canType || !canSee {
    print("Allow Terminal under System Settings > Privacy & Security, in both")
    print("Accessibility and Screen & System Audio Recording. Then quit and reopen Terminal.")
    exit(1)
}

let server = socket(AF_INET, SOCK_STREAM, 0)
var yes: Int32 = 1
setsockopt(server, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
var address = sockaddr_in()
address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
address.sin_family = sa_family_t(AF_INET)
address.sin_port = UInt16(8080).bigEndian
address.sin_addr.s_addr = 0
let bound = withUnsafePointer(to: &address) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(server, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
    }
}
if bound != 0 || listen(server, 1) != 0 {
    print("Port 8080 is already in use.")
    exit(1)
}

while true {
    print("Waiting for the DS...")
    let client = accept(server, nil, nil)
    if client < 0 { continue }
    print("Client connected")
    setsockopt(client, IPPROTO_TCP, TCP_NODELAY, &yes, socklen_t(MemoryLayout<Int32>.size))
    do { try await serve(client) } catch { print("Error: \(error.localizedDescription)") }
    close(client)
}
