import AppKit
import ApplicationServices
import Foundation

/// Intercepts global hotkeys (Right Command tap or Option+G) to toggle Gaze Hints,
/// and swallows single-letter home-row keys (`f, d, s, j, k, a`) & Escape while Hints are active.
final class GlobalHotkeyMonitor {
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var localKeyMonitor: Any?

    private var rightCmdDownAlone = false
    private var rightCmdDownTime: CFAbsoluteTime = 0

    /// Evaluated synchronously on the event tap thread; kept simple & lock-free via atomic-style flags.
    var isHintsActive: () -> Bool = { false }
    var isCalibrating: () -> Bool = { false }

    var onToggleHints: (() -> Void)?
    var onHintKeyPressed: ((String) -> Void)?
    var onCancelPressed: (() -> Void)?

    private static let hintKeyCodeMap: [Int64: String] = [
        3: "f",
        2: "d",
        1: "s",
        38: "j",
        40: "k",
        0: "a"
    ]

    private static let rightCommandKeyCode: Int64 = 54
    private static let gKeyCode: Int64 = 5
    private static let escapeKeyCode: Int64 = 53

    var isEventTapActive: Bool {
        eventTap != nil
    }

    func start() {
        stop()
        installLocalFallbackMonitor()
        installEventTapIfPossible()
    }

    func stop() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            eventTap = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    @discardableResult
    func installEventTapIfPossible() -> Bool {
        guard eventTap == nil, AXIsProcessTrusted() else { return eventTap != nil }

        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<GlobalHotkeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                return monitor.handleCGEvent(type: type, event: event)
            },
            userInfo: refcon
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.eventTap = tap
        self.runLoopSource = source
        return true
    }

    private func installLocalFallbackMonitor() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 && (self.isCalibrating() || self.isHintsActive()) {
                DispatchQueue.main.async { self.onCancelPressed?() }
                return nil
            }
            if self.isHintsActive(),
               let chars = event.charactersIgnoringModifiers?.lowercased(),
               ["f", "d", "s", "j", "k", "a"].contains(chars) {
                DispatchQueue.main.async { self.onHintKeyPressed?(chars) }
                return nil
            }
            return event
        }
    }

    private func handleCGEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags

        if type == .flagsChanged {
            if keyCode == Self.rightCommandKeyCode {
                let cmdPressed = flags.contains(.maskCommand)
                let otherMods = flags.contains(.maskShift) || flags.contains(.maskControl) || flags.contains(.maskAlternate)
                if cmdPressed && !otherMods {
                    rightCmdDownAlone = true
                    rightCmdDownTime = CFAbsoluteTimeGetCurrent()
                } else if !cmdPressed && rightCmdDownAlone {
                    rightCmdDownAlone = false
                    let held = CFAbsoluteTimeGetCurrent() - rightCmdDownTime
                    if held < 0.45 {
                        DispatchQueue.main.async { [weak self] in
                            self?.onToggleHints?()
                        }
                    }
                }
            } else {
                rightCmdDownAlone = false
            }
            return Unmanaged.passUnretained(event)
        }

        if type == .keyDown {
            rightCmdDownAlone = false

            // Escape cancels calibration or hints
            if keyCode == Self.escapeKeyCode && (isCalibrating() || isHintsActive()) {
                DispatchQueue.main.async { [weak self] in
                    self?.onCancelPressed?()
                }
                return nil
            }

            // Option+G toggles hints globally
            let isOptionOnly = flags.contains(.maskAlternate) && !flags.contains(.maskCommand) && !flags.contains(.maskControl)
            if keyCode == Self.gKeyCode && isOptionOnly {
                DispatchQueue.main.async { [weak self] in
                    self?.onToggleHints?()
                }
                return nil
            }

            // When hints overlay is active, swallow 1-letter home-row keys
            if isHintsActive() {
                let noCmdCtrl = !flags.contains(.maskCommand) && !flags.contains(.maskControl) && !flags.contains(.maskAlternate)
                if noCmdCtrl, let hintKey = Self.hintKeyCodeMap[keyCode] {
                    DispatchQueue.main.async { [weak self] in
                        self?.onHintKeyPressed?(hintKey)
                    }
                    return nil
                }
            }
        }

        return Unmanaged.passUnretained(event)
    }
}
