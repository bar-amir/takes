import AppKit
import SwiftUI

/// The small dark confirmation shown after pasting or copying. It never takes focus. It slides up 8 pt as it
/// appears, waits while the pointer is on it, and goes away on its own. It can sit over what the user wants to
/// click next, so a click on it dismisses it (its ×, or anywhere but its buttons), as does a click in a Takes
/// window. Esc dismisses it too while a Takes window has the keyboard.
@MainActor
final class ToastController {
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    /// When the toast hides, while it's counting down; how long was left when the pointer paused it.
    private var hideAt: Date?
    private var pausedRemaining: TimeInterval?
    private var monitors: [Any] = []
    /// Called when the user dismisses the toast (a click or Esc), not when it times out or is replaced.
    var onUserDismiss: (() -> Void)?

    /// How long the paste toast stays up: short, since it can cover the text box. Longer with the coach's line,
    /// which has more to read. The countdown stops while the pointer is on the toast.
    nonisolated static func pasteToastSeconds(hasCoachNote: Bool) -> TimeInterval { hasCoachNote ? 6 : 3 }

    /// `coachNote` is the English coach's nudge, shown as a second line with a way to its lesson.
    /// `celebrate` marks a coach milestone (a lesson just got ready) with a small burst around the check.
    /// `onCheck` gets the centre of the toast's check on screen, once it's laid out and placed.
    func show(message: String, showUndo: Bool, near caret: CGRect?, coachNote: String? = nil, notDone: Bool = false,
              celebrate: Bool = false, onCheck: ((CGPoint) -> Void)? = nil, onSaveExample: (() -> Void)?) {
        let spot = CheckSpot(onCheck: onCheck)
        let view = ToastView(message: message, showUndo: showUndo, coachNote: coachNote, notDone: notDone,
                             celebrate: celebrate, onCheckFrame: { spot.rect = $0 }, onSaveExample: onSaveExample) { [weak self] in
            self?.dismiss()
        }
        let frame = present(view, near: caret, hideAfter: Self.pasteToastSeconds(hasCoachNote: coachNote != nil))
        // A turn of the run loop later, once the toast in its window has been laid out and the check's frame is final.
        DispatchQueue.main.async { spot.frame = frame }
    }

    /// Shows any toast content near the caret. `hideAfter: nil` keeps it up until it's dismissed or replaced; such a
    /// toast (instant mode's "Writing…") isn't dismissed by a click either.
    @discardableResult
    func present<V: View>(_ view: V, near caret: CGRect?, hideAfter: TimeInterval?) -> CGRect {
        dismiss(animated: false)
        let clickDismisses = hideAfter != nil
        let hosting = NSHostingView(rootView: ToastHover(content: view, onHover: { [weak self] inside in self?.hover(inside) },
                                                         onClick: clickDismisses ? { [weak self] in self?.userDismiss() } : nil))
        // Toasts are always dark, so system controls in them (instant mode's spinner) draw for dark.
        hosting.appearance = NSAppearance(named: .darkAqua)
        let size = hosting.fittingSize
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.acceptsMouseMovedEvents = true
        panel.contentView = hosting

        let screen = ScreenChoice.screen(for: caret)
        let visible = screen.visibleFrame
        var origin = caret.map { CGPoint(x: $0.minX - 20, y: $0.maxY + 16) }
            ?? CGPoint(x: visible.midX - size.width / 2, y: visible.minY + 80)
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        // Slides up 8 pt with a fade; Reduce Motion: the fade alone.
        let rise: CGFloat = Motion.reduceMotion ? 0 : 8
        panel.setFrameOrigin(CGPoint(x: origin.x, y: origin.y - rise))
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        self.panel = panel
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.standard
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrameOrigin(origin)
        }

