import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

// MARK: - Thumbnail Card (Pure Frame Layout, Zero AutoLayout Overhead)

private final class ThumbnailCardView: NSView {
    let fileURL: URL
    private let thumbLayer = CALayer()
    private let activeDot = CALayer()

    var isSelected = false { didSet { refreshStyle() } }
    var isActiveDesktop = false { didSet { refreshStyle() } }
    var onSelect: ((URL) -> Void)?
    var onApply: ((URL) -> Void)?

    init(fileURL: URL, frame: NSRect) {
        self.fileURL = fileURL
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        toolTip = fileURL.lastPathComponent

        let thumbFrame = NSRect(x: 4, y: 22, width: frame.width - 8, height: frame.height - 26)
        thumbLayer.frame = thumbFrame
        thumbLayer.backgroundColor = NSColor(white: 0.12, alpha: 1).cgColor
        thumbLayer.cornerRadius = 6
        thumbLayer.contentsGravity = .resizeAspectFill
        thumbLayer.masksToBounds = true
        layer?.addSublayer(thumbLayer)

        activeDot.frame = NSRect(x: 9, y: thumbFrame.maxY - 13, width: 8, height: 8)
        activeDot.backgroundColor = NSColor.systemGreen.cgColor
        activeDot.cornerRadius = 4
        activeDot.borderWidth = 1
        activeDot.borderColor = NSColor.black.withAlphaComponent(0.5).cgColor
        layer?.addSublayer(activeDot)

        let ext = NSTextField(labelWithString: fileURL.pathExtension.uppercased())
        ext.frame = NSRect(x: thumbFrame.maxX - 36, y: thumbFrame.minY + 4, width: 32, height: 14)
        ext.font = .systemFont(ofSize: 9, weight: .semibold)
        ext.textColor = .white
        ext.alignment = .center
        ext.wantsLayer = true
        ext.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        ext.layer?.cornerRadius = 4
        ext.layer?.masksToBounds = true
        addSubview(ext)

        let title = NSTextField(labelWithString: fileURL.deletingPathExtension().lastPathComponent)
        title.frame = NSRect(x: 6, y: 4, width: frame.width - 12, height: 15)
        title.font = .systemFont(ofSize: 11)
        title.lineBreakMode = .byTruncatingTail
        title.alignment = .center
        addSubview(title)

        refreshStyle()
    }
    required init?(coder: NSCoder) { fatalError() }

    func setThumbnail(_ cg: CGImage?) {
        MediaSupport.noAnim { thumbLayer.contents = cg }
    }

    private func refreshStyle() {
        MediaSupport.noAnim {
            activeDot.isHidden = !isActiveDesktop
            layer?.backgroundColor = (isSelected ? NSColor.controlAccentColor.withAlphaComponent(0.22) : NSColor(white: 1, alpha: 0.04)).cgColor
            layer?.borderWidth = isSelected ? 1.5 : 1
            layer?.borderColor = (isSelected ? NSColor.controlAccentColor : NSColor(white: 1, alpha: 0.07)).cgColor
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 { onApply?(fileURL) } else { onSelect?(fileURL) }
    }
}

// MARK: - Root Preview View (Drop Target + Frame Layout + Stage)

private final class PreviewRootView: NSVisualEffectView {
    let bezel = NSView()
    let placeholderLayer = CALayer()
    let playerLayer = AVPlayerLayer()
    let emptyLabel = NSTextField(labelWithString: "点击下方壁纸预览，或将视频 / 动态 WebP 拖到此处")
    let statusBadge = NSVisualEffectView()
    let statusSpinner = NSProgressIndicator()
    let statusLabel = NSTextField(labelWithString: "")

    let fileNameLabel = NSTextField(labelWithString: "未选择壁纸")
    let metaLabel = NSTextField(labelWithString: "")
    let fillSegment = NSSegmentedControl(labels: ["铺满", "完整", "拉伸"], trackingMode: .selectOne, target: nil, action: nil)
    let playPauseBtn = NSButton()
    let applyBtn = NSButton(title: "应用到桌面", target: nil, action: nil)

    let divider = NSBox()
    let folderLabel = NSTextField(labelWithString: "壁纸目录")
    let folderBtn = NSButton(title: "切换文件夹", target: nil, action: nil)
    let fileBtn = NSButton(title: "选择文件", target: nil, action: nil)
    let stripScroll = NSScrollView()
    let stripDoc = NSView()

