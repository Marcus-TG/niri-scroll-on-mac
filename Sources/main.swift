// niri-scroll — Cmd+scroll to switch macOS Spaces, niri-style.
//
// Intercepts scroll-wheel events while the Command key is held and turns
// them into Ctrl+Left / Ctrl+Right key presses (the default Mission Control
// "Move left/right a space" shortcuts). All other scrolling passes through
// untouched.

import Cocoa

// MARK: - Configuration

struct Config {
    /// Flip the scroll → direction mapping.
    var invert = false
    /// Wheel notches needed to trigger a switch (discrete mice).
    var wheelThreshold = 1.0
    /// Pixels of scroll needed to trigger a switch (trackpads / continuous devices).
    var continuousThreshold = 50.0
    /// Minimum seconds between switches, so one flick = one Space.
    var cooldown = 0.3
}

var config = Config()

for arg in CommandLine.arguments.dropFirst() {
    switch arg {
    case "--invert":
        config.invert = true
    case "--help", "-h":
        print("""
        niri-scroll — hold Cmd and scroll to switch Spaces

        Options:
          --invert    reverse the scroll direction mapping
          --help      show this help

        Requires: Accessibility permission, and the Mission Control
        shortcuts "Move left/right a space" (Ctrl+←/→) enabled.
        """)
        exit(0)
    default:
        FileHandle.standardError.write(Data("niri-scroll: unknown argument \(arg)\n".utf8))
        exit(64)
    }
}

// MARK: - Space switching

// Device-dependent modifier bits in CGEventFlags (NX_DEVICE?CMDKEYMASK):
// tell us which physical Cmd key(s) are down so we can lift exactly those.
let deviceLeftCmd: UInt64 = 0x0000_0008
let deviceRightCmd: UInt64 = 0x0000_0010

func switchSpace(next: Bool, physicalFlags: UInt64) {
    let arrow: CGKeyCode = next ? 124 : 123 // right / left arrow
    guard let source = CGEventSource(stateID: .hidSystemState) else { return }

    func postKey(_ vk: CGKeyCode, _ down: Bool, _ flags: CGEventFlags) {
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: vk, keyDown: down) else { return }
        e.flags = flags
        e.post(tap: .cghidEventTap)
        usleep(3000) // let the modifier state settle between events
    }

    // Hotkey matching tracks actual modifier key state, not just per-event
    // flags. Simulate what a real keyboard would send: lift the physically
    // held Cmd key(s), press and release Ctrl and the arrow as real key
    // events, then put Cmd back.
    var heldCmdKeys: [CGKeyCode] = []
    if physicalFlags & deviceLeftCmd != 0 { heldCmdKeys.append(55) }
    if physicalFlags & deviceRightCmd != 0 { heldCmdKeys.append(54) }
    if heldCmdKeys.isEmpty, physicalFlags & CGEventFlags.maskCommand.rawValue != 0 {
        heldCmdKeys = [55]
    }

    // The Mission Control hotkey is registered as Ctrl+SecondaryFn (0x840000):
    // hardware arrow keys always carry the hidden Fn + numeric-pad bits, so
    // the synthetic arrow must too or the hotkey never matches.
    let arrowFlags: CGEventFlags = [.maskControl, .maskSecondaryFn, .maskNumericPad]
    for k in heldCmdKeys { postKey(k, false, []) }
    postKey(59, true, .maskControl) // ctrl down
    postKey(arrow, true, arrowFlags)
    postKey(arrow, false, arrowFlags)
    postKey(59, false, [])          // ctrl up
    for k in heldCmdKeys { postKey(k, true, .maskCommand) }

    NSLog("niri-scroll: switch %@ (phys flags 0x%llx)", next ? "next" : "prev", physicalFlags)
}

// MARK: - Event tap

var eventTap: CFMachPort?
var accumulated = 0.0
var lastScrollAt = 0.0
var lastSwitchAt = 0.0

func tapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    // macOS disables taps that are slow or after certain user input; re-enable.
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        return Unmanaged.passUnretained(event)
    }

    guard type == .scrollWheel else {
        return Unmanaged.passUnretained(event)
    }

    // Only act on plain Cmd — leave Ctrl/Opt combos alone.
    let flags = event.flags
    guard flags.contains(.maskCommand),
          !flags.contains(.maskControl),
          !flags.contains(.maskAlternate)
    else {
        return Unmanaged.passUnretained(event)
    }

    // Swallow trackpad momentum-phase events without counting them, so a
    // flick doesn't keep switching after the fingers lift.
    if event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0 {
        return nil
    }

    let isContinuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) == 1
    let d1: Double
    let d2: Double
    if isContinuous {
        d1 = Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))
        d2 = Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
    } else {
        d1 = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1))
        d2 = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2))
    }
    // Vertical and horizontal scrolling both work; use the dominant axis.
    let delta = abs(d1) >= abs(d2) ? d1 : d2
    let threshold = isContinuous ? config.continuousThreshold : config.wheelThreshold

    let now = ProcessInfo.processInfo.systemUptime
    if now - lastScrollAt > 0.25 {
        accumulated = 0 // stale run, start fresh
        NSLog("niri-scroll: cmd+scroll burst (continuous=%d delta=%.1f)", isContinuous ? 1 : 0, delta)
    }
    lastScrollAt = now

    if delta != 0, accumulated != 0, (delta < 0) != (accumulated < 0) {
        accumulated = 0 // direction reversed
    }
    accumulated += delta

    if now - lastSwitchAt < config.cooldown {
        // Drop scroll that arrives during the switch animation so a fast
        // flick doesn't queue up several switches.
        accumulated = 0
        return nil
    }

    if abs(accumulated) >= threshold {
        let next = config.invert ? accumulated > 0 : accumulated < 0
        switchSpace(next: next, physicalFlags: flags.rawValue)
        lastSwitchAt = now
        accumulated = 0
    }

    return nil // consume: no zoom / normal scroll while Cmd is held
}

// MARK: - Startup

func waitForAccessibility() {
    let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    if AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary) {
        return
    }
    NSLog("niri-scroll: waiting for Accessibility permission — grant it in System Settings > Privacy & Security > Accessibility")
    // A grant made while we're running is often not visible to this process;
    // poll briefly, then exit and let launchd relaunch us with a fresh check.
    for _ in 0..<15 {
        Thread.sleep(forTimeInterval: 2)
        if AXIsProcessTrusted() {
            NSLog("niri-scroll: Accessibility permission granted")
            return
        }
    }
    NSLog("niri-scroll: still not trusted, restarting to re-check")
    exit(1)
}

waitForAccessibility()

// kill -USR1 <pid> switches to the next space, -USR2 to the previous one —
// lets the switching path be tested without a mouse in hand.
signal(SIGUSR1, SIG_IGN)
signal(SIGUSR2, SIG_IGN)
let sigNext = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .global())
sigNext.setEventHandler { switchSpace(next: true, physicalFlags: 0) }
sigNext.resume()
let sigPrev = DispatchSource.makeSignalSource(signal: SIGUSR2, queue: .global())
sigPrev.setEventHandler { switchSpace(next: false, physicalFlags: 0) }
sigPrev.resume()

let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
while true {
    if let tap = CGEvent.tapCreate(
        tap: .cgSessionEventTap,
        place: .headInsertEventTap,
        options: .defaultTap,
        eventsOfInterest: mask,
        callback: tapCallback,
        userInfo: nil
    ) {
        eventTap = tap
        break
    }
    NSLog("niri-scroll: could not create event tap (permission not active yet?), retrying in 3s")
    Thread.sleep(forTimeInterval: 3)
}

let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
CGEvent.tapEnable(tap: eventTap!, enable: true)
NSLog("niri-scroll: running — hold Cmd and scroll to switch Spaces")
CFRunLoopRun()