        let frame = CGRect(origin: origin, size: size)
        guard let hideAfter else { return frame }
        schedule(after: hideAfter)
        watchEscape()
        watchClicks()
        return frame
    }

    func dismiss() { dismiss(animated: true) }

    /// The user closed the toast before it timed out.
    private func userDismiss() {
        guard panel != nil else { return }
        dismiss()
        onUserDismiss?()
    }

    private func dismiss(animated: Bool) {
        hideWork?.cancel()
        hideWork = nil
        hideAt = nil
        pausedRemaining = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        guard let panel else { return }
        self.panel = nil
        guard animated else { panel.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Motion.quick
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }

    private func schedule(after delay: TimeInterval) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        hideWork = work
        hideAt = Date().addingTimeInterval(delay)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// The countdown stops while the pointer is on the toast, and resumes (with at least 1.5 s) when it leaves.
    private func hover(_ inside: Bool) {
        if inside, let hideAt, hideWork != nil {
            hideWork?.cancel()
            hideWork = nil
            pausedRemaining = max(hideAt.timeIntervalSinceNow, 0)
        } else if !inside, let remaining = pausedRemaining {
            pausedRemaining = nil
            schedule(after: max(remaining, 1.5))
        }
    }

    /// Esc dismisses the toast while a Takes window has the keyboard; the key still reaches that window. Keys typed
    /// in other apps are never watched (Takes reads nothing in the background), so there the toast times out.
    private func watchEscape() {
        let isEscape: (NSEvent) -> Bool = { $0.keyCode == 53 && $0.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            if isEscape(event), self?.panel != nil { self?.userDismiss() }
            return event
        }) { monitors.append(local) }
    }

    /// A click in a Takes window other than the toast dismisses it; the click still reaches that window. Clicks in
    /// other apps are never watched (Takes reads nothing in the background), so there the toast's own click or its
    /// short countdown closes it. Clicks on the toast are its own (`ToastHover`).
    private func watchClicks() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let local = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            if let panel = self?.panel, event.window !== panel { self?.userDismiss() }
            return event
        }) { monitors.append(local) }
    }
}

/// Reports the pointer entering and leaving the toast, and a click on it outside its buttons.
struct ToastHover<Content: View>: View {
    let content: Content
    let onHover: (Bool) -> Void
    /// Nil for a toast that stays up until it's done.
    let onClick: (() -> Void)?

    var body: some View {
        if let onClick {
            // The × sits on the toast's corner; the padding keeps it inside the window.
            content
                .overlay(alignment: .topTrailing) { CloseButton(action: onClick).offset(x: 6, y: -6) }
                .padding(6)
                .contentShape(Rectangle())
                .onTapGesture(perform: onClick)
                .onHover(perform: onHover)
        } else {
            content.onHover(perform: onHover)
        }
    }
}

/// The toast's ×: a small mark on its corner, brighter under the pointer.
private struct CloseButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(Color.white.opacity(hovering ? 0.95 : 0.7))
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color(hex: hovering ? "#4A4A55" : "#3A3A44")))
                .overlay(Circle().stroke(Color.white.opacity(0.18)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(Text("Dismiss"))
    }
}

/// Where the toast's check is: its frame in the toast (top left, from SwiftUI) and the toast's frame on screen,
/// whichever comes first. Once both are known the check's centre on screen goes to `onCheck`, once.
@MainActor
private final class CheckSpot {
    var onCheck: ((CGPoint) -> Void)?
    var rect: CGRect? { didSet { fire() } }
    var frame: CGRect? { didSet { fire() } }

    init(onCheck: ((CGPoint) -> Void)?) { self.onCheck = onCheck }

    private func fire() {
        guard let rect, let frame, let onCheck else { return }
        self.onCheck = nil
        let centre = CGPoint(x: frame.minX + rect.midX, y: frame.minY + frame.height - rect.midY)
        FocusLog.note("landing ring: check \(Int(rect.midX)),\(Int(rect.midY)) in toast \(Int(frame.minX)),\(Int(frame.minY)) "
            + "\(Int(frame.width))x\(Int(frame.height)) → \(Int(centre.x)),\(Int(centre.y))")
        onCheck(centre)
    }
}

