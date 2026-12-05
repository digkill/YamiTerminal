import AppKit

struct SFTPTransferStatus {
    enum Direction { case upload, download }
    enum Phase { case transferring, completed, failed }
    let direction: Direction
    let localFile: URL
    let remoteFile: URL
    let host: String
    var bytes: UInt64 = 0
    var total: UInt64?
    var phase: Phase = .transferring

    var name: String { direction == .upload ? localFile.lastPathComponent : remoteFile.lastPathComponent }
    var source: String { direction == .upload ? localPath : remotePath }
    var destination: String { direction == .upload ? remotePath : localPath }
    private var localPath: String { "Mac · " + localFile.path }
    private var remotePath: String { host + " · " + remoteFile.path }
}

final class TerminalStatusBar: NSView {
    static let height: CGFloat = 27

    static let transferHeight: CGFloat = 79
    private let transferTitle = NSTextField(labelWithString: "")
    private let transferAmount = NSTextField(labelWithString: "")
    private let source = NSTextField(labelWithString: "")
    private let destination = NSTextField(labelWithString: "")
    private let progress = NSProgressIndicator()
    private let transferRows = NSStackView()

    enum Activity: Equatable {
        case shell(String)
        case command(String)
        case finished
        case failed

        var title: String {
            switch self {
            case .shell(let name), .command(let name): name
            case .finished: String(localized: "Completed")
            case .failed: String(localized: "Failed")
            }
        }

        var symbol: String {
            switch self {
            case .shell: "terminal"
            case .command: "play.fill"
            case .finished: "stop.circle"
            case .failed: "exclamationmark.circle"
            }
        }
    }

    private let host = NSTextField(labelWithString: "")
    private let back = NSButton()
    private let forward = NSButton()
    private let history = NSButton()
    private let activityIcon = NSImageView()
    private let path = DirectoryPathControl()
    weak var controller: TerminalPaneController? {
        didSet { path.controller = controller }
    }
    private let process = NSTextField(labelWithString: "")
    private let grid = NSTextField(labelWithString: "")
    private var lastActivity: Activity?
    private var preferences = AppearancePreferences()
    var highlightsPane = false { didSet { needsDisplay = true } }
    private var surface = NSColor.windowBackgroundColor
    private var rule = NSColor.separatorColor

