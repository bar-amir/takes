import AppKit
import Carbon
import SwiftUI

/// A panel that takes keyboard focus without activating Takes, so the app the user was
/// typing in stays frontmost and receives the paste.
final class KeyPanel: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }

    /// Takes has no visible menu bar, so standard edit shortcuts are routed here by key position
    /// (works with a Hebrew layout too).
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return false }
        let actions: [Int: Selector] = [kVK_ANSI_X: #selector(NSText.cut(_:)), kVK_ANSI_C: #selector(NSText.copy(_:)),
                                        kVK_ANSI_V: #selector(NSText.paste(_:)), kVK_ANSI_A: #selector(NSText.selectAll(_:)),
                                        kVK_ANSI_Z: Selector(("undo:"))]
        guard let action = actions[Int(event.keyCode)] else { return false }
        return NSApp.sendAction(action, to: nil, from: self)
    }
}

@MainActor
final class PanelController {
    private var panel: KeyPanel?
    let model = PanelModel()
    private let toast = ToastController()
    private var caretRect: CGRect?
    /// The ring left where the last pasted take landed, waiting to travel to the toast's check.
    private var landingRing: LandingRing?
    /// The text box being written in, which the panel opens beside.
    private var fieldRect: CGRect?
    private var lastScreen: PanelModel.Screen?
    /// The side of the text box the panel keeps while it is open, picked when it opens.
    private var side: PanelPlacement.Side?
    /// Set when the person drags the panel: until it closes, it stays where they put it.
    private var movedByHand = false
    /// Where the controller last put the panel, so a move to anywhere else counts as `movedByHand`.
    private var placedFrame: NSRect?
    /// What the takes screen last said it needs (0 until it has laid out).
    private var takesHeight: CGFloat = 0
    /// Onboarding's practice box: the chosen take goes back to it instead of being pasted into another app.
    private var practice: (paste: (String) -> Void, cancel: () -> Void)?
    /// On the practice step: the practice box and the steps under it, or the whole onboarding window when there's
    /// room for the panel beside it.
    private var practiceClear: CGRect?
    /// Where onboarding's practice box is now, for the toast after its paste.
    var practiceBoxNow: () -> CGRect? = { nil }
    /// The panel open on onboarding's practice box moved on to its takes, so the step under the box can tick.
    var onPracticeTakes: () -> Void = {}
    /// Called just before the panel opens or takes the keyboard back. Instant mode stops a run of its own then:
    /// with the panel in front, its paste would land in the panel or in the box under it.
    var onTakingKeyboard: () -> Void = {}

    /// `watchClipboard: false` leaves the clipboard watch alone, for tests.
    init(watchClipboard: Bool = true) {
        model.onClose = { [weak self] in self?.close() }
        model.onScreenChange = { [weak self] in
            guard let self else { return }
            layout()
            if practice != nil, model.screen == .takes { onPracticeTakes() }
        }
        model.onContentHeight = { [weak self] height in self?.fitTakes(height: height) }
        model.onPaste = { [weak self] index, text, presetID in self?.paste(index: index, text: text, presetID: presetID) }
        model.onCopy = { [weak self] index, text in self?.copy(index: index, text: text) }
        model.onOpenSettings = { [weak self] tab, newPreset in
            self?.close()
            SettingsWindowController.shared.show(tab: tab, newPreset: newPreset)
        }
        model.onMore = { [weak self] in self?.showMoreMenu() }
        model.onOpenGallery = { [weak self] in
            self?.close()
            SettingsWindowController.shared.show(tab: .presets, gallery: true)
        }
        model.onSetUpCoach = { [weak self] patterns in
            self?.close()
            CoachSetupRequest.shared.pending = patterns
            SettingsWindowController.shared.show(tab: .coach, newPreset: false)
        }
        model.dictation.onRegainFocus = { [weak self] in self?.panel?.makeKey() }
        model.textSelectionActive = { [weak self] in
            guard let textView = self?.panel?.firstResponder as? NSTextView else { return false }
            return textView.selectedRange().length > 0
        }
        if watchClipboard { ClipboardWatch.shared.activate() }
    }

