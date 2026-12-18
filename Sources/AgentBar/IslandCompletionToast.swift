import Cocoa

/// Floating completion toast bubbles hanging right below the island pill.
/// Appears whenever a working session finishes (`thinking`/`tool` → `done`),
/// stays visible until clicked or dismissed, arranges multiple sessions in a
/// non-overlapping grid below the island, and stays out of the way whenever
/// the main island expands.
final class IslandCompletionToastController {
    private struct Entry {
        let id: String
        let session: Session
        let panel: CompletionBubblePanel
        let view: CompletionBubbleView
    }

    private var entries: [Entry] = []
    private var suppressed = false
    private var lastAnchorBottomY: CGFloat?
    private let bubbleWidth: CGFloat = 316
    private let bubbleHeight: CGFloat = 54
    private let horizontalGap: CGFloat = 8
    private let verticalGap: CGFloat = 8
    private let screenPadding: CGFloat = 16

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
        if let anchorBottomY { lastAnchorBottomY = anchorBottomY }
        let resolvedAnchor = anchorBottomY ?? lastAnchorBottomY

        // Replace any existing bubble for the same session.
        if let existingIdx = entries.firstIndex(where: { $0.id == session.id }) {
            remove(at: existingIdx, animated: false)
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
        panel.contentView = view

        let entry = Entry(id: session.id, session: session, panel: panel, view: view)
        entries.append(entry)

        if !suppressed {
            let targetFrame = frameForIndex(entries.count - 1, total: entries.count, on: screen, anchorBottomY: resolvedAnchor)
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
            relayout(on: screen, anchorBottomY: resolvedAnchor, animated: true)
        }

        if Self.soundEnabled {
            if let sound = NSSound(named: NSSound.Name("Glass")) {
                sound.volume = 0.35
                sound.play()
            }
        }
    }

    func setSuppressed(_ suppress: Bool, anchorBottomY: CGFloat? = nil) {
        if let anchorBottomY { lastAnchorBottomY = anchorBottomY }
        guard suppress != suppressed else { return }
        suppressed = suppress
        if suppress {
            for entry in entries {
                entry.panel.orderOut(nil)
            }
        } else if let screen = IslandGeometry.screen {
            let resolvedAnchor = anchorBottomY ?? lastAnchorBottomY
            for (i, entry) in entries.enumerated() {
                let target = frameForIndex(i, total: entries.count, on: screen, anchorBottomY: resolvedAnchor)
                entry.panel.setFrame(target, display: true)
                entry.panel.alphaValue = 1
                entry.panel.orderFront(nil)
            }
        }
    }

    func reposition(anchorBottomY: CGFloat? = nil) {
        if let anchorBottomY { lastAnchorBottomY = anchorBottomY }
        guard !suppressed, !entries.isEmpty, let screen = IslandGeometry.screen else { return }
        relayout(on: screen, anchorBottomY: anchorBottomY ?? lastAnchorBottomY, animated: false)
    }

    func dismissAll() {
        for entry in entries {
            entry.panel.orderOut(nil)
        }
        entries.removeAll()
    }

    private func dismiss(id: String, animated: Bool) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        remove(at: idx, animated: animated)
        if !suppressed, let screen = IslandGeometry.screen {
            relayout(on: screen, anchorBottomY: lastAnchorBottomY, animated: true)
        }
    }

    private func remove(at idx: Int, animated: Bool) {
        let entry = entries.remove(at: idx)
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
        let total = entries.count
        for (i, entry) in entries.enumerated() {
            let target = frameForIndex(i, total: total, on: screen, anchorBottomY: anchorBottomY)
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

    private func frameForIndex(_ index: Int, total: Int, on screen: NSScreen, anchorBottomY: CGFloat?) -> NSRect {
        let visible = screen.visibleFrame
        let usableWidth = max(bubbleWidth, visible.width - screenPadding * 2)
        let maxCols = max(1, Int((usableWidth + horizontalGap) / (bubbleWidth + horizontalGap)))
        let row = index / maxCols
        let col = index % maxCols
        let itemsInRow = min(maxCols, max(1, total - row * maxCols))
        let rowWidth = CGFloat(itemsInRow) * bubbleWidth + CGFloat(max(0, itemsInRow - 1)) * horizontalGap

        let centerX = IslandGeometry.notch(on: screen)?.midX ?? visible.midX
        let minStartX = visible.minX + screenPadding
        let maxStartX = max(minStartX, visible.maxX - screenPadding - rowWidth)
        let startX = min(max(centerX - rowWidth / 2, minStartX), maxStartX)

        let pillBottom = anchorBottomY ?? (screen.frame.maxY - IslandGeometry.barHeight(on: screen) - IslandController.pillHeight)
        let x = startX + CGFloat(col) * (bubbleWidth + horizontalGap)
        let y = pillBottom - verticalGap - bubbleHeight - CGFloat(row) * (bubbleHeight + verticalGap)
        return NSRect(x: x.rounded(),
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

        let recap = session.recap.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = session.prompt.trimmingCharacters(in: .whitespacesAndNewlines)

        let who: String
        if !session.project.isEmpty {
            who = "\(session.agent.name) · \(session.project)"
        } else if !prompt.isEmpty && !recap.isEmpty {
            who = "\(session.agent.name) · \(prompt)"
        } else {
            who = session.agent.name
        }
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
        if !recap.isEmpty {
            detailText = recap
        } else if !prompt.isEmpty {
            detailText = prompt
        } else {
            let shortID = String(session.id.prefix(8))
            detailText = shortID.isEmpty
                ? "点击跳转到 \(session.agent.name)"
                : "对话 #\(shortID) · 点击跳转"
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
