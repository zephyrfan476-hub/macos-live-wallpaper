import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Drag & Drop Container View

private final class DropContainerView: NSVisualEffectView {
    var onDropFile: ((URL) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        extractSupportedURL(from: sender) != nil ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = extractSupportedURL(from: sender) else { return false }
        onDropFile?(url)
        return true
    }

    private func extractSupportedURL(from info: NSDraggingInfo) -> URL? {
        guard let items = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true,
        ]) as? [URL] else { return nil }
        let supportedExts: Set<String> = ["mov", "mp4", "m4v", "webp", "gif"]
        return items.first { supportedExts.contains($0.pathExtension.lowercased()) }
    }
}

// MARK: - Aspect-Ratio Preview Stage View

private final class PreviewStageView: NSView {
    private let bezelView = NSView()
    private let placeholderLayer = CALayer()
    private let playerLayer = AVPlayerLayer()
    private let statusBadge = NSVisualEffectView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let emptyLabel = NSTextField(labelWithString: "点击下方壁纸预览，或将视频 / 动态 WebP 拖到此处")

    var screenAspectRatio: CGFloat = 16.0 / 10.0 {
        didSet { needsLayout = true }
    }

    var videoGravity: AVLayerVideoGravity = .resizeAspectFill {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.videoGravity = videoGravity
            placeholderLayer.contentsGravity = Self.contentsGravity(for: videoGravity)
            CATransaction.commit()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    private static func contentsGravity(for gravity: AVLayerVideoGravity) -> CALayerContentsGravity {
        switch gravity {
        case .resizeAspect: return .resizeAspect
        case .resize: return .resize
        default: return .resizeAspectFill
        }
    }

    private func setupUI() {
        wantsLayer = true

        bezelView.wantsLayer = true
        bezelView.layer?.backgroundColor = NSColor(white: 0.06, alpha: 1).cgColor
        bezelView.layer?.cornerRadius = 12
        bezelView.layer?.masksToBounds = true
        bezelView.layer?.borderWidth = 1
        bezelView.layer?.borderColor = NSColor(white: 1, alpha: 0.14).cgColor
        addSubview(bezelView)

        placeholderLayer.contentsGravity = Self.contentsGravity(for: videoGravity)
        placeholderLayer.masksToBounds = true
        placeholderLayer.isHidden = true
        bezelView.layer?.addSublayer(placeholderLayer)

        playerLayer.videoGravity = videoGravity
        playerLayer.isHidden = true
        bezelView.layer?.addSublayer(playerLayer)

        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.font = .systemFont(ofSize: 13)
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        bezelView.addSubview(emptyLabel)

        statusBadge.material = .hudWindow
        statusBadge.blendingMode = .withinWindow
        statusBadge.state = .active
        statusBadge.wantsLayer = true
        statusBadge.layer?.cornerRadius = 14
        statusBadge.layer?.masksToBounds = true
        statusBadge.isHidden = true
        statusBadge.translatesAutoresizingMaskIntoConstraints = false

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 12, weight: .medium)
        statusLabel.textColor = .labelColor
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        statusBadge.addSubview(spinner)
        statusBadge.addSubview(statusLabel)
        bezelView.addSubview(statusBadge)

        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: bezelView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: bezelView.centerYAnchor),

            statusBadge.centerXAnchor.constraint(equalTo: bezelView.centerXAnchor),
            statusBadge.bottomAnchor.constraint(equalTo: bezelView.bottomAnchor, constant: -14),
            statusBadge.heightAnchor.constraint(equalToConstant: 28),

            spinner.leadingAnchor.constraint(equalTo: statusBadge.leadingAnchor, constant: 10),
            spinner.centerYAnchor.constraint(equalTo: statusBadge.centerYAnchor),

