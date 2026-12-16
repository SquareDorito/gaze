import AppKit
import ApplicationServices
import Foundation
import GazeCore

/// Fast spatial macOS Accessibility (`AXUIElement`) scanner using radial hit-testing around the gaze point
/// plus automatic `AXEnhancedUserInterface` unlock for Chromium / Electron apps.
final class AXTargetScanner {
    struct ResolvedTarget {
        let hintTarget: HintTarget
        let axElement: AXUIElement
    }

    private static let interactiveRoles: Set<String> = [
        kAXButtonRole as String,
        "AXLink",
        kAXMenuItemRole as String,
        kAXMenuButtonRole as String,
        kAXPopUpButtonRole as String,
        kAXCheckBoxRole as String,
        kAXRadioButtonRole as String,
        kAXTextFieldRole as String,
        kAXTextAreaRole as String,
        "AXSearchField",
        "AXTab",
        kAXTabGroupRole as String,
        kAXRowRole as String,
        kAXCellRole as String,
        kAXDisclosureTriangleRole as String,
        "AXComboBox"
    ]

    private static let chromiumBundlePrefixes: [String] = [
        "com.google.Chrome",
        "company.thebrowser.Browser", // Arc
        "com.brave.Browser",
        "com.microsoft.edgemac",
        "com.vivaldi.Vivaldi",
        "com.tinyspeck.slackmacgap",
        "com.microsoft.VSCode",
        "com.hnc.Discord",
        "md.obsidian"
    ]

    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    static func promptForPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Scans clickable AXUIElements around `gazePoint` (global Quartz top-left coordinates) within `radius`.
    func scan(
        around gazePoint: CGPoint,
        radius: CGFloat,
        maxHints: Int = 6
    ) -> (hints: [AssignedHint], elementMap: [String: AXUIElement], scanMs: Double) {
        let start = CFAbsoluteTimeGetCurrent()
        guard AXIsProcessTrusted() else {
            return ([], [:], 0)
        }

        // Enable AXEnhancedUserInterface for frontmost Chromium/Electron apps so web DOM elements appear
        if let frontApp = NSWorkspace.shared.frontmostApplication {
            let bundleID = frontApp.bundleIdentifier ?? ""
            if Self.chromiumBundlePrefixes.contains(where: { bundleID.hasPrefix($0) }) {
                let appElem = AXUIElementCreateApplication(frontApp.processIdentifier)
                AXUIElementSetAttributeValue(appElem, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            }
        }

        let systemWide = AXUIElementCreateSystemWide()
        let probePoints = radialProbePoints(center: gazePoint, radius: radius)

        var resolvedByKey: [String: ResolvedTarget] = [:]
        var nextIdx = 0

        for pt in probePoints {
            var hit: AXUIElement?
            let err = AXUIElementCopyElementAtPosition(systemWide, Float(pt.x), Float(pt.y), &hit)
            guard err == .success, let rawHit = hit else { continue }
            guard let actionable = findActionableAncestor(startingAt: rawHit, maxDepth: 6) else { continue }
            guard let frame = frameOf(actionable), frame.width >= 8, frame.height >= 8 else { continue }
            // Skip huge window-sized container boxes
            if frame.width > 700 && frame.height > 400 { continue }

            let role = stringAttribute(actionable, kAXRoleAttribute as CFString) ?? "AXElement"
            let title = bestTitle(for: actionable)
            let dedupKey = "\(Int(frame.origin.x / 6))_\(Int(frame.origin.y / 6))_\(Int(frame.width / 8))_\(Int(frame.height / 8))"
            if resolvedByKey[dedupKey] == nil {
                let id = "ax_\(nextIdx)"
                nextIdx += 1
                let target = HintTarget(
                    id: id,
                    title: title,
                    role: role,
                    frame: frame,
                    source: .accessibility
                )
                resolvedByKey[dedupKey] = ResolvedTarget(hintTarget: target, axElement: actionable)
            }
        }

        let candidates = resolvedByKey.values.map { $0.hintTarget }
        let selected = HintSelector.selectHints(
            from: candidates,
            gazePoint: gazePoint,
            radius: radius,
            maxHints: maxHints
        )

        var elementMap: [String: AXUIElement] = [:]
        let byID = Dictionary(uniqueKeysWithValues: resolvedByKey.values.map { ($0.hintTarget.id, $0.axElement) })
        for hint in selected {
            if let el = byID[hint.target.id] {
                elementMap[hint.key] = el
            }
        }

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return (selected, elementMap, elapsedMs)
    }

    /// Performs `AXPress` on the element, falling back to a synthetic mouse click at the target's center.
    func activate(element: AXUIElement?, fallbackFrame: CGRect) {
        if let element {
            let role = stringAttribute(element, kAXRoleAttribute as CFString) ?? ""
            if role == (kAXTextFieldRole as String) || role == (kAXTextAreaRole as String) || role == "AXSearchField" {
                AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            }
            let pressResult = AXUIElementPerformAction(element, kAXPressAction as CFString)
            if pressResult == .success {
                return
            }
        }
        syntheticClick(at: CGPoint(x: fallbackFrame.midX, y: fallbackFrame.midY))
    }

    private func syntheticClick(at point: CGPoint) {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let move = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)
        let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)
        let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
        move?.post(tap: .cghidEventTap)
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    private func radialProbePoints(center: CGPoint, radius: CGFloat) -> [CGPoint] {
        var pts: [CGPoint] = [center]
        let rings: [(rFrac: CGFloat, count: Int)] = [
            (0.32, 6),
            (0.65, 10),
            (0.95, 12)
        ]
        for ring in rings {
            let r = radius * ring.rFrac
            for i in 0..<ring.count {
                let angle = CGFloat(i) / CGFloat(ring.count) * 2.0 * CGFloat.pi
                pts.append(CGPoint(
                    x: center.x + CoreGraphics.cos(angle) * r,
                    y: center.y + CoreGraphics.sin(angle) * r
                ))
            }
        }
        return pts
    }