    var isVisible: Bool { panel?.isVisible == true }

    /// The hotkey pressed while the panel is open. When `keepsPanel` says so, the panel keeps its draft, its takes
    /// and a run still writing (`PanelModel.hotKeyPressedAgain`) and takes the keyboard back, instead of opening
    /// afresh. That goes for every hotkey, a preset's included: one that writes and pastes right away does not do
    /// so here, since it would write over the box while the panel's own takes are waiting.
    func keepsOpenPanel(presetID: String?) -> Bool {
        guard let panel else { return false }
        let keeps = Self.keepsPanel(visible: panel.isVisible, isKey: panel.isKeyWindow, hasWork: model.hasWork) { [model] in
            FocusReader.pressOrigin(for: model.focus)
        }
        guard keeps else { return false }
        onTakingKeyboard()
        model.hotKeyPressedAgain(presetID: presetID)
        if !panel.isKeyWindow { panel.makeKeyAndOrderFront(nil) }
        return true
    }

    /// Whether a hotkey press keeps the open panel as it is. With the keyboard in the panel, always. The panel
    /// stays on screen when the keyboard goes elsewhere (to re-read the chat behind it, say), so then it depends
    /// on what the panel would lose and where the press came from: a panel holding work is kept unless the press
    /// came from another app or another text box, which is a fresh summon. A panel with nothing to lose opens
    /// afresh, so it shows the text box as it is now.
    nonisolated static func keepsPanel(visible: Bool, isKey: Bool, hasWork: Bool, origin: () -> FocusReader.PressOrigin) -> Bool {
        guard visible else { return false }
        if isKey { return true }
        return hasWork && origin() != .elsewhere
    }

    func summon(presetID: String? = nil) {
        // Before the field is read: its ⌘A ⌘C fallback changes the clipboard.
        let clipboard = ClipboardWatch.shared.captureForSummon()
        summon(focus: FocusReader.snapshot(prefill: Store.shared.settings.prefill), presetID: presetID, clipboard: clipboard)
    }

    /// Opens the panel on a field already read (instant mode hands over here), letting the caller set it up.
    func summon(focus: FocusSnapshot, presetID: String?, clipboard: ClipboardCandidate? = nil,
                configure: (PanelModel) -> Void = { _ in }) {
        toast.dismiss()
        endPractice()
        model.summonClipboard = clipboard
        caretRect = focus.caretRect
        fieldRect = FocusReader.fieldFrame(of: focus.element)
        open(focus: focus, presetID: presetID, configure: configure)
    }

    /// Opens the panel on onboarding's practice box: the same panel and model, with the box's text and frame
    /// standing in for the focused field. `paste` gets the chosen take; `cancel` runs if the panel closes without one.
    /// `arrange` gets the size the takes screen will have, may move the onboarding window to make room for it, and
    /// returns what the panel must keep clear and how far the box moved.
    func summonPractice(text: String, boxFrame: CGRect?,
                        arrange: ((CGSize) -> (keepClear: CGRect, moved: CGVector)?)? = nil,
                        paste: @escaping (String) -> Void, cancel: @escaping () -> Void) {
        toast.dismiss()
        endPractice()
        practice = (paste, cancel)
        practiceClear = nil
        caretRect = boxFrame
        fieldRect = boxFrame
        // The first try should show several takes to choose from, so it starts on a rewriting preset, not a proofreader.
        let presetID = Store.shared.presets.first { !$0.isMinimalEdits }?.id
        open(focus: FocusSnapshot(app: nil, text: text, source: .field, caretRect: boxFrame), presetID: presetID) { model in
            guard let plan = arrange?(self.takesSize(count: model.takeCount)) else { return }
            self.caretRect = boxFrame?.offsetBy(dx: plan.moved.dx, dy: plan.moved.dy)
            self.fieldRect = self.caretRect
            self.practiceClear = plan.keepClear
        }
        model.previewAppName = String(localized: "the practice box")
    }