            statusLabel.leadingAnchor.constraint(equalTo: spinner.trailingAnchor, constant: 6),
            statusLabel.trailingAnchor.constraint(equalTo: statusBadge.trailingAnchor, constant: -12),
            statusLabel.centerYAnchor.constraint(equalTo: statusBadge.centerYAnchor),
        ])
    }

    override func layout() {
        super.layout()
        let maxW = max(120, bounds.width)
        let maxH = max(80, bounds.height)
        let ratio = max(0.5, min(3.5, screenAspectRatio))

        var w = maxW
        var h = w / ratio
        if h > maxH {
            h = maxH
            w = h * ratio
        }
        bezelView.frame = NSRect(
            x: ((bounds.width - w) / 2).rounded(),
            y: ((bounds.height - h) / 2).rounded(),
            width: w.rounded(),
            height: h.rounded()
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeholderLayer.frame = bezelView.bounds
        playerLayer.frame = bezelView.bounds
        CATransaction.commit()
    }

    func attachPlayer(_ player: AVPlayer?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.player = player
        playerLayer.isHidden = (player == nil)
        if player != nil {
            placeholderLayer.isHidden = true
            emptyLabel.isHidden = true
        }
        CATransaction.commit()
    }

    func showStaticPlaceholder(_ cgImage: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeholderLayer.contents = cgImage
        placeholderLayer.isHidden = (cgImage == nil)
        playerLayer.isHidden = true
        emptyLabel.isHidden = (cgImage != nil)
        CATransaction.commit()
    }

    func showEmpty(_ message: String) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.player = nil
        playerLayer.isHidden = true
        placeholderLayer.contents = nil
        placeholderLayer.isHidden = true
        CATransaction.commit()
        emptyLabel.stringValue = message
        emptyLabel.isHidden = false
        setLoading(nil)
    }

    func setLoading(_ text: String?) {
        if let text {
            statusLabel.stringValue = text
            statusBadge.isHidden = false
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
            statusBadge.isHidden = true
        }
    }
}

// MARK: - Thumbnail Card View

private final class ThumbnailCardView: NSView {
    let fileURL: URL
    private let thumbContainer = NSView()
    private let thumbLayer = CALayer()
    private let titleLabel = NSTextField(labelWithString: "")
    private let extBadge = NSTextField(labelWithString: "")
    private let activeDot = NSView()

    var isSelected = false { didSet { updateAppearance() } }
    var isActiveDesktop = false { didSet { updateAppearance() } }
    var onSelect: ((URL) -> Void)?
    var onApply: ((URL) -> Void)?

    init(fileURL: URL) {
        self.fileURL = fileURL
        super.init(frame: NSRect(x: 0, y: 0, width: 132, height: 96))
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        toolTip = fileURL.lastPathComponent

        thumbContainer.wantsLayer = true
        thumbContainer.layer?.backgroundColor = NSColor(white: 0.12, alpha: 1).cgColor
        thumbContainer.layer?.cornerRadius = 6
        thumbContainer.layer?.masksToBounds = true
        thumbContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(thumbContainer)

        thumbLayer.contentsGravity = .resizeAspectFill
        thumbLayer.masksToBounds = true
        thumbContainer.layer?.addSublayer(thumbLayer)

        extBadge.stringValue = fileURL.pathExtension.uppercased()
        extBadge.font = .systemFont(ofSize: 9, weight: .semibold)
        extBadge.textColor = .white
        extBadge.wantsLayer = true
        extBadge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        extBadge.layer?.cornerRadius = 4
        extBadge.layer?.masksToBounds = true
        extBadge.alignment = .center
        extBadge.translatesAutoresizingMaskIntoConstraints = false
        thumbContainer.addSubview(extBadge)

        activeDot.wantsLayer = true
        activeDot.layer?.backgroundColor = NSColor.systemGreen.cgColor
        activeDot.layer?.cornerRadius = 4
        activeDot.layer?.borderWidth = 1
        activeDot.layer?.borderColor = NSColor.black.withAlphaComponent(0.5).cgColor
        activeDot.isHidden = true
        activeDot.translatesAutoresizingMaskIntoConstraints = false
        thumbContainer.addSubview(activeDot)

        titleLabel.stringValue = fileURL.deletingPathExtension().lastPathComponent
        titleLabel.font = .systemFont(ofSize: 11)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 132),
            heightAnchor.constraint(equalToConstant: 96),

            thumbContainer.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            thumbContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            thumbContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            thumbContainer.heightAnchor.constraint(equalToConstant: 70),