struct ToastView: View {
    let message: String
    let showUndo: Bool
    var coachNote: String?
    /// What the toast reports didn't happen (the take wasn't pasted): a warning mark, not the check of a paste.
    var notDone = false
    /// A coach milestone: a burst of confetti around the check.
    var celebrate = false
    /// The check's frame in the toast, for the landing ring to close around.
    var onCheckFrame: ((CGRect) -> Void)?
    let onSaveExample: (() -> Void)?
    let onDone: () -> Void
    @State private var saved = false
    /// Bumped once the toast is up, so the check gives one small bounce.
    @State private var pulse = 0
    /// False until the toast is up: the check then pops in.
    @State private var popped = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            mainLine
            if let coachNote {
                Rectangle().fill(Color.white.opacity(0.14)).frame(height: 1)
                HStack(spacing: 10) {
                    Text("Coach").font(.system(size: 11, weight: .bold)).foregroundStyle(Color(hex: "#F3EBDD"))
                    Text(coachNote).font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.85))
                    Button("See why") {
                        onDone()
                        SettingsWindowController.shared.show(tab: .coach, newPreset: false)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.3)))
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(hex: "#24242B")))
        .fixedSize()
    }

    private var mainLine: some View {
        HStack(spacing: 12) {
            Image(systemName: notDone ? "exclamationmark.circle.fill" : "checkmark")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(notDone ? InstantToast.failure : Color(hex: "#7FD4A8"))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onCheckFrame?($0) }
                .symbolEffect(.bounce, value: pulse)
                // The check pops in from small with a green halo that spreads and fades.
                .scaleEffect(notDone || popped ? 1 : 0.3)
                .background {
                    if !notDone {
                        Circle().fill(Color(hex: "#7FD4A8").opacity(popped ? 0 : 0.45))
                            .frame(width: 26, height: 26)
                            .scaleEffect(popped ? 1.6 : 0.4)
                    }
                }
                .overlay { if celebrate && !notDone { ConfettiBurst() } }
                .task {
                    // The check lands as the toast finishes rising. Not for a warning, nor under Reduce Motion.
                    guard !notDone, !Motion.reduceMotion else { popped = true; return }
                    withAnimation(Motion.bouncy) { popped = true }
                    try? await Task.sleep(for: .milliseconds(160))
                    pulse += 1
                }
            Text(message).font(.system(size: 13))
            if showUndo {
                HStack(spacing: 4) {
                    Text("⌘Z")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.12)))
                    Text("undo").font(.caption)
                }
                .foregroundStyle(Color.white.opacity(0.75))
            }
            if let onSaveExample {
                Button(saved ? "Saved as example" : "Save as example") {
                    onSaveExample()
                    saved = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: onDone)
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .padding(.horizontal, 10)
                .frame(height: 26)
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(0.3)))
                .disabled(saved)
            }
        }
    }
}

/// A small burst of confetti from the toast's check: a dozen bits fly out about 22 pt and fade, in half a second.
/// Nothing under Reduce Motion.
struct ConfettiBurst: View {
    @State private var out = false

    private static let colors = [Color(hex: "#7FD4A8"), Color(hex: "#F3EBDD"), Color(hex: "#F2B36B"), Color(hex: "#8FB8F5")]
    private static let count = 12

    var body: some View {
        ZStack {
            ForEach(0..<Self.count, id: \.self) { i in
                let angle = Double(i) / Double(Self.count) * 2 * .pi + (i.isMultiple(of: 2) ? 0 : 0.2)
                let distance: CGFloat = i.isMultiple(of: 3) ? 16 : 22
                RoundedRectangle(cornerRadius: 1)
                    .fill(Self.colors[i % Self.colors.count])
                    .frame(width: 3, height: i.isMultiple(of: 2) ? 6 : 4)
                    .rotationEffect(.radians(angle + (out ? 1.2 : 0)))
                    .offset(x: out ? cos(angle) * distance : 0, y: out ? sin(angle) * distance : 0)
                    .opacity(out ? 0 : 1)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .opacity(Motion.reduceMotion ? 0 : 1)
        .onAppear {
            guard !Motion.reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.5)) { out = true }
        }
    }
}
