import Cocoa
import CoreGraphics
import ApplicationServices

// WorkBuddy push-to-talk on the mouse middle button (macOS only)
//  - mouse down: immediately kill any TTS playback, write a stop signal
//  - click (held < 0.45s): only stop speech, no recording
//  - hold (>= 0.45s): activate WorkBuddy, send Cmd+D to start dictation
//  - release: send Cmd+D to stop dictation, wait for the text to stabilize, then press Return

let wbBundleID = ProcessInfo.processInfo.environment["WB_BUNDLE_ID"] ?? "com.tencent.workbuddy.mac"
let startDelay = 0.45
let baseDir = ProcessInfo.processInfo.environment["WB_BASE"]
    ?? (NSHomeDirectory() + "/Library/Application Support/WorkBuddyVoice")
let logDir = ProcessInfo.processInfo.environment["WB_LOG_DIR"]
    ?? (NSHomeDirectory() + "/Library/Logs/WorkBuddyVoice")

let df = DateFormatter(); df.dateFormat = "HH:mm:ss.SSS"

try? FileManager.default.createDirectory(atPath: logDir, withIntermediateDirectories: true)
freopen(logDir + "/middle.log", "a", stdout)
setvbuf(stdout, nil, _IOLBF, 0)

func log(_ s: String) { print("[\(df.string(from: Date()))] \(s)"); fflush(stdout) }

// ask for Accessibility if missing
let axOpts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
_ = AXIsProcessTrustedWithOptions(axOpts)
log("trusted=\(AXIsProcessTrusted()) bundle=\(Bundle.main.bundlePath) pid=\(getpid())")

/// Spawn the TTS daemon (it holds a single-instance lock, so double spawn is safe)
func startSpeakerIfNeeded() {
    let script = baseDir + "/voice_speaker.py"
    guard FileManager.default.fileExists(atPath: script) else { return }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    p.arguments = [script]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do {
        try p.run()
        log("speaker child spawned pid=\(p.processIdentifier)")
    } catch {
        log("speaker spawn failed: \(error.localizedDescription)")
    }
}

let source = CGEventSource(stateID: .hidSystemState)

func postKey(_ keyCode: CGKeyCode, flags: CGEventFlags) {
    guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
          let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return }
    down.flags = flags
    up.flags = flags
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
}

/// Interrupt TTS two ways: touch the stop signal (edge-tts player) and killall say (legacy engine)
func stopSpeech() {
    let signalPath = baseDir + "/stop.signal"
    try? Data().write(to: URL(fileURLWithPath: signalPath))

    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
    p.arguments = ["say"]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try? p.run()
    p.waitUntilExit()
    if p.terminationStatus == 0 { log("speech stopped") }
}

func workBuddyApp() -> NSRunningApplication? {
    NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == wbBundleID })
}
func activateWorkBuddy() { workBuddyApp()?.activate(options: [.activateAllWindows]) }
func sendCmdD() { postKey(2, flags: .maskCommand) }
func sendReturn() { postKey(36, flags: []) }

// MARK: - Accessibility

func findTextArea(_ el: AXUIElement, depth: Int) -> AXUIElement? {
    if depth > 24 { return nil }
    var roleRef: AnyObject?
    AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleRef)
    let role = (roleRef as? String) ?? ""
    if role == kAXTextAreaRole as String || role == "AXTextField" || role == "AXComboBox" { return el }
    var childrenRef: AnyObject?
    guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenRef) == .success,
          let children = childrenRef as? [AXUIElement] else { return nil }
    for c in children where findTextArea(c, depth: depth + 1) != nil {
        return findTextArea(c, depth: depth + 1)
    }
    return nil
}

func focusedElement() -> AXUIElement? {
    guard let app = workBuddyApp() else { return nil }
    let appEl = AXUIElementCreateApplication(app.processIdentifier)
    var focused: AnyObject?
    if AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
       let f = focused, CFGetTypeID(f) == AXUIElementGetTypeID() {
        return (f as! AXUIElement)
    }
    return findTextArea(appEl, depth: 0)
}

func textValue(_ el: AXUIElement) -> String {
    var v: AnyObject?
    if AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &v) == .success,
       let s = v as? String { return s }
    return ""
}