    override init(frame: NSRect) {
        super.init(frame: frame)
        configure(back, symbol: "chevron.left", label: String(localized: "Go Back"), action: #selector(goBack))
        configure(forward, symbol: "chevron.right", label: String(localized: "Go Forward"), action: #selector(goForward))
        configure(history, symbol: "clock.arrow.circlepath", label: String(localized: "Folder History"), action: #selector(showHistory))
        activityIcon.symbolConfiguration = .init(pointSize: 10, weight: .medium)
        activityIcon.setAccessibilityElement(false)
        activityIcon.widthAnchor.constraint(equalToConstant: 14).isActive = true
        for label in [host, process, grid] {
            label.font = .systemFont(ofSize: 11)
            label.lineBreakMode = .byTruncatingMiddle
            label.maximumNumberOfLines = 1
        }
        grid.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        path.pathStyle = .standard
        path.controlSize = .small
        path.isEditable = false
        path.backgroundColor = .clear
        path.target = self
        path.action = #selector(clickPath(_:))
        path.setContentHuggingPriority(.defaultLow, for: .horizontal)
        path.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        grid.setContentCompressionResistancePriority(.required, for: .horizontal)
        path.setAccessibilityLabel(String(localized: "Working Directory"))
        grid.setAccessibilityLabel(String(localized: "Terminal Size"))

        host.isHidden = true
        host.setContentHuggingPriority(.defaultLow, for: .horizontal)
        host.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [host, path, back, forward, history, activityIcon, process, grid])
        row.alignment = .centerY
        row.spacing = 5
        row.setCustomSpacing(1, after: back)
        row.setCustomSpacing(1, after: forward)
        row.setCustomSpacing(10, after: history)
        row.setCustomSpacing(16, after: process)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        configureTransferRows()
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: bottomAnchor, constant: -Self.height / 2),
            process.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.27)
        ])
        updateColors()
    }

    private func configureTransferRows() {
        transferTitle.font = .systemFont(ofSize: 11, weight: .semibold)
        transferAmount.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        for field in [transferTitle, source, destination] {
            field.lineBreakMode = .byTruncatingMiddle
            field.maximumNumberOfLines = 1
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        for field in [source, destination] { field.font = .systemFont(ofSize: 11) }
        let titleRow = NSStackView(views: [transferTitle, transferAmount])
        titleRow.distribution = .fill
        titleRow.spacing = 8
        transferTitle.setContentHuggingPriority(.defaultLow, for: .horizontal)
        progress.style = .bar
        progress.controlSize = .small
        progress.minValue = 0
        progress.maxValue = 1
        transferRows.orientation = .vertical
        transferRows.alignment = .leading
        transferRows.spacing = 2
        for child in [titleRow, source, destination, progress] as [NSView] {
            transferRows.addArrangedSubview(child)
            child.widthAnchor.constraint(equalTo: transferRows.widthAnchor).isActive = true
        }
        transferRows.translatesAutoresizingMaskIntoConstraints = false
        transferRows.isHidden = true
        addSubview(transferRows)
        NSLayoutConstraint.activate([
            transferRows.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            transferRows.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            transferRows.topAnchor.constraint(equalTo: topAnchor, constant: 6)
        ])
    }

    func showTransfer(_ status: SFTPTransferStatus?) {
        guard let status else {
            progress.stopAnimation(nil)
            transferRows.isHidden = true
            return
        }
        transferRows.isHidden = false
        let direction = status.direction == .upload ? String(localized: "Uploading") : String(localized: "Downloading")
        let state: String
        switch status.phase {
        case .transferring: state = direction
        case .completed: state = String(localized: "Completed")
        case .failed: state = String(localized: "Failed")
        }
        transferTitle.stringValue = state + " · " + status.name
        transferTitle.toolTip = transferTitle.stringValue
        source.stringValue = String(localized: "From") + "  " + status.source
        destination.stringValue = String(localized: "To") + "  " + status.destination
        source.toolTip = source.stringValue
        destination.toolTip = destination.stringValue

        let total = status.total
        let completed = status.phase == .completed
        let unknown = total == nil || status.bytes > (total ?? 0)
        let fraction = completed ? 1 : min(0.99, Double(status.bytes) / Double(max(total ?? 1, 1)))
        progress.isIndeterminate = unknown && status.phase == .transferring
        if progress.isIndeterminate { progress.startAnimation(nil) }
        else {
            progress.stopAnimation(nil)
            progress.doubleValue = unknown && !completed ? 0 : fraction
        }
        func size(_ bytes: UInt64) -> String {
            ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
        }
        var amount = size(status.bytes)
        if let total, !unknown { amount += " / " + size(total) }
        if !unknown || completed { amount += " · " + fraction.formatted(.percent.precision(.fractionLength(0))) }
        transferAmount.stringValue = amount
        progress.setAccessibilityLabel(transferTitle.stringValue)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func showLocationLabel(_ location: String) {
        for view in [path, back, forward, history] as [NSView] { view.isHidden = true }
        host.stringValue = location
        host.toolTip = location
        host.isHidden = false
    }

    func update(directory: URL, activity: Activity, columns: Int, rows: Int) {
        if !path.isHidden, path.url?.path != directory.path {
            path.url = directory
            path.toolTip = directory.path
        }
        if lastActivity != activity {
            lastActivity = activity
            process.stringValue = activity.title
            process.toolTip = activity.title
            activityIcon.image = NSImage(systemSymbolName: activity.symbol, accessibilityDescription: nil)
        }
        let size = "\(columns)×\(rows)"
        if grid.stringValue != size { grid.stringValue = size }
    }

    private func configure(_ button: NSButton, symbol: String, label: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        button.symbolConfiguration = .init(pointSize: 11, weight: .medium)
        button.isBordered = false
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.target = self
        button.action = action
        button.widthAnchor.constraint(equalToConstant: 21).isActive = true
        button.heightAnchor.constraint(equalToConstant: 22).isActive = true
    }

    func updateNavigation(backAvailable: Bool, forwardAvailable: Bool, canNavigate: Bool) {
        back.isEnabled = backAvailable && canNavigate
        forward.isEnabled = forwardAvailable && canNavigate
        history.isEnabled = canNavigate
    }

    @objc private func goBack() { controller?.navigateHistory(offset: -1) }
    @objc private func goForward() { controller?.navigateHistory(offset: 1) }
    @objc private func showHistory() {
        controller?.historyMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: history.bounds.maxY), in: history)
    }

    @objc private func clickPath(_ sender: NSPathControl) {
        guard let url = sender.clickedPathItem?.url, let controller else { return }
        if url.path == sender.url?.path {
            controller.chooseDirectory(nil)
        } else {
            controller.changeDirectory(to: url)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let url = path.url else { return nil }
        return controller?.directoryMenu(for: url)
    }

    func apply(_ preferences: AppearancePreferences) {
        self.preferences = preferences
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let colors = preferences.colors(dark: dark)
        surface = colors.background.blended(withFraction: 0.045, of: colors.foreground) ?? colors.background
        rule = colors.foreground.withAlphaComponent(0.18)
        let ink = colors.foreground.withAlphaComponent(0.82)
        for label in [host, process, grid, transferTitle, transferAmount, source, destination] { label.textColor = ink }
        path.appearance = colors.background.matchingAppearance
        for button in [back, forward, history] { button.contentTintColor = ink }
        activityIcon.contentTintColor = ink
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        surface.setFill()
        dirtyRect.fill()
        (highlightsPane ? NSColor.controlAccentColor : rule).setFill()
        let pixel = 1 / (window?.backingScaleFactor ?? 1)
        let thickness = highlightsPane ? 2 : pixel
        NSRect(x: 0, y: bounds.maxY - thickness, width: bounds.width, height: thickness).fill()
    }
}

private final class DirectoryPathControl: NSPathControl {
    weak var controller: TerminalPaneController?

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let part = (cell as? NSPathCell)?.pathComponentCell(at: point, withFrame: bounds, in: self)
        guard let directory = part?.url ?? url else { return nil }
        return controller?.directoryMenu(for: directory)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }
}