    private func endPractice() {
        let cancel = practice?.cancel
        practice = nil
        cancel?()
    }

    private func open(focus: FocusSnapshot, presetID: String?, configure: (PanelModel) -> Void = { _ in }) {
        onTakingKeyboard()
        model.previewAppName = nil
        model.reset(focus: focus, presetID: presetID)
        configure(model)
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let wasVisible = panel.isVisible
        lastScreen = nil
        // A height from an earlier draft (more takes, longer text) would leave the panel padded with blank space.
        takesHeight = 0
        movedByHand = false
        side = plannedSide()
        layout()
        if wasVisible {
            panel.makeKeyAndOrderFront(nil)
        } else {
            summonAnimated(panel)
        }
    }

    // MARK: Motion

    /// The panel grows from the caret: scale 0.96 → 1 and a fade, 180 ms. Reduce Motion: the fade only.
    private func summonAnimated(_ panel: KeyPanel) {
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        if !Motion.reduceMotion, let view = panel.contentView {
            view.wantsLayer = true
            view.layoutSubtreeIfNeeded()
            let anchor = caretRect.map { caret in
                CGPoint(x: min(max(caret.midX - panel.frame.minX, 0), panel.frame.width),
                        y: min(max(caret.midY - panel.frame.minY, 0), panel.frame.height))
            } ?? CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            view.layer?.add(Self.scale(from: 0.96, to: 1, about: anchor, duration: Motion.standard), forKey: "summon")
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.standard
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    /// A scale animation about a point in the layer, ending where the layer already is.
    static func scale(from: CGFloat, to: CGFloat, about point: CGPoint, duration: Double) -> CABasicAnimation {
        func transform(_ scale: CGFloat) -> CATransform3D {
            var t = CATransform3DMakeTranslation(point.x, point.y, 0)
            t = CATransform3DScale(t, scale, scale, 1)
            return CATransform3DTranslate(t, -point.x, -point.y, 0)
        }
        let animation = CABasicAnimation(keyPath: "transform")
        animation.fromValue = transform(from)
        animation.toValue = transform(to)
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        return animation
    }

    /// Dismissing is faster than summoning (120 ms). The panel itself leaves at once, so focus and the paste go back
    /// to the app straight away; a still picture of it fades and shrinks a little in its place.
    private func dismissAnimated(_ panel: NSPanel, flyingFrom card: CGRect? = nil) {
        guard panel.isVisible else { return }
        guard let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            panel.orderOut(nil)
            return
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        // Taken from the picture before the panel goes, then flown once the panel's own ghost is up, so it's on top.
        let flight = card.flatMap { cardFlight(from: $0, in: view, picture: rep, panel: panel) }
        defer { flight?() }
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        let ghost = NSPanel(contentRect: panel.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        ghost.isOpaque = false
        ghost.backgroundColor = .clear
        ghost.hasShadow = true
        ghost.level = panel.level
        ghost.ignoresMouseEvents = true
        ghost.collectionBehavior = panel.collectionBehavior
        let imageView = NSImageView(frame: NSRect(origin: .zero, size: panel.frame.size))
        imageView.image = image
        imageView.imageScaling = .scaleAxesIndependently
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 12
        imageView.layer?.masksToBounds = true
        ghost.contentView = imageView
        ghost.orderFrontRegardless()
        panel.orderOut(nil)
        if !Motion.reduceMotion {
            let size = imageView.bounds.size
            let shrink = Self.scale(from: 1, to: 0.98, about: CGPoint(x: size.width / 2, y: size.height / 2), duration: Motion.quick)
            shrink.fillMode = .forwards
            shrink.isRemovedOnCompletion = false
            imageView.layer?.add(shrink, forKey: "dismiss")
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Motion.quick
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            ghost.animator().alphaValue = 0
        }, completionHandler: {
            ghost.orderOut(nil)
        })
    }

    /// The pasted take's card lifts 8% (90 ms), then flies to the caret, shrinking to a fifth and fading (260 ms),
    /// then a green ring glides from there to the paste toast's check (`LandingRing`). With no caret it shrinks where it is. Nil under Reduce Motion, or when
    /// the card isn't fully in view.
    private func cardFlight(from card: CGRect, in view: NSView, picture rep: NSBitmapImageRep, panel: NSPanel) -> (() -> Void)? {
        guard !Motion.reduceMotion, card.width > 0, card.height > 0, let full = rep.cgImage else { return nil }
        let visible = card.intersection(view.bounds)
        guard visible.width > 40, visible.height > 30 else { return nil }
        // The picture's pixels run from the top left, as SwiftUI's global space does; the screen's from the bottom.
        let scale = CGFloat(rep.pixelsWide) / view.bounds.width
        let pixels = CGRect(x: visible.minX * scale, y: visible.minY * scale, width: visible.width * scale, height: visible.height * scale)
        guard let cropped = full.cropping(to: pixels.integral) else { return nil }
        let start = CGRect(x: panel.frame.minX + visible.minX, y: panel.frame.minY + view.bounds.height - visible.maxY,
                           width: visible.width, height: visible.height)
        let lifted = start.insetBy(dx: -start.width * 0.04, dy: -start.height * 0.04).offsetBy(dx: 0, dy: 6)
        let size = CGSize(width: start.width / 5, height: start.height / 5)
        let centre = caretRect.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: start.midX, y: start.midY)
        let end = CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2, width: size.width, height: size.height)

        let ghost = Self.overlayPanel(frame: start, like: panel)
        let imageView = NSImageView(frame: NSRect(origin: .zero, size: start.size))
        imageView.image = NSImage(cgImage: cropped, size: start.size)
        imageView.imageScaling = .scaleAxesIndependently
        imageView.autoresizingMask = [.width, .height]
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 12
        imageView.layer?.masksToBounds = true
        ghost.contentView = imageView
        let landing = caretRect.map { _ in centre }
        // Once the take has landed and the paste is confirmed, a ring glides from there to the toast's check.
        let ring = landing.map { _ in LandingRing(like: panel) }
        landingRing = ring
        return {
            ghost.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.09
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                ghost.animator().setFrame(lifted, display: true)
            }, completionHandler: {
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.26
                    context.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.75, 0.4)
                    ghost.animator().setFrame(end, display: true)
                    ghost.animator().alphaValue = 0.15
                }, completionHandler: {
                    ghost.orderOut(nil)
                    if let landing { ring?.appear(at: landing) }
                })
            })
        }
    }

    /// A borderless, click-through window above the panel for a moment of motion.
    private static func overlayPanel(frame: CGRect, like panel: NSPanel) -> NSPanel {
        let window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = panel.level
        window.ignoresMouseEvents = true
        window.collectionBehavior = panel.collectionBehavior
        window.isReleasedWhenClosed = false
        return window
    }

    private func makePanel() -> KeyPanel {
        let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 660, height: 380),
                             styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                             backing: .buffered, defer: false)
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        [.closeButton, .miniaturizeButton, .zoomButton].forEach { panel.standardWindowButton($0)?.isHidden = true }
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = NSColor(Theme.surface)
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.onCancel = { [weak self] in self?.model.escape() }
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel, panel.isVisible, panel.frame != self.placedFrame else { return }
                self.movedByHand = true
            }
        }
        let hosting = NSHostingView(rootView: PanelRootView(model: model))
        // The controller sizes the panel (`layout`, `fitTakes`); the content must not resize it on its own.
        hosting.sizingOptions = []
        panel.contentView = hosting
        return panel
    }

    /// Each screen has its own size; the panel is re-placed whenever it changes.
    private func layout() {
        guard let panel else { return }
        let size: CGSize
        switch model.screen {
        case .compose: size = CGSize(width: 720, height: ComposeView.height + ReplyContextBar.extraHeight(model))
        case .presets: size = CGSize(width: 800, height: 560)
        case .takes:
            let count = max(model.cardCount, model.takeCount)
            size = CGSize(width: takesSize(count: count).width, height: takesHeight > 0 ? takesHeight : 520)
        }
        if model.screen == lastScreen, panel.frame.size == size { return }
        lastScreen = model.screen
        let spot = movedByHand
            ? PanelPlacement.keepingTopLeft(panel.frame, size: size, in: (panel.screen ?? NSScreen.main)?.visibleFrame ?? visibleFrame)
            : origin(for: size)
        place(panel, NSRect(origin: spot, size: size))
    }

    private func place(_ panel: NSPanel, _ frame: NSRect) {
        placedFrame = frame
        panel.setFrame(frame, display: true, animate: false)
    }

    /// The size of the takes screen for the current number of takes: the largest the panel usually gets.
    private func takesSize(count: Int) -> CGSize {
        CGSize(width: count <= 1 ? 720 : count == 2 ? 880 : 1060, height: 520)
    }

    /// The side the takes will fit on, so the compose screen opens there too and the panel doesn't jump when the
    /// takes arrive.
    private func plannedSide() -> PanelPlacement.Side? {
        let visible = visibleFrame
        guard let box = keepClear(on: visible) else { return nil }
        return PanelPlacement.side(planned: takesSize(count: model.takeCount), keepClear: box, in: visible)
    }

    /// Resizes the takes screen to what it needs. While takes stream in it only grows, so a regenerate doesn't
    /// shrink and regrow the panel.
    private func fitTakes(height: CGFloat) {
        guard let panel, model.screen == .takes, height > 0 else { return }
        let visible = (panel.screen ?? NSScreen.main)?.visibleFrame ?? panel.frame
        let target = min(height.rounded(.up), visible.height - 16)
        guard Self.shouldFit(target: target, current: panel.frame.height, running: model.running,
                             fittedThisOpen: takesHeight > 0) else { return }
        takesHeight = target
        var frame = panel.frame
        if movedByHand {
            frame.origin = PanelPlacement.keepingTopLeft(frame, size: CGSize(width: frame.width, height: target), in: visible)
            frame.size.height = target
            place(panel, frame)
            return
        }
        // Grow away from the text box: a panel above it keeps its bottom edge, any other keeps its top edge.
        let clear = keepClear(on: visible)
        if clear.map({ frame.minY < $0.maxY }) ?? true { frame.origin.y += frame.height - target }
        frame.size.height = target
        if !visible.contains(frame) || clear.map(frame.intersects) == true {
            frame.origin = origin(for: frame.size)
        }
        place(panel, frame)
    }

    /// Whether the takes screen should change to `target`. While a run is writing it only grows, but the first fit
    /// after the panel opens may shrink it: the size it opened at was a guess, not this run's.
    nonisolated static func shouldFit(target: CGFloat, current: CGFloat, running: Bool, fittedThisOpen: Bool) -> Bool {
        if abs(target - current) < 1 { return false }
        return !(running && fittedThisOpen && target < current)
    }

    private func keepClear(on visible: CGRect) -> CGRect? {
        if practice != nil, let practiceClear { return practiceClear }
        return PanelPlacement.keepClear(caret: caretRect, field: fieldRect, visible: visible)
    }

    private func origin(for size: CGSize) -> CGPoint {
        let visible = visibleFrame
        return PanelPlacement.origin(for: Store.shared.settings.panelPosition, size: size,
                                     keepClear: keepClear(on: visible), in: visible, prefer: side)
    }

    /// The display the panel opens on: the caret's, else the text box's, else the one with the window being typed in.
    private var visibleFrame: CGRect {
        guard let spot = caretRect ?? fieldRect else { return ScreenChoice.focused.visibleFrame }
        return ScreenChoice.screen(for: spot).visibleFrame
    }

    private func paste(index: Int, text: String, presetID: String?) {
        // Which history entry this take belongs to, taken now: the panel may be open on something else by the
        // time the paste's outcome is known.
        let receipt = model.takePasteReceipt()
        if let practice {
            self.practice = nil
            close()
            practice.paste(text)
            model.pasteEnded(.pasted, receipt: receipt)
            // As after any paste. Onboarding may have moved its window back meanwhile, so the box is asked again.
            // No undo: ⌘Z there is the box's own.
            let number = index + 1
            toast.show(message: String(localized: "Pasted take \(number)"), showUndo: false,
                       near: practiceBoxNow() ?? caretRect, onSaveExample: nil)
            return
        }
        let focus = model.focus
        let number = index + 1
        let app = focus?.app?.localizedName ?? String(localized: "the app")
        let restore = Store.shared.settings.restoreClipboard
        let nudge = model.coachNudge
        let celebrate = model.coachLessonReached
        model.coachNudge = nil
        model.coachLessonReached = false
        let action = Self.pasteAction(for: focus)
        // The take flies from its card to the caret as the panel goes, unless it's only going on the clipboard.
        if case .paste = action { close(flyingFrom: model.cardFrames[index]) } else { close() }
        guard case .paste(let replaceAll) = action else {
            // ⌘V would change nothing there, so no keys are sent and the toast doesn't claim a paste.
            putOnClipboard(model.takesAreMarkdown ? Markdown.plain(text) : text)
            if focus?.noTextBox == true {
                // Written in the panel with no text box to go back to: copying is what the button said it would do.
                toast.show(message: String(localized: "Copied take \(number)"), showUndo: false, near: caretRect, onSaveExample: nil)
                return
            }
            toast.show(message: Self.notPastedMessage(.readOnly, app: app, number: number), showUndo: false, near: caretRect,
                       notDone: true, onSaveExample: nil)
            return
        }
        // If the panel is opened again while the paste waits (for a held key, for the app), the keys would go to
        // the panel: the paste is called off instead.
        let cancelled: () -> Bool = { [weak self] in self?.isVisible == true }
        Paster.paste(text, into: focus, replaceAll: replaceAll, restoreClipboard: restore, cancelled: cancelled) { [weak self] outcome in
            guard let self else { return }
            self.model.pasteEnded(outcome, receipt: receipt)
            let ring = self.landingRing
            self.landingRing = nil
            if outcome == .cancelled { ring?.fade(); return }
            guard outcome == .pasted else {
                ring?.fade()
                // Nothing was typed anywhere: the field's app couldn't be brought back, or it came back without the
                // text box the draft was read from (another chat, say) or without the text that was read.
                let reason: NotPasted = outcome == .fieldChanged ? .fieldChanged : .couldNotReturn
                let message = Self.notPastedMessage(reason, app: app, number: number)
                self.toast.show(message: message, showUndo: false, near: self.caretRect, notDone: true, onSaveExample: nil)
                return
            }
            self.toast.show(message: restore ? String(localized: "Pasted take \(number) · your clipboard is back")
                                             : String(localized: "Pasted take \(number)"),
                            showUndo: true, near: self.caretRect, coachNote: nudge, celebrate: celebrate,
                            onCheck: { ring?.travel(to: $0) }) { [presetID] in
                guard let presetID else { return }
                Store.shared.addExample(text, toPreset: presetID)
            }
        }
    }

    /// What choosing a take does, from what was read when the panel opened.
    enum PasteAction: Equatable {
        /// The text can't be edited, or no text box had the keyboard: the take is left on the clipboard.
        case copyOnly
        /// `replaceAll` (⌘A ⌘V) only for a text box whose whole text was read. One that was empty, too long to
        /// read, or not read at all gets the take at the caret (⌘V).
        case paste(replaceAll: Bool)
    }

    nonisolated static func pasteAction(for focus: FocusSnapshot?) -> PasteAction {
        guard let focus else { return .paste(replaceAll: false) }
        if !focus.editable { return .copyOnly }
        return .paste(replaceAll: focus.source == .field && !focus.text.isEmpty)
    }

    /// Why a chosen take wasn't typed into the text box. Each one leaves it on the clipboard.
    enum NotPasted { case couldNotReturn, fieldChanged, readOnly }

    nonisolated static func notPastedMessage(_ reason: NotPasted, app: String, number: Int) -> String {
        switch reason {
        case .couldNotReturn: return String(localized: "Couldn't get back to \(app). Take \(number) is on the clipboard: press ⌘V")
        // "Couldn't confirm", not "changed": it also covers an app that can't say which text box has focus.
        case .fieldChanged: return String(localized: "Couldn't confirm the text box in \(app). Take \(number) is on the clipboard: press ⌘V")
        case .readOnly: return String(localized: "This text can't be edited. Take \(number) is on the clipboard: press ⌘V")
        }
    }

    private func copy(index: Int, text: String) {
        putOnClipboard(model.takesAreMarkdown ? Markdown.plain(text) : text)
        close()
        toast.show(message: String(localized: "Copied take \(index + 1)"), showUndo: false, near: caretRect, onSaveExample: nil)
    }

    /// Takes' own copy: not something the user copied to reply to (`ClipboardWatch`).
    private func putOnClipboard(_ text: String) {
        Paster.settleOwedRestore()
        ClipboardWatch.aboutToWrite()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        ClipboardWatch.ownWrite(.take)
    }

    private func showMoreMenu() {
        guard let panel, let view = panel.contentView else { return }
        let menu = NSMenu()
        let items: [(String, SettingsTab)] = [
            (String(localized: "Edit presets…"), .presets), (String(localized: "Writing rules…"), .writing),
            (String(localized: "English coach…"), .coach), (String(localized: "Model and defaults…"), .model),
            (String(localized: "History…"), .history),
        ]
        for (title, tab) in items {
            let item = NSMenuItem(title: title, action: #selector(MenuTarget.open(_:)), keyEquivalent: "")
            item.representedObject = tab.rawValue
            item.target = MenuTarget.shared
            menu.addItem(item)
        }
        MenuTarget.shared.handler = { [weak self] tab in
            self?.close()
            SettingsWindowController.shared.show(tab: tab, newPreset: false)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 16, y: 56), in: view)
    }

    /// `flyingFrom` is the pasted take's card, in the panel's SwiftUI global space (`PanelModel.cardFrames`).
    func close(flyingFrom card: CGRect? = nil) {
        model.dictation.dismiss()
        model.panelClosed()
        if let panel { dismissAnimated(panel, flyingFrom: card) }
        endPractice()
    }
}