    var aspectRatio: CGFloat = 16.0 / 10.0 { didSet { needsLayout = true } }
    var onDropFile: ((URL) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .underWindowBackground
        blendingMode = .behindWindow
        state = .active
        autoresizingMask = [.width, .height]
        registerForDraggedTypes([.fileURL])

        bezel.wantsLayer = true
        bezel.layer?.backgroundColor = NSColor(white: 0.06, alpha: 1).cgColor
        bezel.layer?.cornerRadius = 12
        bezel.layer?.masksToBounds = true
        bezel.layer?.borderWidth = 1
        bezel.layer?.borderColor = NSColor(white: 1, alpha: 0.14).cgColor
        addSubview(bezel)

        placeholderLayer.contentsGravity = .resizeAspectFill
        placeholderLayer.masksToBounds = true
        placeholderLayer.isHidden = true
        bezel.layer?.addSublayer(placeholderLayer)

        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.isHidden = true
        bezel.layer?.addSublayer(playerLayer)

        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.font = .systemFont(ofSize: 13)
        emptyLabel.alignment = .center
        bezel.addSubview(emptyLabel)

        statusBadge.material = .hudWindow
        statusBadge.blendingMode = .withinWindow
        statusBadge.state = .active
        statusBadge.wantsLayer = true
        statusBadge.layer?.cornerRadius = 14
        statusBadge.layer?.masksToBounds = true
        statusBadge.isHidden = true
        statusSpinner.style = .spinning
        statusSpinner.controlSize = .small
        statusLabel.font = .systemFont(ofSize: 12, weight: .medium)
        statusBadge.addSubview(statusSpinner)
        statusBadge.addSubview(statusLabel)
        bezel.addSubview(statusBadge)

        fileNameLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        fileNameLabel.lineBreakMode = .byTruncatingMiddle
        metaLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.lineBreakMode = .byTruncatingTail

        fillSegment.segmentStyle = .rounded
        fillSegment.controlSize = .small
        playPauseBtn.bezelStyle = .rounded
        playPauseBtn.controlSize = .small
        playPauseBtn.toolTip = "暂停 / 播放预览（空格）"
        applyBtn.bezelStyle = .rounded
        applyBtn.keyEquivalent = "\r"

        divider.boxType = .separator
        folderLabel.font = .systemFont(ofSize: 11, weight: .medium)
        folderLabel.textColor = .secondaryLabelColor
        folderLabel.lineBreakMode = .byTruncatingTail
        folderBtn.bezelStyle = .rounded
        folderBtn.controlSize = .small
        fileBtn.bezelStyle = .rounded
        fileBtn.controlSize = .small

        let clip = NSClipView()
        clip.drawsBackground = false
        stripScroll.contentView = clip
        stripScroll.documentView = stripDoc
        stripScroll.drawsBackground = false
        stripScroll.hasHorizontalScroller = true
        stripScroll.hasVerticalScroller = false
        stripScroll.autohidesScrollers = true
        stripScroll.borderType = .noBorder

        for v: NSView in [fileNameLabel, metaLabel, fillSegment, playPauseBtn, applyBtn, divider, folderLabel, folderBtn, fileBtn, stripScroll] {
            addSubview(v)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height, pad: CGFloat = 20

        // Bottom strip
        stripScroll.frame = NSRect(x: 16, y: 14, width: w - 32, height: 108)
        let folderY: CGFloat = 128
        fileBtn.frame = NSRect(x: w - pad - 68, y: folderY, width: 68, height: 22)
        folderBtn.frame = NSRect(x: fileBtn.frame.minX - 86, y: folderY, width: 78, height: 22)
        folderLabel.frame = NSRect(x: pad, y: folderY + 3, width: max(60, folderBtn.frame.minX - pad - 10), height: 16)

        divider.frame = NSRect(x: 16, y: 158, width: w - 32, height: 1)

        // Controls row
        let ctrlY: CGFloat = 170
        applyBtn.sizeToFit()
        let applyW = max(92, applyBtn.frame.width + 8)
        applyBtn.frame = NSRect(x: w - pad - applyW, y: ctrlY + 4, width: applyW, height: 28)
        playPauseBtn.frame = NSRect(x: applyBtn.frame.minX - 38, y: ctrlY + 6, width: 30, height: 24)
        fillSegment.frame = NSRect(x: playPauseBtn.frame.minX - 134, y: ctrlY + 6, width: 126, height: 24)
        let infoW = max(80, fillSegment.frame.minX - pad - 12)
        fileNameLabel.frame = NSRect(x: pad, y: ctrlY + 18, width: infoW, height: 18)
        metaLabel.frame = NSRect(x: pad, y: ctrlY + 2, width: infoW, height: 15)

        // Screen-aspect bezel stage
        let stageTop = h - 34, stageBottom = ctrlY + 48
        let maxW = max(120, w - pad * 2), maxH = max(80, stageTop - stageBottom)
        let r = max(0.5, min(3.5, aspectRatio))
        var bw = maxW, bh = bw / r
        if bh > maxH { bh = maxH; bw = bh * r }
        bezel.frame = NSRect(x: ((w - bw) / 2).rounded(), y: (stageBottom + (maxH - bh) / 2).rounded(),
                             width: bw.rounded(), height: bh.rounded())

        emptyLabel.frame = NSRect(x: 16, y: (bezel.bounds.height - 20) / 2, width: bezel.bounds.width - 32, height: 20)
        statusLabel.sizeToFit()
        let badgeW = statusLabel.frame.width + 44
        statusBadge.frame = NSRect(x: ((bezel.bounds.width - badgeW) / 2).rounded(), y: 14, width: badgeW, height: 28)
        statusSpinner.frame = NSRect(x: 10, y: 6, width: 16, height: 16)
        statusLabel.frame = NSRect(x: 32, y: 6, width: statusLabel.frame.width + 4, height: 16)

        MediaSupport.noAnim {
            placeholderLayer.frame = bezel.bounds
            playerLayer.frame = bezel.bounds
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedURL(sender) != nil ? .copy : []
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = droppedURL(sender) else { return false }
        onDropFile?(url)
        return true
    }
    private func droppedURL(_ info: NSDraggingInfo) -> URL? {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?
            .first(where: MediaSupport.isSupported)
    }
}

// MARK: - Preview Window Controller

final class WallpaperPreviewController: NSWindowController, NSWindowDelegate {
    var onApplyWallpaper: ((URL, AVLayerVideoGravity) -> Void)?
    var onClose: (() -> Void)?

    private let previewPlayer = AVQueuePlayer()
    private var previewLooper: AVPlayerLooper?
    private var keyMonitor: Any?
    private var previewPaused = false
    private var previewToken = 0
    private var scanToken = 0
    private var metadataTask: Task<Void, Never>?

    private var activeDesktopURL: URL?
    private var activePlayableURL: URL?
    private var activeDesktopGravity: AVLayerVideoGravity
    private var playbackRate: Float

    private var currentFolderURL: URL?
    private var folderFiles: [URL] = []
    private var selectedURL: URL?
    private var previewGravity: AVLayerVideoGravity
    private var cardViews: [ThumbnailCardView] = []
    private let rootView = PreviewRootView(frame: NSRect(x: 0, y: 0, width: 680, height: 520))

    init(activeURL: URL?, activePlayableURL: URL?, fillMode: AVLayerVideoGravity, playbackRate: Float) {
        self.activeDesktopURL = activeURL
        self.activePlayableURL = activePlayableURL
        self.activeDesktopGravity = fillMode
        self.previewGravity = fillMode
        self.playbackRate = playbackRate

        let win = NSWindow(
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
        win.contentView = rootView
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            guard let self, ev.window === self.window, self.handleKey(ev) else { return ev }
            return nil
        }

        MediaSupport.configurePlayer(previewPlayer, rate: playbackRate)
        if let s = NSScreen.main ?? NSScreen.screens.first {
            rootView.aspectRatio = s.frame.width / max(1, s.frame.height)
        }
        applyStageGravity(previewGravity)

        rootView.onDropFile = { [weak self] in self?.loadFolder($0.deletingLastPathComponent(), selecting: $0) }
        rootView.fillSegment.target = self
        rootView.fillSegment.action = #selector(fillChanged)
        rootView.fillSegment.selectedSegment = previewGravity == .resizeAspect ? 1 : (previewGravity == .resize ? 2 : 0)
        rootView.playPauseBtn.target = self
        rootView.playPauseBtn.action = #selector(togglePlay)
        rootView.applyBtn.target = self
        rootView.applyBtn.action = #selector(applyCurrent)
        rootView.folderBtn.target = self
        rootView.folderBtn.action = #selector(pickFolder)
        rootView.fileBtn.target = self
        rootView.fileBtn.action = #selector(pickFile)

        win.center()
        if let activeURL {
            loadFolder(activeURL.deletingLastPathComponent(), selecting: activeURL)
        } else if let pics = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first {
            loadFolder(pics, selecting: nil)
        } else {
            showEmpty("点击下方「选择文件」或拖入视频 / 动态 WebP 预览")
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func updateDesktopState(activeURL: URL?, activePlayableURL: URL?, fillMode: AVLayerVideoGravity, playbackRate: Float) {
        self.activeDesktopURL = activeURL
        self.activePlayableURL = activePlayableURL
        self.activeDesktopGravity = fillMode
        self.playbackRate = playbackRate
        previewPlayer.defaultRate = playbackRate
        if !previewPaused && previewLooper != nil { previewPlayer.rate = playbackRate }
        updateCardStates()
        updateApplyButton()
    }

    func windowWillClose(_ notification: Notification) {
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        stopPreview()
        metadataTask?.cancel()
        cardViews.removeAll()
        onClose?()
    }

    // MARK: - Stage Helpers

    private func applyStageGravity(_ g: AVLayerVideoGravity) {
        let cg: CALayerContentsGravity = g == .resizeAspect ? .resizeAspect : (g == .resize ? .resize : .resizeAspectFill)
        MediaSupport.noAnim {
            rootView.playerLayer.videoGravity = g
            rootView.placeholderLayer.contentsGravity = cg
        }
    }

    private func setLoading(_ text: String?) {
        if let text {
            rootView.statusLabel.stringValue = text
            rootView.statusBadge.isHidden = false
            rootView.statusSpinner.startAnimation(nil)
            rootView.needsLayout = true
        } else {
            rootView.statusSpinner.stopAnimation(nil)
            rootView.statusBadge.isHidden = true
        }
    }

    private func showEmpty(_ text: String) {
        stopPreview()
        MediaSupport.noAnim {
            rootView.placeholderLayer.contents = nil
            rootView.placeholderLayer.isHidden = true
        }
        rootView.emptyLabel.stringValue = text
        rootView.emptyLabel.isHidden = false
        setLoading(nil)
    }

    // MARK: - Folder Scan & Thumbnails

    private func loadFolder(_ folderURL: URL, selecting target: URL?) {
        currentFolderURL = folderURL
        scanToken += 1
        let token = scanToken
        rootView.folderLabel.stringValue = "扫描目录：\(folderURL.lastPathComponent)…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var files: [URL] = []
            if let items = try? FileManager.default.contentsOfDirectory(
                at: folderURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            ) {
                for url in items {
                    if MediaSupport.isVideo(url) {
                        files.append(url)
                    } else if MediaSupport.isAnimatedImage(url),
                              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                              CGImageSourceGetCount(src) > 1 {
                        files.append(url)
                    }
                }
            }
            if let target, !files.contains(where: { $0.standardizedFileURL == target.standardizedFileURL }) {
                files.insert(target, at: 0)
            }
            files.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

            DispatchQueue.main.async {
                guard let self, self.scanToken == token else { return }
                self.folderFiles = files
                self.rootView.folderLabel.stringValue = "\(folderURL.lastPathComponent)（\(files.count) 项动态壁纸）"
                self.rebuildStrip()
                if let pick = target ?? files.first {
                    self.previewFile(at: pick)
                } else {
                    self.selectedURL = nil
                    self.rootView.fileNameLabel.stringValue = "该目录暂无动态壁纸"
                    self.rootView.metaLabel.stringValue = "支持 .mov / .mp4 / .m4v 及动态 .webp / .gif"
                    self.showEmpty("当前目录暂无可用动态壁纸，可切换目录或拖入文件")
                    self.updateApplyButton()
                }
            }
        }
    }

    private func readableURL(for url: URL) -> URL {
        if url.standardizedFileURL == activeDesktopURL?.standardizedFileURL,
           let staged = activePlayableURL, FileManager.default.isReadableFile(atPath: staged.path) {
            return staged
        }
        return url
    }

    private func rebuildStrip() {
        rootView.stripDoc.subviews.forEach { $0.removeFromSuperview() }
        cardViews.removeAll()

        let cardW: CGFloat = 132, cardH: CGFloat = 96, gap: CGFloat = 10
        var x: CGFloat = 4
        for url in folderFiles {
            let card = ThumbnailCardView(fileURL: url, frame: NSRect(x: x, y: 6, width: cardW, height: cardH))
            card.onSelect = { [weak self] in self?.previewFile(at: $0) }
            card.onApply = { [weak self] picked in
                guard let self else { return }
                self.previewFile(at: picked)
                self.onApplyWallpaper?(picked, self.previewGravity)
            }
            rootView.stripDoc.addSubview(card)
            cardViews.append(card)
            loadThumb(for: readableURL(for: url), into: card)
            x += cardW + gap
        }
        rootView.stripDoc.frame = NSRect(x: 0, y: 0, width: max(x, rootView.stripScroll.bounds.width), height: 108)
        updateCardStates()
    }

    private func loadThumb(for url: URL, into card: ThumbnailCardView) {
        if MediaSupport.isAnimatedImage(url) {
            DispatchQueue.global(qos: .utility).async { [weak card] in
                guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 260,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                ]
                guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return }
                DispatchQueue.main.async { card?.setThumbnail(cg) }
            }
        } else {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 260, height: 180)
            gen.generateCGImageAsynchronously(for: .zero) { [weak card] cg, _, _ in
                if let cg { DispatchQueue.main.async { card?.setThumbnail(cg) } }
            }
        }
    }