            extBadge.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor, constant: -4),
            extBadge.bottomAnchor.constraint(equalTo: thumbContainer.bottomAnchor, constant: -4),
            extBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 30),
            extBadge.heightAnchor.constraint(equalToConstant: 14),

            activeDot.topAnchor.constraint(equalTo: thumbContainer.topAnchor, constant: 5),
            activeDot.leadingAnchor.constraint(equalTo: thumbContainer.leadingAnchor, constant: 5),
            activeDot.widthAnchor.constraint(equalToConstant: 8),
            activeDot.heightAnchor.constraint(equalToConstant: 8),

            titleLabel.topAnchor.constraint(equalTo: thumbContainer.bottomAnchor, constant: 3),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
        ])

        updateAppearance()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumbLayer.frame = thumbContainer.bounds
        CATransaction.commit()
    }

    func setThumbnail(_ cgImage: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumbLayer.contents = cgImage
        CATransaction.commit()
    }

    private func updateAppearance() {
        activeDot.isHidden = !isActiveDesktop
        if isSelected {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
            layer?.borderWidth = 1.5
            layer?.borderColor = NSColor.controlAccentColor.cgColor
        } else {
            layer?.backgroundColor = NSColor(white: 1, alpha: 0.04).cgColor
            layer?.borderWidth = 1
            layer?.borderColor = NSColor(white: 1, alpha: 0.07).cgColor
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 {
            onApply?(fileURL)
        } else {
            onSelect?(fileURL)
        }
    }
}

// MARK: - Key-Handling Floating Window

private final class PreviewPanelWindow: NSWindow {
    var onKeyEvent: ((NSEvent) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if onKeyEvent?(event) == true { return }
        super.keyDown(with: event)
    }
}

// MARK: - Preview Window Controller

final class WallpaperPreviewController: NSWindowController, NSWindowDelegate {
    var onApplyWallpaper: ((URL, AVLayerVideoGravity) -> Void)?
    var onClose: (() -> Void)?

    private let previewPlayer = AVQueuePlayer()
    private var previewLooper: AVPlayerLooper?
    private var previewPaused = false
    private var previewToken = 0
    private var scanToken = 0

    private var activeDesktopURL: URL?
    private var activePlayableURL: URL?
    private var activeDesktopGravity: AVLayerVideoGravity
    private var playbackRate: Float

    private var currentFolderURL: URL?
    private var folderFiles: [URL] = []
    private var selectedURL: URL?
    private var previewGravity: AVLayerVideoGravity

    private let stageView = PreviewStageView()
    private let fileNameLabel = NSTextField(labelWithString: "未选择壁纸")
    private let metaLabel = NSTextField(labelWithString: "")
    private let fillSegment = NSSegmentedControl(labels: ["铺满", "完整", "拉伸"], trackingMode: .selectOne, target: nil, action: nil)
    private let playPauseButton = NSButton()
    private let applyButton = NSButton(title: "应用到桌面", target: nil, action: nil)

    private let folderLabel = NSTextField(labelWithString: "壁纸目录")
    private let stripScrollView = NSScrollView()
    private let stripStack = NSStackView()
    private var cardViews: [ThumbnailCardView] = []
    private var metadataTask: Task<Void, Never>?

    init(
        activeURL: URL?,
        activePlayableURL: URL?,
        fillMode: AVLayerVideoGravity,
        playbackRate: Float
    ) {
        self.activeDesktopURL = activeURL
        self.activePlayableURL = activePlayableURL
        self.activeDesktopGravity = fillMode
        self.previewGravity = fillMode
        self.playbackRate = playbackRate

        let win = PreviewPanelWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 520),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "壁纸预览"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.appearance = NSAppearance(named: .darkAqua)
        win.minSize = NSSize(width: 560, height: 440)
        win.isReleasedWhenClosed = false
        win.isMovableByWindowBackground = true

        super.init(window: win)
        win.delegate = self
        win.onKeyEvent = { [weak self] event in
            self?.handleKeyDown(event) ?? false
        }

        configurePreviewPlayer()
        setupContent(in: win)
        win.center()

