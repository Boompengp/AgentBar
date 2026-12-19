import Cocoa

/// Floating completion toast bubbles hanging right below the island.
/// Appears whenever a working session finishes (`thinking`/`tool` → `done`),
/// stays visible until clicked or dismissed, arranges multiple sessions in a
/// non-overlapping grid below the collapsed pill or the expanded panel.
final class IslandCompletionToastController {
    private struct Entry {
        let id: String
        let session: Session
        let panel: CompletionBubblePanel
        let view: CompletionBubbleView
        var hovered = false
        var visibleDismissWork: DispatchWorkItem?
    }

    private var entries: [Entry] = []
    private var currentAnchorBottomY: CGFloat?
    private var visibilityTimer: Timer?
    private let bubbleWidth: CGFloat = 316
    private let bubbleHeight: CGFloat = 54
    private let horizontalGap: CGFloat = 8
    private let verticalGap: CGFloat = 8
    private let screenPadding: CGFloat = 16
    private let visibleAutoDismissSeconds: TimeInterval = 3.0

    var onSelect: ((Session) -> Void)?

    static var enabled: Bool {
        if UserDefaults.standard.object(forKey: "completionBubbleEnabled") == nil { return true }
        return UserDefaults.standard.bool(forKey: "completionBubbleEnabled")
    }

    static var soundEnabled: Bool {
        if UserDefaults.standard.object(forKey: "completionBubbleSound") == nil { return true }
        return UserDefaults.standard.bool(forKey: "completionBubbleSound")
    }

    static var autoDismissWhenVisible: Bool {
        if UserDefaults.standard.object(forKey: "completionBubbleAutoDismissWhenVisible") == nil { return true }
        return UserDefaults.standard.bool(forKey: "completionBubbleAutoDismissWhenVisible")
    }

    func show(session: Session, anchorBottomY: CGFloat? = nil) {
        guard Self.enabled, let screen = IslandGeometry.screen else { return }
        if let anchorBottomY { currentAnchorBottomY = anchorBottomY }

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
        view.onHover = { [weak self] inside in
            self?.setHovered(inside, id: session.id)
        }
        panel.contentView = view

        let entry = Entry(id: session.id, session: session, panel: panel, view: view)
        entries.append(entry)
        ensureVisibilityTimer()
        evaluateVisibility()

        let targetFrame = frameForIndex(entries.count - 1, total: entries.count, on: screen)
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
        relayout(on: screen, animated: true)

        if Self.soundEnabled {
            if let sound = NSSound(named: NSSound.Name("Glass")) {
                sound.volume = 0.35
                sound.play()
            }
        }
    }