    private func findActionableAncestor(startingAt element: AXUIElement, maxDepth: Int) -> AXUIElement? {
        var current: AXUIElement? = element
        for _ in 0..<maxDepth {
            guard let elem = current else { return nil }
            let role = stringAttribute(elem, kAXRoleAttribute as CFString) ?? ""
            if Self.interactiveRoles.contains(role) || supportsPressAction(elem) {
                return elem
            }
            var parentRef: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(elem, kAXParentAttribute as CFString, &parentRef)
            if err == .success, let parent = parentRef, CFGetTypeID(parent) == AXUIElementGetTypeID() {
                current = unsafeBitCast(parent, to: AXUIElement.self)
            } else {
                return nil
            }
        }
        return nil
    }

    private func supportsPressAction(_ element: AXUIElement) -> Bool {
        var actionsRef: CFArray?
        guard AXUIElementCopyActionNames(element, &actionsRef) == .success,
              let actions = actionsRef as? [String] else {
            return false
        }
        return actions.contains(kAXPressAction as String)
    }

    private func stringAttribute(_ element: AXUIElement, _ attribute: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        return value as? String
    }

    private func bestTitle(for element: AXUIElement) -> String {
        for attr in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute] {
            if let s = stringAttribute(element, attr as CFString)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !s.isEmpty {
                return String(s.prefix(32))
            }
        }
        return stringAttribute(element, kAXRoleAttribute as CFString) ?? "Target"
    }

    private func frameOf(_ element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef,
              let sizeVal = sizeRef,
              CFGetTypeID(posVal) == AXValueGetTypeID(),
              CFGetTypeID(sizeVal) == AXValueGetTypeID()
        else {
            return nil
        }
        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(unsafeBitCast(posVal, to: AXValue.self), .cgPoint, &point)
        AXValueGetValue(unsafeBitCast(sizeVal, to: AXValue.self), .cgSize, &size)
        return CGRect(origin: point, size: size)
    }
}