    // MARK: - Playback & Metadata

    private func previewFile(at url: URL) {
        selectedURL = url
        previewToken += 1
        let token = previewToken
        previewPaused = false

        let playURL = readableURL(for: url)
        rootView.fileNameLabel.stringValue = url.lastPathComponent
        rootView.fileNameLabel.toolTip = url.path
        rootView.metaLabel.stringValue = "读取信息…"
        updateCardStates()
        updateApplyButton()
        updatePlayButton()
        loadMetadata(for: playURL, token: token)

        if MediaSupport.isAnimatedImage(playURL) {
            let cached = MediaSupport.cachedVideoURL(for: playURL)
            if FileManager.default.isReadableFile(atPath: cached.path) {
                startPreview(at: cached)
                return
            }
            stopPreview()
            if let src = CGImageSourceCreateWithURL(playURL as CFURL, nil),
               let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                MediaSupport.noAnim {
                    rootView.placeholderLayer.contents = cg
                    rootView.placeholderLayer.isHidden = false
                    rootView.playerLayer.isHidden = true
                    rootView.emptyLabel.isHidden = true
                }
            }
            setLoading("正在生成动态预览…")
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                do {
                    try MediaSupport.convertAnimatedToMOV(inputURL: playURL, outputURL: cached)
                    MediaSupport.pruneCache(excluding: cached)
                    DispatchQueue.main.async {
                        guard let self, self.previewToken == token else { return }
                        self.setLoading(nil)
                        self.startPreview(at: cached)
                    }
                } catch {
                    DispatchQueue.main.async {
                        guard let self, self.previewToken == token else { return }
                        self.setLoading(nil)
                        self.rootView.metaLabel.stringValue = error.localizedDescription
                    }
                }
            }
        } else {
            setLoading(nil)
            startPreview(at: playURL)
        }
    }

    private func startPreview(at videoURL: URL) {
        stopPreview()
        previewLooper = AVPlayerLooper(player: previewPlayer, templateItem: AVPlayerItem(asset: AVURLAsset(url: videoURL)))
        MediaSupport.noAnim {
            rootView.playerLayer.player = previewPlayer
            rootView.playerLayer.isHidden = false
            rootView.placeholderLayer.isHidden = true
            rootView.emptyLabel.isHidden = true
        }
        previewPlayer.defaultRate = playbackRate
        if !previewPaused {
            previewPlayer.play()
            previewPlayer.rate = playbackRate
        }
        updatePlayButton()
    }

    private func stopPreview() {
        previewPlayer.pause()
        previewLooper?.disableLooping()
        previewLooper = nil
        previewPlayer.removeAllItems()
        MediaSupport.noAnim {
            rootView.playerLayer.player = nil
            rootView.playerLayer.isHidden = true
        }
    }

    private func loadMetadata(for url: URL, token: Int) {
        metadataTask?.cancel()
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        let sizeStr = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)

        if MediaSupport.isAnimatedImage(url) {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let text = MediaSupport.animatedInfo(for: url, sizeText: sizeStr) ?? sizeStr
                DispatchQueue.main.async {
                    if let self, self.previewToken == token { self.rootView.metaLabel.stringValue = text }
                }
            }
            return
        }

        metadataTask = Task { [weak self] in
            let asset = AVURLAsset(url: url)
            var text = sizeStr
            if let dur = try? await asset.load(.duration),
               let track = (try? await asset.loadTracks(withMediaType: .video))?.first,
               let (size, transform, fps) = try? await track.load(.naturalSize, .preferredTransform, .nominalFrameRate) {
                let rect = CGRect(origin: .zero, size: size).applying(transform)
                let sec = CMTimeGetSeconds(dur)
                text = String(format: "%d × %d · %.0f fps · %.1fs · %@",
                              Int(abs(rect.width).rounded()), Int(abs(rect.height).rounded()),
                              fps, sec.isFinite ? sec : 0, sizeStr)
            }
            await MainActor.run {
                if let self, self.previewToken == token { self.rootView.metaLabel.stringValue = text }
            }
        }
    }

    // MARK: - Actions & State

    private func updateCardStates() {
        for c in cardViews {
            c.isSelected = (c.fileURL.standardizedFileURL == selectedURL?.standardizedFileURL)
            c.isActiveDesktop = (c.fileURL.standardizedFileURL == activeDesktopURL?.standardizedFileURL)
        }
    }

    private func updateApplyButton() {
        guard let selectedURL else {
            rootView.applyBtn.isEnabled = false
            rootView.applyBtn.title = "应用到桌面"
            return
        }
        let sameFile = selectedURL.standardizedFileURL == activeDesktopURL?.standardizedFileURL
        let sameFill = previewGravity == activeDesktopGravity
        rootView.applyBtn.isEnabled = !(sameFile && sameFill)
        rootView.applyBtn.title = (sameFile && sameFill) ? "当前使用中" : (sameFile ? "应用填充模式" : "应用到桌面")
        rootView.needsLayout = true
    }

    private func updatePlayButton() {
        rootView.playPauseBtn.image = NSImage(systemSymbolName: previewPaused ? "play.fill" : "pause.fill", accessibilityDescription: nil)
        rootView.playPauseBtn.isEnabled = previewLooper != nil
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 53: close(); return true
        case 49: togglePlay(); return true
        case 123: step(-1); return true
        case 124: step(1); return true
        default: return false
        }
    }

    private func step(_ delta: Int) {
        guard !folderFiles.isEmpty else { return }
        let i = folderFiles.firstIndex { $0.standardizedFileURL == selectedURL?.standardizedFileURL } ?? 0
        let next = max(0, min(folderFiles.count - 1, i + delta))
        if next != i {
            previewFile(at: folderFiles[next])
            if next < cardViews.count { cardViews[next].scrollToVisible(cardViews[next].bounds) }
        }
    }

    @objc private func fillChanged() {
        previewGravity = rootView.fillSegment.selectedSegment == 1 ? .resizeAspect : (rootView.fillSegment.selectedSegment == 2 ? .resize : .resizeAspectFill)
        applyStageGravity(previewGravity)
        updateApplyButton()
    }

    @objc private func togglePlay() {
        guard previewLooper != nil else { return }
        previewPaused.toggle()
        if previewPaused {
            previewPlayer.pause()
        } else {
            previewPlayer.defaultRate = playbackRate
            previewPlayer.play()
            previewPlayer.rate = playbackRate
        }
        updatePlayButton()
    }

    @objc private func applyCurrent() {
        if let selectedURL { onApplyWallpaper?(selectedURL, previewGravity) }
    }

    @objc private func pickFolder() {
        let p = MediaSupport.makeOpenPanel(title: "选择壁纸文件夹", directories: true, initialDir: currentFolderURL)
        if p.runModal() == .OK, let dir = p.url { loadFolder(dir, selecting: nil) }
    }

    @objc private func pickFile() {
        let p = MediaSupport.makeOpenPanel(title: "选择动态壁纸文件", directories: false, initialDir: currentFolderURL)
        if p.runModal() == .OK, let file = p.url { loadFolder(file.deletingLastPathComponent(), selecting: file) }
    }
}
