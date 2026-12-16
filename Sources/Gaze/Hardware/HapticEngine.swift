import AppKit
import Foundation
import ObjectiveC

public enum HapticMode: String, CaseIterable, Identifiable {
    case directActuator = "Direct Trackpad Actuator"
    case standard = "Standard (NSHapticFeedback)"
    case off = "Off"

    public var id: String { rawValue }
}

public enum HapticCue {
    case zoneCross
    case hintsShown
    case calibrationStep
    case targetClick
}

/// Unified Mac haptic + optional keyboard-backlight hardware feedback engine.
/// Supports both public `NSHapticFeedbackManager` and private `MultitouchSupport.framework` (`MTActuatorActuate`),
/// which fires Force Touch trackpad ticks even when fingers aren't actively clicking.
final class HapticEngine {
    private var mtHandle: UnsafeMutableRawPointer?
    private var actuatorRef: UnsafeMutableRawPointer?
    private var actuateFn: (@convention(c) (UnsafeMutableRawPointer, Int32, UInt32, Float, Float) -> Int32)?
    private var closeFn: (@convention(c) (UnsafeMutableRawPointer) -> Int32)?

    private var cbHandle: UnsafeMutableRawPointer?
    private var kbClient: AnyObject?
    private var kbGetFn: (@convention(c) (AnyObject, Selector, UInt64) -> Float)?
    private var kbSetFn: (@convention(c) (AnyObject, Selector, Float, UInt64) -> Bool)?

    private let feedbackQueue = DispatchQueue(label: "com.squaredorito.gaze.haptics", qos: .userInteractive)
    private var lastTickTime: CFAbsoluteTime = 0

    public private(set) var directActuatorAvailable: Bool = false
    public private(set) var keyboardBacklightAvailable: Bool = false

    init() {
        setupDirectActuator()
        setupKeyboardBacklight()
    }

    deinit {
        if let actuatorRef, let closeFn {
            _ = closeFn(actuatorRef)
        }
        if let mtHandle {
            dlclose(mtHandle)
        }
        if let cbHandle {
            dlclose(cbHandle)
        }
    }

    func perform(_ cue: HapticCue, mode: HapticMode, pulseKeyboardBacklight: Bool = false) {
        let now = CFAbsoluteTimeGetCurrent()
        // Prevent buzz spam on rapid boundary jitter
        if cue == .zoneCross, now - lastTickTime < 0.14 {
            return
        }
        lastTickTime = now

        if pulseKeyboardBacklight && keyboardBacklightAvailable {
            triggerKeyboardBacklightPulse()
        }

        switch mode {
        case .off:
            return
        case .standard:
            performStandard(cue)
        case .directActuator:
            if !performDirect(cue) {
                performStandard(cue)
            }
        }
    }

    private func performStandard(_ cue: HapticCue) {
        let pattern: NSHapticFeedbackManager.FeedbackPattern
        switch cue {
        case .zoneCross:
            pattern = .alignment
        case .hintsShown, .calibrationStep:
            pattern = .levelChange
        case .targetClick:
            pattern = .generic
        }
        DispatchQueue.main.async {
            NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
        }
    }

    private func performDirect(_ cue: HapticCue) -> Bool {
        guard let actuatorRef, let actuateFn else { return false }
        let actuationID: Int32
        switch cue {
        case .zoneCross:
            actuationID = 1 // crisp light tick
        case .hintsShown:
            actuationID = 3 // sharp lock-on tick
        case .calibrationStep:
            actuationID = 4 // medium confirmation
        case .targetClick:
            actuationID = 6 // firm click confirmation
        }
        let status = actuateFn(actuatorRef, actuationID, 0, 0.0, 0.0)
        return status == 0
    }

    private func setupDirectActuator() {
        guard let handle = dlopen(
            "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport",
            RTLD_LAZY
        ) else {
            return
        }
        self.mtHandle = handle

        typealias CreateListFn = @convention(c) () -> Unmanaged<CFArray>?
        typealias GetIDFn = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UInt64>) -> Int32
        typealias CreateActuatorFn = @convention(c) (UInt64) -> UnsafeMutableRawPointer?
        typealias OpenActuatorFn = @convention(c) (UnsafeMutableRawPointer) -> Int32
        typealias CloseActuatorFn = @convention(c) (UnsafeMutableRawPointer) -> Int32
        typealias ActuateFn = @convention(c) (UnsafeMutableRawPointer, Int32, UInt32, Float, Float) -> Int32

        guard
            let sCreateList = dlsym(handle, "MTDeviceCreateList"),
            let sGetID = dlsym(handle, "MTDeviceGetDeviceID"),
            let sCreateAct = dlsym(handle, "MTActuatorCreateFromDeviceID"),
            let sOpen = dlsym(handle, "MTActuatorOpen"),
            let sClose = dlsym(handle, "MTActuatorClose"),
            let sActuate = dlsym(handle, "MTActuatorActuate")
        else {
            return
        }

        let createList = unsafeBitCast(sCreateList, to: CreateListFn.self)
        let getID = unsafeBitCast(sGetID, to: GetIDFn.self)
        let createAct = unsafeBitCast(sCreateAct, to: CreateActuatorFn.self)
        let openAct = unsafeBitCast(sOpen, to: OpenActuatorFn.self)
        let closeAct = unsafeBitCast(sClose, to: CloseActuatorFn.self)
        let actuate = unsafeBitCast(sActuate, to: ActuateFn.self)

        guard let list = createList()?.takeRetainedValue() else { return }
        let count = CFArrayGetCount(list)
        for i in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(list, i) else { continue }
            let dev = UnsafeMutableRawPointer(mutating: raw)
            var devID: UInt64 = 0
            guard getID(dev, &devID) == 0 else { continue }
            if let act = createAct(devID), openAct(act) == 0 {
                self.actuatorRef = act
                self.actuateFn = actuate
                self.closeFn = closeAct
                self.directActuatorAvailable = true
                return
            }
        }
    }

    private func setupKeyboardBacklight() {
        guard let handle = dlopen(
            "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness",
            RTLD_LAZY
        ) else {
            return
        }
        self.cbHandle = handle

        guard let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else {
            return
        }
        let client = cls.init()
        let getSel = NSSelectorFromString("brightnessForKeyboard:")
        let setSel = NSSelectorFromString("setBrightness:forKeyboard:")

        guard
            client.responds(to: getSel),
            client.responds(to: setSel),
            let getImp = class_getMethodImplementation(cls, getSel),
            let setImp = class_getMethodImplementation(cls, setSel)
        else {
            return
        }

        typealias GetFn = @convention(c) (AnyObject, Selector, UInt64) -> Float
        typealias SetFn = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool

        self.kbClient = client
        self.kbGetFn = unsafeBitCast(getImp, to: GetFn.self)
        self.kbSetFn = unsafeBitCast(setImp, to: SetFn.self)
        self.keyboardBacklightAvailable = true
    }

    private func triggerKeyboardBacklightPulse() {
        guard let kbClient, let kbGetFn, let kbSetFn else { return }
        let getSel = NSSelectorFromString("brightnessForKeyboard:")
        let setSel = NSSelectorFromString("setBrightness:forKeyboard:")
        feedbackQueue.async {
            let original = kbGetFn(kbClient, getSel, 1)
            let bumped = original > 0.7 ? max(original - 0.35, 0.1) : min(original + 0.35, 1.0)
            _ = kbSetFn(kbClient, setSel, bumped, 1)
            Thread.sleep(forTimeInterval: 0.08)
            _ = kbSetFn(kbClient, setSel, original, 1)
        }
    }
}