        if let activeURL {
            loadFolder(activeURL.deletingLastPathComponent(), selecting: activeURL)
        } else if let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first {
            loadFolder(pictures, selecting: nil)
        } else {
            stageView.showEmpty("点击下方「选择文件」或拖入视频 / 动态 WebP 预览")
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateDesktopState(activeURL: URL?, activePlayableURL: URL?, fillMode: AVLayerVideoGravity, playbackRate: Float) {
        self.activeDesktopURL = activeURL
        self.activePlayableURL = activePlayableURL
        self.activeDesktopGravity = fillMode
        self.playbackRate = playbackRate
        previewPlayer.defaultRate = playbackRate
        if !previewPaused && previewLooper != nil {
            previewPlayer.rate = playbackRate
        }
        updateCardHighlights()
        updateApplyButton()
    }

    func windowWillClose(_ notification: Notification) {
        tearDownPreviewPlayback()
        metadataTask?.cancel()
        cardViews.removeAll()
        onClose?()
    }

    // MARK: - Setup

    private func configurePreviewPlayer() {
        previewPlayer.isMuted = true
        previewPlayer.volume = 0
        previewPlayer.actionAtItemEnd = .none
        previewPlayer.automaticallyWaitsToMinimizeStalling = false
        previewPlayer.preventsDisplaySleepDuringVideoPlayback = false
        previewPlayer.defaultRate = playbackRate
    }

    private func setupContent(in win: NSWindow) {
        let root = DropContainerView(frame: win.contentView?.bounds ?? .zero)
        root.material = .underWindowBackground
        root.blendingMode = .behindWindow
        root.state = .active
        root.autoresizingMask = [.width, .height]
        root.onDropFile = { [weak self] url in
            self?.loadFolder(url.deletingLastPathComponent(), selecting: url)
        }
        win.contentView = root

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            stageView.screenAspectRatio = screen.frame.width / max(1, screen.frame.height)
        }
        stageView.videoGravity = previewGravity
        stageView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stageView)

        let infoStack = NSStackView()
        infoStack.orientation = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = 2
        infoStack.translatesAutoresizingMaskIntoConstraints = false

        fileNameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        fileNameLabel.textColor = .labelColor
        fileNameLabel.lineBreakMode = .byTruncatingMiddle
        fileNameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        metaLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        infoStack.addArrangedSubview(fileNameLabel)
        infoStack.addArrangedSubview(metaLabel)

        fillSegment.segmentStyle = .rounded
        fillSegment.controlSize = .small
        fillSegment.target = self
        fillSegment.action = #selector(fillSegmentChanged)
        syncFillSegment()

        playPauseButton.bezelStyle = .rounded
        playPauseButton.controlSize = .small
        playPauseButton.image = NSImage(systemSymbolName: "pause.fill", accessibilityDescription: "暂停")
        playPauseButton.target = self
        playPauseButton.action = #selector(togglePreviewPlayPause)
        playPauseButton.toolTip = "暂停 / 播放预览（空格）"

        applyButton.bezelStyle = .rounded
        applyButton.controlSize = .regular
        applyButton.keyEquivalent = "\r"
        applyButton.target = self
        applyButton.action = #selector(applyCurrentPreview)

        let controlRow = NSStackView(views: [infoStack, fillSegment, playPauseButton, applyButton])
        controlRow.orientation = .horizontal
        controlRow.alignment = .centerY
        controlRow.spacing = 10
        controlRow.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(controlRow)

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(divider)

        folderLabel.font = .systemFont(ofSize: 11, weight: .medium)
        folderLabel.textColor = .secondaryLabelColor
        folderLabel.lineBreakMode = .byTruncatingTail

        let chooseFolderBtn = NSButton(title: "切换文件夹", target: self, action: #selector(chooseFolder))
        chooseFolderBtn.bezelStyle = .rounded
        chooseFolderBtn.controlSize = .small

        let chooseFileBtn = NSButton(title: "选择文件", target: self, action: #selector(chooseSingleFile))
        chooseFileBtn.bezelStyle = .rounded
        chooseFileBtn.controlSize = .small

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let folderRow = NSStackView(views: [folderLabel, spacer, chooseFolderBtn, chooseFileBtn])
        folderRow.orientation = .horizontal
        folderRow.alignment = .centerY
        folderRow.spacing = 8
        folderRow.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(folderRow)

        stripStack.orientation = .horizontal
        stripStack.alignment = .centerY
        stripStack.spacing = 10
        stripStack.edgeInsets = NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)
        stripStack.translatesAutoresizingMaskIntoConstraints = false

        let clipView = NSClipView()
        clipView.drawsBackground = false
        let docView = NSView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(stripStack)
        stripScrollView.contentView = clipView
        stripScrollView.documentView = docView
        stripScrollView.drawsBackground = false
        stripScrollView.hasHorizontalScroller = true
        stripScrollView.hasVerticalScroller = false
        stripScrollView.autohidesScrollers = true
        stripScrollView.borderType = .noBorder
        stripScrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stripScrollView)