/// Which display the panel and toast open on: the one the caret is on.
enum ScreenChoice {
    /// The caret's display, so a full-screen app on a second display keeps the panel with it.
    @MainActor static func screen(for caret: CGRect?) -> NSScreen {
        let screens = NSScreen.screens
        return index(for: caret, in: screens.map(\.frame)).map { screens[$0] } ?? NSScreen.main ?? screens[0]
    }

    /// The display holding the caret's centre, else the one it overlaps most (Cocoa coordinates). A caret on the
    /// seam used to go to whichever display came first in the list.
    static func index(for caret: CGRect?, in frames: [CGRect]) -> Int? {
        guard let caret else { return nil }
        let centre = CGPoint(x: caret.midX, y: caret.midY)
        if let hit = frames.firstIndex(where: { $0.contains(centre) }) { return hit }
        let overlaps = frames.enumerated().map { ($0.offset, $0.element.intersection(caret)) }.filter { !$0.1.isNull }
        return overlaps.max { $0.1.width * $0.1.height < $1.1.width * $1.1.height }?.0
    }
}

/// Target for NSMenu items, which need an Objective-C selector.
final class MenuTarget: NSObject {
    static let shared = MenuTarget()
    var handler: (SettingsTab) -> Void = { _ in }

    @objc func open(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let tab = SettingsTab(rawValue: raw) { handler(tab) }
    }
}

