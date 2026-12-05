import AppKit
import NonSleepCore
import SwiftUI

struct HotKeyToast: Equatable {
    let action: HotKeyAction
    let enabled: Bool

    var detail: String {
        // Shortcuts completion is a request result, not a read of macOS Focus.
        if action == .focus {
            return enabled ? L10n.tr("On shortcut completed") : L10n.tr("Off shortcut completed")
        }
        return enabled ? L10n.tr("On") : L10n.tr("Off")
    }

    var symbol: String {
        switch action {
        case .awake: return "sun.max.fill"
        case .lid: return "laptopcomputer"
        case .focus: return "moon.fill"
        }
    }

    var color: NSColor {
        guard enabled else { return .secondaryLabelColor }
        switch action {
        case .awake: return StatusAppearance.awake.color
        case .lid: return StatusAppearance.lid.color
        case .focus: return StatusAppearance.focus.color
        }
    }
}

@MainActor
final class HotKeyToastPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
    }
}

@MainActor
final class HotKeyToastController {
    private var panel: HotKeyToastPanel?
    private var dismissal: Task<Void, Never>?

    func show(_ toast: HotKeyToast) {
        guard !AdministratorAuthorization.shared.isPresenting else { return }
        dismissal?.cancel()
        let window = panel ?? HotKeyToastPanel()
        panel = window
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
            ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }
        window.setFrame(Self.frame(in: screen.visibleFrame), display: false)
        window.contentView = NSHostingView(rootView: HotKeyToastView(toast: toast))
        window.alphaValue = 1
        // Do not activate NonSleep or make any window key for feedback.
        window.orderFrontRegardless()
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
            .announcement: "NonSleep, \(toast.action.title), \(toast.detail)",
            .priority: NSAccessibilityPriorityLevel.medium.rawValue
        ])
        dismissal = Task { @MainActor [weak window] in
            do {
                try await Task.sleep(for: .seconds(2))
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    for step in 1...12 {
                        try Task.checkCancellation()
                        window?.alphaValue = 1 - CGFloat(step) / 12
                        try await Task.sleep(for: .milliseconds(16))
                    }
                }
                try Task.checkCancellation()
                window?.orderOut(nil)
            } catch { /* A newer result or authentication replaced this toast. */ }
        }
    }

    func dismiss() {
        dismissal?.cancel()
        dismissal = nil
        panel?.orderOut(nil)
    }

    static func frame(in visibleFrame: NSRect) -> NSRect {
        let size = NSSize(width: min(380, max(0, visibleFrame.width - 32)),
                          height: min(96, max(0, visibleFrame.height - 32)))
        return NSRect(x: visibleFrame.midX - size.width / 2,
                      y: min(visibleFrame.minY + 36, visibleFrame.maxY - size.height),
                      width: size.width, height: size.height)
    }

    deinit { dismissal?.cancel() }
}

private struct HotKeyToastView: View {
    let toast: HotKeyToast

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: toast.symbol)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(Color(nsColor: toast.color))
                .frame(width: 48, height: 48)
                .background(Color(nsColor: toast.color).opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 3) {
                Text("NonSleep").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                Text(toast.action.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(toast.detail).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: toast.enabled ? "checkmark.circle.fill" : "minus.circle.fill")
                .foregroundStyle(Color(nsColor: toast.color)).font(.system(size: 18))
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.08)))
    }
}