func focus(_ el: AXUIElement) {
    AXUIElementSetAttributeValue(el, kAXFocusedAttribute as CFString, kCFBooleanTrue)
}

// MARK: - send state machine

var pollTimer: Timer?
var lastText = ""
var lastChange = Date()
var sendArmed = false

func stopPolling() { pollTimer?.invalidate(); pollTimer = nil }

func forceSend(reason: String) {
    stopPolling()
    activateWorkBuddy()
    if let el = focusedElement() { focus(el) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
        sendReturn()
        log("Return sent (\(reason))")
    }
}

/// Wait until the dictation text lands in the input box and stops changing, then press Return.
/// Fixed delays are unreliable: ASR latency varies with sentence length.
func armSend() {
    sendArmed = false
    stopPolling()
    lastText = ""
    lastChange = Date()
    let started = Date()

    pollTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { _ in
        let elapsed = Date().timeIntervalSince(started)
        guard let el = focusedElement() else {
            if elapsed > 3.0 { forceSend(reason: "no AX element") }
            return
        }
        let t = textValue(el)
        if t != lastText {
            lastText = t
            lastChange = Date()
            log("AX text len=\(t.count) tail=\(t.suffix(20))")
        }
        let stable = Date().timeIntervalSince(lastChange)
        if !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && stable >= 0.7 && !sendArmed {
            sendArmed = true
            forceSend(reason: "stable text")
        } else if elapsed > 12.0 {
            log("poll timeout, len=\(lastText.count)")
            forceSend(reason: "timeout")
        }
    }
}

// MARK: - event tap

var recordingStarted = false
var released = true
var downTimestamp: CFAbsoluteTime = 0

let callback: @convention(c) (CGEventTapProxy, CGEventType, CGEvent, UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? = { (proxy, type, event, refcon) in
    switch type {
    case .otherMouseDown, .otherMouseUp:
        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        guard button == 2 else { return Unmanaged<CGEvent>.passRetained(event) }

        if type == .otherMouseDown {
            downTimestamp = CFAbsoluteTimeGetCurrent()
            recordingStarted = false
            released = false
            stopPolling()
            stopSpeech()
            log("middle DOWN")
            DispatchQueue.main.asyncAfter(deadline: .now() + startDelay) {
                guard !released else { log("released before start - no record"); return }
                recordingStarted = true
                activateWorkBuddy()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    guard !released else { return }
                    sendCmdD()
                    log("Cmd+D start")
                }
            }
        } else {
            released = true
            let held = CFAbsoluteTimeGetCurrent() - downTimestamp
            log(String(format: "middle UP (held %.2fs)", held))
            guard recordingStarted else { return nil }   // plain click: only stopped speech
            activateWorkBuddy()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                sendCmdD()
                log("Cmd+D stop")
                armSend()
            }
        }
        return nil
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        log("tap disabled, re-enabling")
        if let t = currentTap { CGEvent.tapEnable(tap: t, enable: true) }
        return Unmanaged<CGEvent>.passRetained(event)
    default:
        return Unmanaged<CGEvent>.passRetained(event)
    }
}

var currentTap: CFMachPort?

let mask = (1 << CGEventType.otherMouseDown.rawValue) | (1 << CGEventType.otherMouseUp.rawValue)

startSpeakerIfNeeded()

// On login the grant may not be ready yet: retry every 5s instead of exiting
var tap: CFMachPort?
var attempt = 0
while tap == nil {
    tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                            options: .defaultTap, eventsOfInterest: CGEventMask(mask),
                            callback: callback, userInfo: nil)
    if tap == nil {
        attempt += 1
        if attempt == 1 || attempt % 12 == 0 {
            log("TAP_FAILED - Accessibility permission missing, retry in 5s (#\(attempt))")
        }
        Thread.sleep(forTimeInterval: 5)
    }
}
currentTap = tap!
let liveTap = tap!
let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, liveTap, 0)
CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .defaultMode)
CGEvent.tapEnable(tap: liveTap, enable: true)
log("middle voice ready (click=stop speech, hold=record)")
startSpeakerIfNeeded()
CFRunLoopRun()
