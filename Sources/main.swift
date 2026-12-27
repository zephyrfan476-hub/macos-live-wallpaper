import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import UniformTypeIdentifiers

// MARK: - Configuration, Preferences & Media Helper

enum AppConfig {
    static let bundleID = Bundle.main.bundleIdentifier ?? "com.zephyrfan.livewallpaper"
    static let launchAgentLabel = "com.zephyrfan.livewallpaper"
    static let maxCachedVideos = 3

    static var cacheDir: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent(bundleID, isDirectory: true)
    }

    static var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent(bundleID, isDirectory: true)
    }

    static var launchAgentURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
    }
}

enum WallpaperMediaHelper {
    static func cachedVideoURL(for sourceURL: URL) -> URL {
        let attrs = try? FileManager.default.attributesOfItem(atPath: sourceURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = Int64((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
        let safeBase = sourceURL.deletingPathExtension().lastPathComponent
        return AppConfig.cacheDir.appendingPathComponent("\(safeBase)-\(size)-\(mtime).mov")
    }

    /// Creates an APFS copy-on-write clone inside Application Support so playback across logins
    /// and app rebuilds is immune to macOS Documents/Desktop/Downloads TCC folder prompts.
    static func stageActiveVideo(from videoURL: URL) -> URL {
        let fm = FileManager.default
        let dir = AppConfig.supportDir
        if videoURL.standardizedFileURL.deletingLastPathComponent() == dir.standardizedFileURL {
            return videoURL
        }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let ext = videoURL.pathExtension.isEmpty ? "mov" : videoURL.pathExtension.lowercased()
            let target = dir.appendingPathComponent("active.\(ext)")
            if let existing = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for item in existing where item.lastPathComponent.hasPrefix("active.") {
                    try? fm.removeItem(at: item)
                }
            }
            try fm.copyItem(at: videoURL, to: target)
            return target
        } catch {
            return videoURL
        }
    }

    static func pruneCache(keeping limit: Int = AppConfig.maxCachedVideos, excluding keepURL: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: AppConfig.cacheDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let movs = files
            .filter { $0.pathExtension.lowercased() == "mov" && $0.path != keepURL.path }
            .sorted { lhs, rhs in
                let d1 = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let d2 = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return d1 > d2
            }

        let allowedOthers = max(0, limit - 1)
        if movs.count > allowedOthers {
            for stale in movs[allowedOthers...] {
                try? fm.removeItem(at: stale)
            }
        }
    }
}

private enum PrefKey {
    static let wallpaperPath = "wallpaperPath"
    static let stagedVideoPath = "stagedVideoPath"
    static let fillMode = "fillMode"
    static let playbackRate = "playbackRate"
    static let pauseOnLowPower = "pauseOnLowPower"
}

// MARK: - LaunchAgent Manager

private enum LaunchAgentManager {
    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: AppConfig.launchAgentURL.path)
    }

    static func syncExecutablePathIfNeeded() {
        guard isEnabled,
              let currentExec = Bundle.main.executablePath,
              let data = try? Data(contentsOf: AppConfig.launchAgentURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let args = plist["ProgramArguments"] as? [String],
              args.first != currentExec else {
            return
        }
        setEnabled(true)
    }

    static func setEnabled(_ enabled: Bool) {
        let fm = FileManager.default
        let url = AppConfig.launchAgentURL
        guard enabled else {
            try? fm.removeItem(at: url)
            return
        }
        let executablePath = Bundle.main.executablePath
            ?? (NSHomeDirectory() as NSString)
                .appendingPathComponent("Applications/LiveWallpaper.app/Contents/MacOS/LiveWallpaper")
        let plist: [String: Any] = [
            "Label": AppConfig.launchAgentLabel,
            "ProgramArguments": [executablePath],
            "RunAtLoad": true,
            "KeepAlive": false,
            "ProcessType": "Interactive",
        ]
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

// MARK: - Borderless Desktop Window

private final class DesktopWindow: NSWindow {
    private let playerLayer = AVPlayerLayer()

    init(screen: NSScreen, player: AVQueuePlayer, gravity: AVLayerVideoGravity) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        // Strictly above macOS static wallpaper and strictly below Finder icons & desktop widgets
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        animationBehavior = .none
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        canHide = false
        hidesOnDeactivate = false

        let hostView = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        hostView.wantsLayer = true
        hostView.layer?.backgroundColor = NSColor.black.cgColor
        contentView = hostView

        playerLayer.player = player
        playerLayer.videoGravity = gravity
        playerLayer.frame = hostView.bounds
        playerLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        hostView.layer?.addSublayer(playerLayer)

        setFrame(screen.frame, display: true)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func update(frame: NSRect, gravity: AVLayerVideoGravity) {
        setFrame(frame, display: true)
        contentView?.frame = NSRect(origin: .zero, size: frame.size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = contentView?.bounds ?? NSRect(origin: .zero, size: frame.size)
        playerLayer.videoGravity = gravity
        CATransaction.commit()
    }
}

// MARK: - App Delegate

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private var windows: [DesktopWindow] = []
    private var statusItem: NSStatusItem?
    private var previewController: WallpaperPreviewController?

    private var currentSourceURL: URL?
    private var activeVideoURL: URL?
    private var isConverting = false
    private var loadToken = 0

    private var userPaused = false
    private var systemInactive = false
    private var playbackRate: Float = 1.0
    private var fillMode: AVLayerVideoGravity = .resizeAspectFill
    private var pauseOnLowPower = true

    private var titleItem: NSMenuItem!
    private var togglePlayItem: NSMenuItem!
    private var revealItem: NSMenuItem!
    private var lowPowerItem: NSMenuItem!
    private var launchAtLoginItem: NSMenuItem!
    private var fillModeItems: [AVLayerVideoGravity: NSMenuItem] = [:]
    private var speedItems: [Float: NSMenuItem] = [:]

    private let initialFileArg: String?
    private let openPreviewOnLaunch: Bool

    init(initialFileArg: String?, openPreviewOnLaunch: Bool) {
        self.initialFileArg = initialFileArg
        self.openPreviewOnLaunch = openPreviewOnLaunch
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        LaunchAgentManager.syncExecutablePathIfNeeded()

        configurePlayer()
        loadPreferences()
        setupStatusBar()
        registerSystemObservers()

        let ud = UserDefaults.standard
        let fm = FileManager.default
        if let fileArg = initialFileArg, fm.isReadableFile(atPath: fileArg) {
            loadWallpaper(from: URL(fileURLWithPath: fileArg), persist: true)
        } else if let staged = ud.string(forKey: PrefKey.stagedVideoPath), fm.isReadableFile(atPath: staged) {
            if let savedSrc = ud.string(forKey: PrefKey.wallpaperPath) {
                currentSourceURL = URL(fileURLWithPath: savedSrc)
            } else {
                currentSourceURL = URL(fileURLWithPath: staged)
            }
            playVideo(at: URL(fileURLWithPath: staged))
        } else if let savedSrc = ud.string(forKey: PrefKey.wallpaperPath), fm.isReadableFile(atPath: savedSrc) {
            loadWallpaper(from: URL(fileURLWithPath: savedSrc), persist: true)
        } else {
            refreshMenuState()
        }

        if openPreviewOnLaunch {
            openPreviewWindow()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openPreviewWindow()
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first {
            loadWallpaper(from: url, persist: true)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        previewController?.close()
        previewController = nil
        player.pause()
        looper?.disableLooping()
        clearWindows()
    }

    private func configurePlayer() {
        player.isMuted = true
        player.volume = 0
        player.actionAtItemEnd = .none
        player.automaticallyWaitsToMinimizeStalling = false
        player.preventsDisplaySleepDuringVideoPlayback = false
    }

    private func loadPreferences() {
        let ud = UserDefaults.standard
        if let rawFill = ud.string(forKey: PrefKey.fillMode) {
            fillMode = AVLayerVideoGravity(rawValue: rawFill)
        }
        let savedRate = ud.float(forKey: PrefKey.playbackRate)
        if savedRate >= 0.25 && savedRate <= 2.0 {
            playbackRate = savedRate
        }
        player.defaultRate = playbackRate
        if ud.object(forKey: PrefKey.pauseOnLowPower) != nil {
            pauseOnLowPower = ud.bool(forKey: PrefKey.pauseOnLowPower)
        }
    }

    // MARK: - Status Bar UI (Compact Menu)

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = item.button {
            let img = NSImage(systemSymbolName: "sparkles.tv", accessibilityDescription: "LiveWallpaper")
                ?? NSImage(systemSymbolName: "sparkles", accessibilityDescription: "LiveWallpaper")
            img?.isTemplate = true
            btn.image = img
            btn.toolTip = "LiveWallpaper"
        }

        let menu = NSMenu()
        menu.delegate = self

        titleItem = NSMenuItem(title: "未选择壁纸", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)
        menu.addItem(.separator())

        let previewItem = NSMenuItem(title: "壁纸预览...", action: #selector(openPreviewWindow), keyEquivalent: "v")
        previewItem.target = self
        menu.addItem(previewItem)

        togglePlayItem = NSMenuItem(title: "暂停播放", action: #selector(togglePlayPause), keyEquivalent: "p")
        togglePlayItem.target = self
        menu.addItem(togglePlayItem)

        let fillMenuItem = NSMenuItem(title: "填充模式", action: nil, keyEquivalent: "")
        let fillSubmenu = NSMenu()
        for (label, mode) in [
            ("铺满屏幕", AVLayerVideoGravity.resizeAspectFill),
            ("完整显示", AVLayerVideoGravity.resizeAspect),
            ("拉伸填充", AVLayerVideoGravity.resize),
        ] {
            let mi = NSMenuItem(title: label, action: #selector(selectFillMode(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = mode.rawValue
            fillSubmenu.addItem(mi)
            fillModeItems[mode] = mi
        }
        fillMenuItem.submenu = fillSubmenu
        menu.addItem(fillMenuItem)

        let speedMenuItem = NSMenuItem(title: "播放速度", action: nil, keyEquivalent: "")
        let speedSubmenu = NSMenu()
        for (label, rate) in [
            ("0.5x", Float(0.5)),
            ("0.75x", Float(0.75)),
            ("1.0x", Float(1.0)),
            ("1.25x", Float(1.25)),
            ("1.5x", Float(1.5)),
        ] {
            let mi = NSMenuItem(title: label, action: #selector(selectSpeed(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = NSNumber(value: rate)
            speedSubmenu.addItem(mi)
            speedItems[rate] = mi
        }
        speedMenuItem.submenu = speedSubmenu
        menu.addItem(speedMenuItem)

        menu.addItem(.separator())

        let chooseItem = NSMenuItem(title: "选择壁纸...", action: #selector(chooseWallpaper), keyEquivalent: "o")
        chooseItem.target = self
        chooseItem.toolTip = "支持 .mov / .mp4 / .m4v / 动态 .webp / .gif"
        menu.addItem(chooseItem)

        revealItem = NSMenuItem(title: "在访达中显示", action: #selector(revealWallpaperInFinder), keyEquivalent: "")
        revealItem.target = self
        menu.addItem(revealItem)

        menu.addItem(.separator())

        lowPowerItem = NSMenuItem(title: "低电量暂停", action: #selector(togglePauseOnLowPower), keyEquivalent: "")
        lowPowerItem.target = self
        menu.addItem(lowPowerItem)

        launchAtLoginItem = NSMenuItem(title: "开机自启", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
        refreshMenuState()
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshMenuState()
    }

    private func refreshMenuState() {
        let hasWallpaper = activeVideoURL != nil
        if isConverting {
            titleItem.title = "正在转码…"
            titleItem.toolTip = currentSourceURL?.lastPathComponent
        } else if let url = currentSourceURL {
            let baseName = url.deletingPathExtension().lastPathComponent
            let shortName = Self.compactName(baseName, maxUnits: 14)
            if pauseOnLowPower && ProcessInfo.processInfo.isLowPowerModeEnabled && !userPaused {
                titleItem.title = "低电量已暂停"
            } else {
                titleItem.title = shortName
            }
            titleItem.toolTip = url.lastPathComponent
        } else {
            titleItem.title = "未选择壁纸"
            titleItem.toolTip = nil
        }

        togglePlayItem.isEnabled = hasWallpaper && !isConverting
        togglePlayItem.title = userPaused ? "恢复播放" : "暂停播放"
        revealItem.isEnabled = currentSourceURL != nil

        lowPowerItem.state = pauseOnLowPower ? .on : .off
        launchAtLoginItem.state = LaunchAgentManager.isEnabled ? .on : .off

        for (mode, mi) in fillModeItems {
            mi.state = (mode == fillMode) ? .on : .off
        }
        for (rate, mi) in speedItems {
            mi.state = (abs(rate - playbackRate) < 0.01) ? .on : .off
        }
    }

    private static func compactName(_ text: String, maxUnits: Int) -> String {
        var result = ""
        var units = 0
        for ch in text {
            let w = ch.isASCII ? 1 : 2
            if units + w > maxUnits {
                return result + "…"
            }
            result.append(ch)
            units += w
        }
        return result
    }

    // MARK: - Window Management

    private func clearWindows() {
        for w in windows { w.orderOut(nil) }
        windows.removeAll()
    }

    private func rebuildWindows() {
        guard let videoURL = activeVideoURL,
              FileManager.default.isReadableFile(atPath: videoURL.path) else {
            clearWindows()
            return
        }

        let screens = NSScreen.screens
        if screens.isEmpty {
            clearWindows()
            return
        }

        if windows.count == screens.count {
            for (win, screen) in zip(windows, screens) {
                win.update(frame: screen.frame, gravity: fillMode)
                win.orderBack(nil)
            }
            return
        }

        clearWindows()
        for screen in screens {
            let win = DesktopWindow(screen: screen, player: player, gravity: fillMode)
            win.orderBack(nil)
            windows.append(win)
        }
    }

    // MARK: - Wallpaper Loading & Playback

    private func loadWallpaper(from url: URL, persist: Bool) {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            showAlert(title: "无法读取壁纸文件", message: url.lastPathComponent)
            return
        }

        loadToken += 1
        let token = loadToken
        let previousSource = currentSourceURL
        currentSourceURL = url

        let ext = url.pathExtension.lowercased()
        if ext == "webp" || ext == "gif" {
            let cachedMov = WallpaperMediaHelper.cachedVideoURL(for: url)
            if FileManager.default.isReadableFile(atPath: cachedMov.path) {
                let staged = WallpaperMediaHelper.stageActiveVideo(from: cachedMov)
                if persist { persistSelection(source: url, staged: staged) }
                playVideo(at: staged)
                return
            }

            isConverting = true
            refreshMenuState()
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                do {
                    try AnimatedImageConverter.convertToMOV(inputURL: url, outputURL: cachedMov)
                    WallpaperMediaHelper.pruneCache(excluding: cachedMov)
                    let staged = WallpaperMediaHelper.stageActiveVideo(from: cachedMov)
                    DispatchQueue.main.async {
                        guard let self, self.loadToken == token else { return }
                        self.isConverting = false
                        if persist { self.persistSelection(source: url, staged: staged) }
                        self.playVideo(at: staged)
                    }
                } catch {
                    DispatchQueue.main.async {
                        guard let self, self.loadToken == token else { return }
                        self.isConverting = false
                        self.currentSourceURL = previousSource
                        self.refreshMenuState()
                        self.showAlert(title: "动态图片转换失败", message: error.localizedDescription)
                    }
                }
            }
        } else {
            let staged = WallpaperMediaHelper.stageActiveVideo(from: url)
            if persist { persistSelection(source: url, staged: staged) }
            playVideo(at: staged)
        }
    }

    private func persistSelection(source: URL, staged: URL) {
        let ud = UserDefaults.standard
        ud.set(source.path, forKey: PrefKey.wallpaperPath)
        ud.set(staged.path, forKey: PrefKey.stagedVideoPath)
    }

    private func playVideo(at videoURL: URL) {
        guard FileManager.default.isReadableFile(atPath: videoURL.path) else {
            clearWindows()
            refreshMenuState()
            return
        }
        activeVideoURL = videoURL
        player.pause()
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()

        let templateItem = AVPlayerItem(asset: AVURLAsset(url: videoURL))
        looper = AVPlayerLooper(player: player, templateItem: templateItem)
        player.defaultRate = playbackRate

        rebuildWindows()
        syncPlaybackState()
        syncPreviewWindowState()
    }

    private func syncPlaybackState() {
        let lowPowerPaused = pauseOnLowPower && ProcessInfo.processInfo.isLowPowerModeEnabled
        let shouldPlay = !userPaused && !systemInactive && !lowPowerPaused && activeVideoURL != nil && !windows.isEmpty
        if shouldPlay {
            player.defaultRate = playbackRate
            player.play()
            player.rate = playbackRate
        } else {
            player.pause()
        }
        refreshMenuState()
    }

    private func syncPreviewWindowState() {
        previewController?.updateDesktopState(
            activeURL: currentSourceURL,
            activePlayableURL: activeVideoURL,
            fillMode: fillMode,
            playbackRate: playbackRate
        )
    }

    // MARK: - System Observers

    private func registerSystemObservers() {
        let nc = NotificationCenter.default
        let wsnc = NSWorkspace.shared.notificationCenter
        let dnc = DistributedNotificationCenter.default()

        nc.addObserver(self, selector: #selector(handleScreenChange), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        nc.addObserver(self, selector: #selector(handlePowerStateChange), name: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil)

        for name in [
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.willSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ] {
            wsnc.addObserver(self, selector: #selector(handleSystemPause), name: name, object: nil)
        }
        for name in [
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.didWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
        ] {
            wsnc.addObserver(self, selector: #selector(handleSystemResume), name: name, object: nil)
        }

        dnc.addObserver(self, selector: #selector(handleSystemPause), name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(handleSystemResume), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
    }

    @objc private func handleScreenChange() {
        rebuildWindows()
        syncPlaybackState()
    }

    @objc private func handlePowerStateChange() {
        DispatchQueue.main.async { [weak self] in
            self?.syncPlaybackState()
        }
    }

    @objc private func handleSystemPause() {
        DispatchQueue.main.async { [weak self] in
            self?.systemInactive = true
            self?.syncPlaybackState()
        }
    }

    @objc private func handleSystemResume() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.systemInactive = false
            if let videoURL = self.activeVideoURL,
               (self.looper?.status == .failed || self.player.currentItem?.status == .failed) {
                self.playVideo(at: videoURL)
                return
            }
            self.rebuildWindows()
            self.syncPlaybackState()
        }
    }

    // MARK: - Menu Actions

    @objc private func openPreviewWindow() {
        NSApp.activate()
        if let existing = previewController {
            existing.updateDesktopState(
                activeURL: currentSourceURL,
                activePlayableURL: activeVideoURL,
                fillMode: fillMode,
                playbackRate: playbackRate
            )
            existing.window?.makeKeyAndOrderFront(nil)
            return
        }

        let ctrl = WallpaperPreviewController(
            activeURL: currentSourceURL,
            activePlayableURL: activeVideoURL,
            fillMode: fillMode,
            playbackRate: playbackRate
        )
        ctrl.onApplyWallpaper = { [weak self] url, gravity in
            guard let self else { return }
            let fillChanged = (self.fillMode != gravity)
            if fillChanged {
                self.fillMode = gravity
                UserDefaults.standard.set(gravity.rawValue, forKey: PrefKey.fillMode)
            }
            if url.standardizedFileURL == self.currentSourceURL?.standardizedFileURL {
                if fillChanged {
                    self.rebuildWindows()
                    self.refreshMenuState()
                    self.syncPreviewWindowState()
                }
            } else {
                self.loadWallpaper(from: url, persist: true)
            }
        }
        ctrl.onClose = { [weak self] in
            self?.previewController = nil
        }
        previewController = ctrl
        ctrl.showWindow(nil)
        ctrl.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func togglePlayPause() {
        userPaused.toggle()
        syncPlaybackState()
    }

    @objc private func selectFillMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        fillMode = AVLayerVideoGravity(rawValue: raw)
        UserDefaults.standard.set(raw, forKey: PrefKey.fillMode)
        rebuildWindows()
        refreshMenuState()
        syncPreviewWindowState()
    }

    @objc private func selectSpeed(_ sender: NSMenuItem) {
        guard let num = sender.representedObject as? NSNumber else { return }
        playbackRate = num.floatValue
        UserDefaults.standard.set(playbackRate, forKey: PrefKey.playbackRate)
        player.defaultRate = playbackRate
        syncPlaybackState()
        syncPreviewWindowState()
    }

    @objc private func chooseWallpaper() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.title = "选择动态壁纸"
        panel.message = "支持 .mov / .mp4 / .m4v 视频或动态 .webp / .gif 图片"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .webP, .gif, .movie]

        if let currentDir = currentSourceURL?.deletingLastPathComponent(),
           FileManager.default.fileExists(atPath: currentDir.path) {
            panel.directoryURL = currentDir
        }

        if panel.runModal() == .OK, let url = panel.url {
            loadWallpaper(from: url, persist: true)
        }
    }

    @objc private func togglePauseOnLowPower() {
        pauseOnLowPower.toggle()
        UserDefaults.standard.set(pauseOnLowPower, forKey: PrefKey.pauseOnLowPower)
        syncPlaybackState()
    }

    @objc private func toggleLaunchAtLogin() {
        LaunchAgentManager.setEnabled(!LaunchAgentManager.isEnabled)
        refreshMenuState()
    }

    @objc private func revealWallpaperInFinder() {
        if let url = currentSourceURL ?? activeVideoURL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func showAlert(title: String, message: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }
}

// MARK: - Entry Point

let args = CommandLine.arguments
if args.count >= 4 && args[1] == "--convert" {
    do {
        try AnimatedImageConverter.convertToMOV(
            inputURL: URL(fileURLWithPath: args[2]),
            outputURL: URL(fileURLWithPath: args[3])
        )
        print("Converted: \(args[3])")
        exit(0)
    } catch {
        fputs("Error: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}

let replaceExisting = args.contains("--replace")
let openPreviewArg = args.contains("--preview")
let positionalFile = args.dropFirst().first { !$0.hasPrefix("-") }

let myPID = ProcessInfo.processInfo.processIdentifier
let others = NSRunningApplication.runningApplications(withBundleIdentifier: AppConfig.bundleID)
    .filter { $0.processIdentifier != myPID }

if !others.isEmpty {
    if replaceExisting {
        for app in others { app.terminate() }
        Thread.sleep(forTimeInterval: 0.3)
    } else {
        exit(0)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate(initialFileArg: positionalFile, openPreviewOnLaunch: openPreviewArg)
app.delegate = delegate
app.run()