    func reposition(anchorBottomY: CGFloat? = nil,
                    duration: TimeInterval = 0,
                    timingFunction: CAMediaTimingFunction? = nil) {
        if let anchorBottomY { currentAnchorBottomY = anchorBottomY }
        guard !entries.isEmpty, let screen = IslandGeometry.screen else { return }
        let total = entries.count
        let moves = entries.enumerated().compactMap { (i, entry) -> (CompletionBubblePanel, NSRect)? in
            let target = frameForIndex(i, total: total, on: screen)
            return entry.panel.frame == target ? nil : (entry.panel, target)
        }
        guard !moves.isEmpty else { return }
        if duration > 0 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = duration
                ctx.timingFunction = timingFunction ?? CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                ctx.allowsImplicitAnimation = true
                for (panel, target) in moves {
                    panel.animator().setFrame(target, display: true)
                }
            }
        } else {
            for (panel, target) in moves {
                panel.setFrame(target, display: true)
            }
        }
    }

    func dismissAll() {
        stopVisibilityTimer()
        for entry in entries {
            entry.visibleDismissWork?.cancel()
            entry.panel.orderOut(nil)
        }
        entries.removeAll()
    }

    private func setHovered(_ inside: Bool, id: String) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[idx].hovered = inside
        if inside {
            entries[idx].visibleDismissWork?.cancel()
            entries[idx].visibleDismissWork = nil
        } else {
            evaluateVisibility()
        }
    }

    private func ensureVisibilityTimer() {
        guard Self.autoDismissWhenVisible, visibilityTimer == nil, !entries.isEmpty else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.evaluateVisibility()
        }
        timer.tolerance = 0.2
        visibilityTimer = timer
    }

    private func stopVisibilityTimer() {
        visibilityTimer?.invalidate()
        visibilityTimer = nil
    }

    private func evaluateVisibility() {
        guard !entries.isEmpty else { stopVisibilityTimer(); return }
        guard Self.autoDismissWhenVisible else {
            for i in entries.indices {
                entries[i].visibleDismissWork?.cancel()
                entries[i].visibleDismissWork = nil
            }
            stopVisibilityTimer()
            return
        }
        let snapshot = Self.onScreenWindowSnapshot()
        for i in entries.indices {
            if entries[i].hovered {
                entries[i].visibleDismissWork?.cancel()
                entries[i].visibleDismissWork = nil
                continue
            }
            let targetPIDs = Self.targetPIDs(for: entries[i].session)
            let visible = !targetPIDs.isEmpty && Self.isAnyWindowVisible(for: targetPIDs, in: snapshot)
            if visible {
                if entries[i].visibleDismissWork == nil {
                    let id = entries[i].id
                    let work = DispatchWorkItem { [weak self] in
                        guard let self,
                              let idx = self.entries.firstIndex(where: { $0.id == id }),
                              !self.entries[idx].hovered else { return }
                        self.dismiss(id: id, animated: true)
                    }
                    entries[i].visibleDismissWork = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + visibleAutoDismissSeconds, execute: work)
                }
            } else {
                entries[i].visibleDismissWork?.cancel()
                entries[i].visibleDismissWork = nil
            }
        }
    }

    private static func targetPIDs(for session: Session) -> Set<Int32> {
        var pids: Set<Int32> = []
        let myPID = getpid()
        if let host = ProcessAncestry.hostApplication(of: session.pid),
           host.processIdentifier != myPID {
            pids.insert(host.processIdentifier)
        }
        if pids.isEmpty {
            let bundleID: String?
            switch session.agentID {
            case "codex": bundleID = "com.openai.codex"
            case "antigravity": bundleID = "com.google.antigravity"
            case "claude": bundleID = session.entrypoint == "claude-desktop" ? "com.anthropic.claudefordesktop" : nil
            default: bundleID = nil
            }
            if let bundleID {
                for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
                    pids.insert(app.processIdentifier)
                }
            }
        }
        return pids
    }

    private struct WindowSnapshotItem {
        let pid: Int32
        let bounds: CGRect
        let alpha: Double
    }

    private struct WindowSnapshot {
        let windows: [WindowSnapshotItem]
        let displayBounds: [CGRect]
    }

    private static func onScreenWindowSnapshot() -> WindowSnapshot {
        var displayCount: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &displayCount)
        var displays: [CGRect] = []
        if displayCount > 0 {
            var ids = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
            if CGGetActiveDisplayList(displayCount, &ids, &displayCount) == .success {
                displays = ids.prefix(Int(displayCount)).map { CGDisplayBounds($0) }
            }
        }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else {
            return WindowSnapshot(windows: [], displayBounds: displays)
        }
        let myPID = getpid()
        var items: [WindowSnapshotItem] = []
        for entry in list {
            guard (entry[kCGWindowLayer as String] as? Int ?? -1) == 0,
                  let pid = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  pid != myPID,
                  let alpha = (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue,
                  alpha > 0.2,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width >= 80, bounds.height >= 80 else { continue }
            items.append(WindowSnapshotItem(pid: pid, bounds: bounds, alpha: alpha))
        }
        return WindowSnapshot(windows: items, displayBounds: displays)
    }

    /// Walks front-to-back windows and checks whether at least 30% of a target app's
    /// window area inside active displays is uncovered by opaque windows in front of it.
    private static func isAnyWindowVisible(for targetPIDs: Set<Int32>, in snapshot: WindowSnapshot) -> Bool {
        var occluders: [CGRect] = []
        for w in snapshot.windows {
            if targetPIDs.contains(w.pid) {
                guard w.bounds.width >= 120, w.bounds.height >= 120 else { continue }
                for screenRect in snapshot.displayBounds {
                    let clipped = w.bounds.intersection(screenRect)
                    guard !clipped.isNull, clipped.width >= 100, clipped.height >= 100 else { continue }
                    let steps = 5
                    var uncovered = 0
                    let total = steps * steps
                    for gx in 0..<steps {
                        for gy in 0..<steps {
                            let pt = CGPoint(
                                x: clipped.minX + (CGFloat(gx) + 0.5) * clipped.width / CGFloat(steps),
                                y: clipped.minY + (CGFloat(gy) + 0.5) * clipped.height / CGFloat(steps)
                            )
                            if !occluders.contains(where: { $0.contains(pt) }) {
                                uncovered += 1
                            }
                        }
                    }
                    if uncovered * 10 >= total * 3 { return true }
                }
            } else if w.alpha >= 0.85 {
                occluders.append(w.bounds)
            }
        }
        return false
    }

    private func dismiss(id: String, animated: Bool) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        remove(at: idx, animated: animated)
        if let screen = IslandGeometry.screen {
            relayout(on: screen, animated: true)
        }
    }

    private func remove(at idx: Int, animated: Bool) {
        let entry = entries.remove(at: idx)
        entry.visibleDismissWork?.cancel()
        if entries.isEmpty { stopVisibilityTimer() }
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

    private func relayout(on screen: NSScreen, animated: Bool) {
        let total = entries.count
        for (i, entry) in entries.enumerated() {
            let target = frameForIndex(i, total: total, on: screen)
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

    private func frameForIndex(_ index: Int, total: Int, on screen: NSScreen) -> NSRect {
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

        let defaultBottom = screen.frame.maxY - IslandGeometry.barHeight(on: screen) - IslandGeometry.topGap - IslandController.pillHeight
        let pillBottom = currentAnchorBottomY ?? defaultBottom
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