/// The green ring that marks a confirmed paste: once the take has landed at the caret and the toast's check is known,
/// it leaves the landing point and glides to the check in one move, closing around it (320 ms), then pulses and
/// fades. Called off (no paste), or with no toast within four seconds of landing, it never shows.
@MainActor
final class LandingRing {
    private static let side: CGFloat = 72
    /// The ring's size around the toast's check, as a share of `side`.
    private static let around: CGFloat = 26 / 72
    private static let green = NSColor(red: 0.5, green: 0.83, blue: 0.66, alpha: 1)

    private let window: NSPanel
    private let ring = CAShapeLayer()
    private var shown = false
    /// The card's flight has ended.
    private var landed: CGPoint?
    private var target: CGPoint?
    private var finished = false

    init(like panel: NSPanel) {
        let side = Self.side
        window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: side, height: side), styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        // Above the toast, so it closes around the check rather than under it.
        window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        window.ignoresMouseEvents = true
        window.collectionBehavior = panel.collectionBehavior
        window.isReleasedWhenClosed = false
        let view = NSView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        view.wantsLayer = true
        // Scaled about its centre by `PanelController.scale`, which expects the corner as the anchor.
        ring.anchorPoint = .zero
        ring.frame = view.bounds
        ring.path = CGPath(ellipseIn: view.bounds.insetBy(dx: 4, dy: 4), transform: nil)
        ring.fillColor = Self.green.withAlphaComponent(0.16).cgColor
        ring.strokeColor = Self.green.cgColor
        ring.lineWidth = 5
        view.layer?.addSublayer(ring)
        window.contentView = view
    }

    /// The card's flight ended at `point`, where the ring sets off from.
    func appear(at point: CGPoint) {
        guard !finished else { return }
        landed = point
        FocusLog.note("landing ring: landed at \(Int(point.x)),\(Int(point.y))")
        if let target {
            close(around: target)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [self] in
                if !finished { FocusLog.note("landing ring: no toast check in time"); fade() }
            }
        }
    }

    /// `point` is the centre of the toast's check, on screen.
    func travel(to point: CGPoint) {
        guard !finished else { return }
        if landed != nil { close(around: point) } else { target = point }
    }

    func fade() {
        guard !finished else { return }
        finished = true
        guard shown else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Motion.standard
            window.animator().alphaValue = 0
        }, completionHandler: { [window] in window.orderOut(nil) })
    }

    private func close(around point: CGPoint) {
        guard !finished else { return }
        finished = true
        shown = true
        let side = Self.side
        let start = landed ?? point
        let duration = 0.32
        window.setFrameOrigin(CGPoint(x: start.x - side / 2, y: start.y - side / 2))
        window.orderFrontRegardless()
        // One move: the ring glides from the landing point to the check while it closes from wide to around it.
        let shrink = Self.scale(from: 0.7, to: Self.around, duration: duration)
        shrink.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        shrink.fillMode = .forwards
        shrink.isRemovedOnCompletion = false
        ring.add(shrink, forKey: "shrink")
        let fadeIn = CABasicAnimation(keyPath: "opacity")
        fadeIn.fromValue = 0
        fadeIn.toValue = 1
        fadeIn.duration = 0.08
        ring.add(fadeIn, forKey: "fadeIn")
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrame(CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side), display: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [window, ring] in
            // Settled around the check: one small pulse out, then gone.
            let pulse = Self.scale(from: Self.around, to: Self.around * 1.2, duration: 0.3)
            pulse.fillMode = .forwards
            pulse.isRemovedOnCompletion = false
            ring.add(pulse, forKey: "pulse")
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.3
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                window.animator().alphaValue = 0
            }, completionHandler: { window.orderOut(nil) })
        }
    }

    private static func scale(from: CGFloat, to: CGFloat, duration: Double) -> CABasicAnimation {
        PanelController.scale(from: from, to: to, about: CGPoint(x: side / 2, y: side / 2), duration: duration)
    }
}