        NSLayoutConstraint.activate([
            stageView.topAnchor.constraint(equalTo: root.topAnchor, constant: 34),
            stageView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            stageView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            stageView.bottomAnchor.constraint(equalTo: controlRow.topAnchor, constant: -14),

            controlRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            controlRow.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            controlRow.bottomAnchor.constraint(equalTo: divider.topAnchor, constant: -12),
            controlRow.heightAnchor.constraint(equalToConstant: 36),

            divider.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            divider.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            divider.bottomAnchor.constraint(equalTo: folderRow.topAnchor, constant: -10),

            folderRow.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            folderRow.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            folderRow.bottomAnchor.constraint(equalTo: stripScrollView.topAnchor, constant: -6),

            stripScrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            stripScrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            stripScrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            stripScrollView.heightAnchor.constraint(equalToConstant: 108),

            stripStack.topAnchor.constraint(equalTo: docView.topAnchor),
            stripStack.bottomAnchor.constraint(equalTo: docView.bottomAnchor),
            stripStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            stripStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            docView.heightAnchor.constraint(equalTo: stripScrollView.heightAnchor),
        ])
    }

    // MARK: - Folder Scanning & Thumbnails

    private func loadFolder(_ folderURL: URL, selecting targetURL: URL?) {
        currentFolderURL = folderURL
        scanToken += 1
        let token = scanToken
        folderLabel.stringValue = "扫描目录：\(folderURL.lastPathComponent)…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let files = Self.scanSupportedFiles(in: folderURL, ensuring: targetURL)
            DispatchQueue.main.async {
                guard let self, self.scanToken == token else { return }
                self.folderFiles = files
                self.folderLabel.stringValue = "\(folderURL.lastPathComponent)（\(files.count) 项动态壁纸）"
                self.rebuildStrip()

                let nextSelection = targetURL ?? files.first
                if let nextSelection {
                    self.previewFile(at: nextSelection)
                } else {
                    self.selectedURL = nil
                    self.fileNameLabel.stringValue = "该目录暂无动态壁纸"
                    self.metaLabel.stringValue = "支持 .mov / .mp4 / .m4v 及动态 .webp / .gif"
                    self.stageView.showEmpty("当前目录暂无可用动态壁纸，可切换目录或拖入文件")
                    self.updateApplyButton()
                }
            }
        }
    }

    private static func scanSupportedFiles(in folderURL: URL, ensuring targetURL: URL?) -> [URL] {
        let fm = FileManager.default
        let videoExts: Set<String> = ["mov", "mp4", "m4v"]
        let animExts: Set<String> = ["webp", "gif"]
        var results: [URL] = []

        if let items = try? fm.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for url in items {
                let ext = url.pathExtension.lowercased()
                if videoExts.contains(ext) {
                    results.append(url)
                } else if animExts.contains(ext) {
                    if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                       CGImageSourceGetCount(src) > 1 {
                        results.append(url)
                    }
                }
            }
        }

        if let targetURL,
           !results.contains(where: { $0.standardizedFileURL == targetURL.standardizedFileURL }) {
            results.insert(targetURL, at: 0)
        }

        return results.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private func readableURL(for url: URL) -> URL {
        if url.standardizedFileURL == activeDesktopURL?.standardizedFileURL,
           let staged = activePlayableURL,
           FileManager.default.isReadableFile(atPath: staged.path) {
            return staged
        }
        return url
    }

    private func rebuildStrip() {
        for view in stripStack.arrangedSubviews {
            stripStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        cardViews.removeAll()

        for url in folderFiles {
            let card = ThumbnailCardView(fileURL: url)
            card.onSelect = { [weak self] picked in
                self?.previewFile(at: picked)
            }
            card.onApply = { [weak self] picked in
                guard let self else { return }
                self.previewFile(at: picked)
                self.onApplyWallpaper?(picked, self.previewGravity)
            }
            stripStack.addArrangedSubview(card)
            cardViews.append(card)
            loadThumbnailAsync(for: readableURL(for: url), into: card)
        }
        updateCardHighlights()
    }

    private func loadThumbnailAsync(for url: URL, into card: ThumbnailCardView) {
        let ext = url.pathExtension.lowercased()
        if ext == "webp" || ext == "gif" {
            DispatchQueue.global(qos: .utility).async { [weak card] in
                guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 260,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                ]
                guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return }
                DispatchQueue.main.async {
                    card?.setThumbnail(cg)
                }
            }
        } else {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 260, height: 180)
            gen.generateCGImageAsynchronously(for: .zero) { [weak card] cg, _, _ in
                guard let cg else { return }
                DispatchQueue.main.async {
                    card?.setThumbnail(cg)
                }
            }
        }
    }

    // MARK: - Live Preview Playback

    private func previewFile(at url: URL) {
        selectedURL = url
        previewToken += 1
        let token = previewToken
        previewPaused = false

        let playSource = readableURL(for: url)
        fileNameLabel.stringValue = url.lastPathComponent
        fileNameLabel.toolTip = url.path
        metaLabel.stringValue = "读取信息…"
        updateCardHighlights()
        updateApplyButton()
        updatePlayPauseButton()
        loadMetadata(for: playSource, token: token)

        let ext = playSource.pathExtension.lowercased()
        if ext == "webp" || ext == "gif" {
            let cachedMov = WallpaperMediaHelper.cachedVideoURL(for: playSource)
            if FileManager.default.fileExists(atPath: cachedMov.path) {
                startPreviewVideo(at: cachedMov)
                return
            }

            tearDownPreviewPlayback()
            if let src = CGImageSourceCreateWithURL(playSource as CFURL, nil),
               let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                stageView.showStaticPlaceholder(cg)
            }
            stageView.setLoading("正在生成动态预览…")

            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                do {
                    try AnimatedImageConverter.convertToMOV(inputURL: playSource, outputURL: cachedMov)
                    WallpaperMediaHelper.pruneCache(excluding: cachedMov)
                    DispatchQueue.main.async {
                        guard let self, self.previewToken == token else { return }
                        self.stageView.setLoading(nil)
                        self.startPreviewVideo(at: cachedMov)
                    }
                } catch {
                    DispatchQueue.main.async {
                        guard let self, self.previewToken == token else { return }
                        self.stageView.setLoading(nil)
                        self.metaLabel.stringValue = error.localizedDescription
                    }
                }
            }
        } else {
            stageView.setLoading(nil)
            startPreviewVideo(at: playSource)
        }
    }

    private func startPreviewVideo(at videoURL: URL) {
        tearDownPreviewPlayback()
        let item = AVPlayerItem(asset: AVURLAsset(url: videoURL))
        previewLooper = AVPlayerLooper(player: previewPlayer, templateItem: item)
        stageView.attachPlayer(previewPlayer)

        previewPlayer.defaultRate = playbackRate
        if !previewPaused {
            previewPlayer.play()
            previewPlayer.rate = playbackRate
        }
        updatePlayPauseButton()
    }

    private func tearDownPreviewPlayback() {
        previewPlayer.pause()
        previewLooper?.disableLooping()
        previewLooper = nil
        previewPlayer.removeAllItems()
        stageView.attachPlayer(nil)
    }

    private func loadMetadata(for url: URL, token: Int) {
        metadataTask?.cancel()
        let sizeBytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        let sizeStr = ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
        let ext = url.pathExtension.lowercased()

        if ext == "webp" || ext == "gif" {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return }
                let count = CGImageSourceGetCount(src)
                let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
                let w = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
                let h = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
                var dur = 0.0
                for i in 0..<count {
                    let p = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any]
                    let dict = (p?[kCGImagePropertyWebPDictionary] as? [CFString: Any])
                        ?? (p?[kCGImagePropertyGIFDictionary] as? [CFString: Any])
                    let d = (dict?[kCGImagePropertyWebPUnclampedDelayTime] as? Double)
                        ?? (dict?[kCGImagePropertyWebPDelayTime] as? Double)
                        ?? (dict?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                        ?? (dict?[kCGImagePropertyGIFDelayTime] as? Double)
                        ?? (1.0 / 15.0)
                    dur += max(0.01, d)
                }
                let fps = dur > 0 ? Double(count) / dur : 0
                let text = String(format: "%d × %d · %.0f fps · %.1fs · %@", w, h, fps, dur, sizeStr)
                DispatchQueue.main.async {
                    guard let self, self.previewToken == token else { return }
                    self.metaLabel.stringValue = text
                }
            }
            return
        }

        metadataTask = Task { [weak self] in
            let asset = AVURLAsset(url: url)
            do {
                let duration = try await asset.load(.duration)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                var summary = sizeStr
                if let track = tracks.first {
                    let (natSize, transform, fps) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
                    let rect = CGRect(origin: .zero, size: natSize).applying(transform)
                    let w = Int(abs(rect.width).rounded())
                    let h = Int(abs(rect.height).rounded())
                    let sec = CMTimeGetSeconds(duration)
                    summary = String(format: "%d × %d · %.0f fps · %.1fs · %@", w, h, fps, sec.isFinite ? sec : 0, sizeStr)
                }
                await MainActor.run {
                    guard let self, self.previewToken == token else { return }
                    self.metaLabel.stringValue = summary
                }
            } catch {
                await MainActor.run {
                    guard let self, self.previewToken == token else { return }
                    self.metaLabel.stringValue = sizeStr
                }
            }
        }
    }

    // MARK: - UI Sync & Actions

    private func syncFillSegment() {
        switch previewGravity {
        case .resizeAspect: fillSegment.selectedSegment = 1
        case .resize: fillSegment.selectedSegment = 2
        default: fillSegment.selectedSegment = 0
        }
    }

    private func updateCardHighlights() {
        for card in cardViews {
            card.isSelected = (card.fileURL.standardizedFileURL == selectedURL?.standardizedFileURL)
            card.isActiveDesktop = (card.fileURL.standardizedFileURL == activeDesktopURL?.standardizedFileURL)
        }
    }

    private func updateApplyButton() {
        guard let selectedURL else {
            applyButton.isEnabled = false
            applyButton.title = "应用到桌面"
            return
        }
        let sameFile = selectedURL.standardizedFileURL == activeDesktopURL?.standardizedFileURL
        let sameFill = previewGravity == activeDesktopGravity
        if sameFile && sameFill {
            applyButton.isEnabled = false
            applyButton.title = "当前使用中"
        } else {
            applyButton.isEnabled = true
            applyButton.title = sameFile ? "应用填充模式" : "应用到桌面"
        }
    }

    private func updatePlayPauseButton() {
        let name = previewPaused ? "play.fill" : "pause.fill"
        playPauseButton.image = NSImage(systemSymbolName: name, accessibilityDescription: previewPaused ? "播放" : "暂停")
        playPauseButton.isEnabled = previewLooper != nil
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 53: // Esc
            close()
            return true
        case 49: // Space
            togglePreviewPlayPause()
            return true
        case 123: // Left arrow
            stepSelection(by: -1)
            return true
        case 124: // Right arrow
            stepSelection(by: 1)
            return true
        default:
            return false
        }
    }

    private func stepSelection(by delta: Int) {
        guard !folderFiles.isEmpty else { return }
        let idx = folderFiles.firstIndex { $0.standardizedFileURL == selectedURL?.standardizedFileURL } ?? 0
        let next = max(0, min(folderFiles.count - 1, idx + delta))
        if next != idx {
            previewFile(at: folderFiles[next])
            if next < cardViews.count {
                cardViews[next].scrollToVisible(cardViews[next].bounds)
            }
        }
    }

    @objc private func fillSegmentChanged() {
        switch fillSegment.selectedSegment {
        case 1: previewGravity = .resizeAspect
        case 2: previewGravity = .resize
        default: previewGravity = .resizeAspectFill
        }
        stageView.videoGravity = previewGravity
        updateApplyButton()
    }

    @objc private func togglePreviewPlayPause() {
        guard previewLooper != nil else { return }
        previewPaused.toggle()
        if previewPaused {
            previewPlayer.pause()
        } else {
            previewPlayer.defaultRate = playbackRate
            previewPlayer.play()
            previewPlayer.rate = playbackRate
        }
        updatePlayPauseButton()
    }

    @objc private func applyCurrentPreview() {
        guard let selectedURL else { return }
        onApplyWallpaper?(selectedURL, previewGravity)
    }

    @objc private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择壁纸文件夹"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if let currentFolderURL { panel.directoryURL = currentFolderURL }

        if panel.runModal() == .OK, let dir = panel.url {
            loadFolder(dir, selecting: nil)
        }
    }

    @objc private func chooseSingleFile() {
        let panel = NSOpenPanel()
        panel.title = "选择动态壁纸文件"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .webP, .gif, .movie]
        if let currentFolderURL { panel.directoryURL = currentFolderURL }

        if panel.runModal() == .OK, let file = panel.url {
            loadFolder(file.deletingLastPathComponent(), selecting: file)
        }
    }
}
