import Cocoa

/// Floating completion toast bubbles hanging right below the island pill.
/// Appears whenever a working session finishes (`thinking`/`tool` → `done`),
/// lets the user click directly to jump to the session's GUI app or terminal,
/// and stays out of the way whenever the main island expands.
final class IslandCompletionToastController {
    private struct Entry {
        let id: String
        let session: Session
        let panel: CompletionBubblePanel
        let view: CompletionBubbleView
        var dismissWork: DispatchWorkItem?
        var hovered = false
    }

    private var entries: [Entry] = []
    private var suppressed = false
    private let maxVisible = 3
    private let bubbleWidth: CGFloat = 316
    private let bubbleHeight: CGFloat = 54
    private let verticalGap: CGFloat = 8
    private let autoDismissSeconds: TimeInterval = 8.0

    var onSelect: ((Session) -> Void)?

    static var enabled: Bool {
        if UserDefaults.standard.object(forKey: "completionBubbleEnabled") == nil { return true }
        return UserDefaults.standard.bool(forKey: "completionBubbleEnabled")
    }

    static var soundEnabled: Bool {
        if UserDefaults.standard.object(forKey: "completionBubbleSound") == nil { return true }
        return UserDefaults.standard.bool(forKey: "completionBubbleSound")
    }

    func show(session: Session, anchorBottomY: CGFloat? = nil) {
        guard Self.enabled, let screen = IslandGeometry.screen else { return }

        // Replace any existing bubble for the same session.
        if let existingIdx = entries.firstIndex(where: { $0.id == session.id }) {
            remove(at: existingIdx, animated: false)
        }
        while entries.count >= maxVisible {
            remove(at: 0, animated: false)
        }

        let panel = CompletionBubblePanel(width: bubbleWidth, height: bubbleHeight)
        let mark = IconRenderer.shared.sprite(for: session.agent).restingColor
        let view = CompletionBubbleView(session: session, mark: mark, width: bubbleWidth, height: bubbleHeight)
        view.onClick = { [weak self] in
            guard let self else { return }
            self.dismiss(id: session.id, animated: true)
            self.onSelect?(session)
        }
        view.onClose = { [weak self] in
            self?.dismiss(id: session.id, animated: true)
        }
        view.onHover = { [weak self] inside in
            self?.setHovered(inside, id: session.id)
        }
        panel.contentView = view

        let entry = Entry(id: session.id, session: session, panel: panel, view: view)
        entries.append(entry)
        scheduleDismiss(id: session.id, after: autoDismissSeconds)

        if !suppressed {
            let targetFrame = frameForIndex(entries.count - 1, on: screen, anchorBottomY: anchorBottomY)
            var startFrame = targetFrame
            startFrame.origin.y += 10
            panel.setFrame(startFrame, display: false)
            panel.alphaValue = 0
            panel.orderFront(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                ctx.allowsImplicitAnimation = true
                panel.animator().alphaValue = 1
                panel.animator().setFrame(targetFrame, display: true)
            }
            relayout(on: screen, anchorBottomY: anchorBottomY, animated: true)
        }

        if Self.soundEnabled {
            if let sound = NSSound(named: NSSound.Name("Glass")) {
                sound.volume = 0.35
                sound.play()
            }
        }
    }

    func setSuppressed(_ suppress: Bool, anchorBottomY: CGFloat? = nil) {
        guard suppress != suppressed else { return }
        suppressed = suppress
        if suppress {
            for entry in entries {
                entry.panel.orderOut(nil)
            }
        } else if let screen = IslandGeometry.screen {
            for (i, entry) in entries.enumerated() {
                let target = frameForIndex(i, on: screen, anchorBottomY: anchorBottomY)
                entry.panel.setFrame(target, display: true)
                entry.panel.alphaValue = 1
                entry.panel.orderFront(nil)
            }
        }
    }

    func reposition(anchorBottomY: CGFloat? = nil) {
        guard !suppressed, !entries.isEmpty, let screen = IslandGeometry.screen else { return }
        relayout(on: screen, anchorBottomY: anchorBottomY, animated: false)
    }

    func dismissAll() {
        for entry in entries {
            entry.dismissWork?.cancel()
            entry.panel.orderOut(nil)
        }
        entries.removeAll()
    }

    private func setHovered(_ inside: Bool, id: String) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[idx].hovered = inside
        if inside {
            entries[idx].dismissWork?.cancel()
            entries[idx].dismissWork = nil
        } else {
            scheduleDismiss(id: id, after: 3.0)
        }
    }

    private func scheduleDismiss(id: String, after delay: TimeInterval) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[idx].dismissWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.dismiss(id: id, animated: true)
        }
        entries[idx].dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func dismiss(id: String, animated: Bool) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        remove(at: idx, animated: animated)
        if !suppressed, let screen = IslandGeometry.screen {
            relayout(on: screen, anchorBottomY: nil, animated: true)
        }
    }

    private func remove(at idx: Int, animated: Bool) {
        let entry = entries.remove(at: idx)
        entry.dismissWork?.cancel()
        let panel = entry.panel
        panel.ignoresMouseEvents = true
        guard animated, panel.isVisible else {
            panel.orderOut(nil)
            return
        }
        var endFrame = panel.frame
        endFrame.origin.y += 8
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            ctx.allowsImplicitAnimation = true
            panel.animator().alphaValue = 0
            panel.animator().setFrame(endFrame, display: true)
        }, completionHandler: {
            panel.orderOut(nil)
            panel.alphaValue = 1
        })
    }

    private func relayout(on screen: NSScreen, anchorBottomY: CGFloat?, animated: Bool) {
        for (i, entry) in entries.enumerated() {
            let target = frameForIndex(i, on: screen, anchorBottomY: anchorBottomY)
            if animated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.20
                    ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                    ctx.allowsImplicitAnimation = true
                    entry.panel.animator().setFrame(target, display: true)
                }
            } else {
                entry.panel.setFrame(target, display: true)
            }
        }
    }

    private func frameForIndex(_ index: Int, on screen: NSScreen, anchorBottomY: CGFloat?) -> NSRect {
        let centerX = IslandGeometry.notch(on: screen)?.midX ?? screen.frame.midX
        let pillBottom = anchorBottomY ?? (screen.frame.maxY - IslandGeometry.barHeight(on: screen) - IslandController.pillHeight)
        let y = pillBottom - verticalGap - bubbleHeight - CGFloat(index) * (bubbleHeight + verticalGap)
        return NSRect(x: (centerX - bubbleWidth / 2).rounded(),
                      y: y.rounded(),
                      width: bubbleWidth,
                      height: bubbleHeight)
    }
}

private final class CompletionBubblePanel: NSPanel {
    init(width: CGFloat, height: CGFloat) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .statusBar
        collectionBehavior = IslandPanel.behavior
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        ignoresMouseEvents = false
        becomesKeyOnlyIfNeeded = true
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class CompletionBubbleView: NSView {
    var onClick: (() -> Void)?
    var onClose: (() -> Void)?
    var onHover: ((Bool) -> Void)?

    private var trackingArea: NSTrackingArea?
    private let closeButton = NSButton()
    private var isHovered = false

    private static let emerald = NSColor(srgbRed: 0.204, green: 0.827, blue: 0.600, alpha: 1.0)

    init(session: Session, mark: NSImage, width: CGFloat, height: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.backgroundColor = NSColor(srgbRed: 0.05, green: 0.05, blue: 0.06, alpha: 0.96).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = Self.emerald.withAlphaComponent(0.38).cgColor
        layer?.masksToBounds = true

        let iconView = NSImageView(image: mark)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        let who = session.project.isEmpty
            ? session.agent.name
            : "\(session.agent.name) · \(session.project)"
        let titleLabel = NSTextField(labelWithString: who)
        titleLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let badge = NSTextField(labelWithString: "已完成")
        badge.font = .systemFont(ofSize: 10, weight: .medium)
        badge.textColor = Self.emerald
        badge.wantsLayer = true
        badge.layer?.backgroundColor = Self.emerald.withAlphaComponent(0.16).cgColor
        badge.layer?.cornerRadius = 5
        badge.alignment = .center
        badge.translatesAutoresizingMaskIntoConstraints = false

        let detailText: String
        let recap = session.recap.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = session.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !recap.isEmpty {
            detailText = recap
        } else if !prompt.isEmpty {
            detailText = prompt
        } else {
            detailText = "点击跳转到 \(session.agent.name)"
        }
        let subtitleLabel = NSTextField(labelWithString: detailText)
        subtitleLabel.font = .systemFont(ofSize: 11)
        subtitleLabel.textColor = IslandInk.quiet
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        closeButton.title = "×"
        closeButton.isBordered = false
        closeButton.font = .systemFont(ofSize: 14, weight: .regular)
        closeButton.contentTintColor = NSColor.white.withAlphaComponent(0.5)
        closeButton.target = self
        closeButton.action = #selector(handleClose)
        closeButton.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(badge)
        addSubview(subtitleLabel)
        addSubview(closeButton)

        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        badge.setContentHuggingPriority(.required, for: .horizontal)
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 22),
            iconView.heightAnchor.constraint(equalToConstant: 22),

            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 22),
            closeButton.heightAnchor.constraint(equalToConstant: 22),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 10),

            badge.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 6),
            badge.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -6),
            badge.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            badge.widthAnchor.constraint(greaterThanOrEqualToConstant: 42),
            badge.heightAnchor.constraint(equalToConstant: 16),

            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -6),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        layer?.borderColor = Self.emerald.withAlphaComponent(0.75).cgColor
        layer?.backgroundColor = NSColor(srgbRed: 0.09, green: 0.09, blue: 0.11, alpha: 0.98).cgColor
        NSCursor.pointingHand.set()
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        layer?.borderColor = Self.emerald.withAlphaComponent(0.38).cgColor
        layer?.backgroundColor = NSColor(srgbRed: 0.05, green: 0.05, blue: 0.06, alpha: 0.96).cgColor
        NSCursor.arrow.set()
        onHover?(false)
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard bounds.contains(pt), !closeButton.frame.contains(pt) else { return }
        onClick?()
    }

    @objc private func handleClose() {
        onClose?()
    }
}
