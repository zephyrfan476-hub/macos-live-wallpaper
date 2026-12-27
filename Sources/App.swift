import AppKit
import AVFoundation
import CoreGraphics
import Foundation

private enum LaunchAgentManager {
    static var isEnabled: Bool { FileManager.default.fileExists(atPath: AppConfig.launchAgentURL.path) }

    static func syncPathIfNeeded() {
        guard isEnabled, let exec = Bundle.main.executablePath,
              let data = try? Data(contentsOf: AppConfig.launchAgentURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              (plist["ProgramArguments"] as? [String])?.first != exec else { return }
        setEnabled(true)
    }

    static func setEnabled(_ enabled: Bool) {
        let fm = FileManager.default, url = AppConfig.launchAgentURL
        guard enabled else { try? fm.removeItem(at: url); return }
        let exec = Bundle.main.executablePath
            ?? (NSHomeDirectory() as NSString).appendingPathComponent("Applications/LiveWallpaper.app/Contents/MacOS/LiveWallpaper")
        let plist: [String: Any] = [
            "Label": "com.zephyrfan.livewallpaper",
            "ProgramArguments": [exec],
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

private final class DesktopWindow: NSWindow {
    private let playerLayer = AVPlayerLayer()

    init(screen: NSScreen, player: AVQueuePlayer, gravity: AVLayerVideoGravity) {
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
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

        let host = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.black.cgColor
        contentView = host

        playerLayer.player = player
        playerLayer.videoGravity = gravity
        playerLayer.frame = host.bounds
        playerLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        host.layer?.addSublayer(playerLayer)
        setFrame(screen.frame, display: true)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func update(frame: NSRect, gravity: AVLayerVideoGravity) {
        setFrame(frame, display: true)
        contentView?.frame = NSRect(origin: .zero, size: frame.size)
        MediaSupport.noAnim {
            playerLayer.frame = contentView?.bounds ?? NSRect(origin: .zero, size: frame.size)
            playerLayer.videoGravity = gravity
        }
    }
}

@main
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
    private let fillSub = NSMenu()
    private let speedSub = NSMenu()

    private let initialFileArg: String?
    private let openPreviewOnLaunch: Bool

    static func main() {
        let args = CommandLine.arguments
        if args.count >= 4 && args[1] == "--convert" {
            do {
                try MediaSupport.convertAnimatedToMOV(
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

        let replace = args.contains("--replace")
        let openPreview = args.contains("--preview")
        let fileArg = args.dropFirst().first { !$0.hasPrefix("-") }

        let myPID = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: AppConfig.bundleID)
            .filter { $0.processIdentifier != myPID }
        if !others.isEmpty {
            if replace {
                others.forEach { $0.terminate() }
                Thread.sleep(forTimeInterval: 0.3)
            } else {
                exit(0)
            }
        }

        let app = NSApplication.shared
        let delegate = AppDelegate(initialFileArg: fileArg, openPreviewOnLaunch: openPreview)
        app.delegate = delegate
        app.run()
    }

    init(initialFileArg: String?, openPreviewOnLaunch: Bool) {
        self.initialFileArg = initialFileArg
        self.openPreviewOnLaunch = openPreviewOnLaunch
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        LaunchAgentManager.syncPathIfNeeded()

        let ud = UserDefaults.standard
        if let raw = ud.string(forKey: "fillMode") { fillMode = AVLayerVideoGravity(rawValue: raw) }
        let savedRate = ud.float(forKey: "playbackRate")
        if savedRate >= 0.25 && savedRate <= 2.0 { playbackRate = savedRate }
        if ud.object(forKey: "pauseOnLowPower") != nil { pauseOnLowPower = ud.bool(forKey: "pauseOnLowPower") }

        MediaSupport.configurePlayer(player, rate: playbackRate)
        setupMenu()
        registerObservers()

        let fm = FileManager.default
        if let arg = initialFileArg, fm.isReadableFile(atPath: arg) {
            loadWallpaper(from: URL(fileURLWithPath: arg), persist: true)
        } else if let staged = ud.string(forKey: "stagedVideoPath"), fm.isReadableFile(atPath: staged) {
            currentSourceURL = URL(fileURLWithPath: ud.string(forKey: "wallpaperPath") ?? staged)
            playVideo(at: URL(fileURLWithPath: staged))
        } else if let saved = ud.string(forKey: "wallpaperPath"), fm.isReadableFile(atPath: saved) {
            loadWallpaper(from: URL(fileURLWithPath: saved), persist: true)
        } else {
            refreshMenu()
        }

        if openPreviewOnLaunch { openPreviewWindow() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openPreviewWindow()
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first { loadWallpaper(from: url, persist: true) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        previewController?.close()
        previewController = nil
        player.pause()
        looper?.disableLooping()
        clearWindows()
    }

    // MARK: - Compact Menu Bar

    private func setupMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let img = NSImage(systemSymbolName: "sparkles.tv", accessibilityDescription: "LiveWallpaper")
            ?? NSImage(systemSymbolName: "sparkles", accessibilityDescription: "LiveWallpaper")
        img?.isTemplate = true
        item.button?.image = img
        item.button?.toolTip = "LiveWallpaper"

        let menu = NSMenu()
        menu.delegate = self

        titleItem = NSMenuItem(title: "未选择壁纸", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)
        menu.addItem(.separator())

        menu.addItem(makeItem("壁纸预览...", #selector(openPreviewWindow), "v"))
        togglePlayItem = makeItem("暂停播放", #selector(togglePlayPause), "p")
        menu.addItem(togglePlayItem)

        for (label, mode) in [("铺满屏幕", AVLayerVideoGravity.resizeAspectFill), ("完整显示", .resizeAspect), ("拉伸填充", .resize)] {
            let mi = makeItem(label, #selector(selectFillMode(_:)))
            mi.representedObject = mode.rawValue
            fillSub.addItem(mi)
        }
        let fillRoot = NSMenuItem(title: "填充模式", action: nil, keyEquivalent: "")
        fillRoot.submenu = fillSub
        menu.addItem(fillRoot)

        for rate: Float in [0.5, 0.75, 1.0, 1.25, 1.5] {
            let mi = makeItem("\(rate)x", #selector(selectSpeed(_:)))
            mi.representedObject = NSNumber(value: rate)
            speedSub.addItem(mi)
        }
        let speedRoot = NSMenuItem(title: "播放速度", action: nil, keyEquivalent: "")
        speedRoot.submenu = speedSub
        menu.addItem(speedRoot)

        menu.addItem(.separator())
        let choose = makeItem("选择壁纸...", #selector(chooseWallpaper), "o")
        choose.toolTip = "支持 .mov / .mp4 / .m4v / 动态 .webp / .gif"
        menu.addItem(choose)
        revealItem = makeItem("在访达中显示", #selector(revealInFinder))
        menu.addItem(revealItem)

        menu.addItem(.separator())
        lowPowerItem = makeItem("低电量暂停", #selector(toggleLowPower))
        launchAtLoginItem = makeItem("开机自启", #selector(toggleLogin))
        menu.addItem(lowPowerItem)
        menu.addItem(launchAtLoginItem)

        menu.addItem(.separator())
        menu.addItem(makeItem("退出", #selector(quitApp), "q"))

        item.menu = menu
        statusItem = item
        refreshMenu()
    }

    private func makeItem(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: action, keyEquivalent: key)
        mi.target = self
        return mi
    }

    func menuWillOpen(_ menu: NSMenu) { refreshMenu() }

    private func refreshMenu() {
        if isConverting {
            titleItem.title = "正在转码…"
            titleItem.toolTip = currentSourceURL?.lastPathComponent
        } else if let url = currentSourceURL {
            let pausedLow = pauseOnLowPower && ProcessInfo.processInfo.isLowPowerModeEnabled && !userPaused
            titleItem.title = pausedLow ? "低电量已暂停" : Self.compact(url.deletingPathExtension().lastPathComponent, maxUnits: 14)
            titleItem.toolTip = url.lastPathComponent
        } else {
            titleItem.title = "未选择壁纸"
            titleItem.toolTip = nil
        }

        togglePlayItem.isEnabled = activeVideoURL != nil && !isConverting
        togglePlayItem.title = userPaused ? "恢复播放" : "暂停播放"
        revealItem.isEnabled = currentSourceURL != nil
        lowPowerItem.state = pauseOnLowPower ? .on : .off
        launchAtLoginItem.state = LaunchAgentManager.isEnabled ? .on : .off
        fillSub.items.forEach { $0.state = (($0.representedObject as? String) == fillMode.rawValue) ? .on : .off }
        speedSub.items.forEach { $0.state = (abs((($0.representedObject as? NSNumber)?.floatValue ?? 0) - playbackRate) < 0.01) ? .on : .off }
    }

    private static func compact(_ text: String, maxUnits: Int) -> String {
        var out = "", units = 0
        for ch in text {
            let w = ch.isASCII ? 1 : 2
            if units + w > maxUnits { return out + "…" }
            out.append(ch)
            units += w
        }
        return out
    }

    // MARK: - Windows & Playback

    private func clearWindows() {
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
    }

    private func rebuildWindows() {
        guard let v = activeVideoURL, FileManager.default.isReadableFile(atPath: v.path), !NSScreen.screens.isEmpty else {
            clearWindows()
            return
        }
        let screens = NSScreen.screens
        if windows.count == screens.count {
            zip(windows, screens).forEach { $0.update(frame: $1.frame, gravity: fillMode); $0.orderBack(nil) }
            return
        }
        clearWindows()
        windows = screens.map {
            let w = DesktopWindow(screen: $0, player: player, gravity: fillMode)
            w.orderBack(nil)
            return w
        }
    }

    private func loadWallpaper(from url: URL, persist: Bool) {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            showAlert("无法读取壁纸文件", url.lastPathComponent)
            return
        }
        loadToken += 1
        let token = loadToken, prev = currentSourceURL
        currentSourceURL = url

        if MediaSupport.isAnimatedImage(url) {
            let cached = MediaSupport.cachedVideoURL(for: url)
            if FileManager.default.isReadableFile(atPath: cached.path) {
                finishLoad(source: url, video: cached, persist: persist)
                return
            }
            isConverting = true
            refreshMenu()
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                do {
                    try MediaSupport.convertAnimatedToMOV(inputURL: url, outputURL: cached)
                    MediaSupport.pruneCache(excluding: cached)
                    DispatchQueue.main.async {
                        guard let self, self.loadToken == token else { return }
                        self.isConverting = false
                        self.finishLoad(source: url, video: cached, persist: persist)
                    }
                } catch {
                    DispatchQueue.main.async {
                        guard let self, self.loadToken == token else { return }
                        self.isConverting = false
                        self.currentSourceURL = prev
                        self.refreshMenu()
                        self.showAlert("动态图片转换失败", error.localizedDescription)
                    }
                }
            }
        } else {
            finishLoad(source: url, video: url, persist: persist)
        }
    }

    private func finishLoad(source: URL, video: URL, persist: Bool) {
        let staged = MediaSupport.stageActiveVideo(from: video)
        if persist {
            UserDefaults.standard.set(source.path, forKey: "wallpaperPath")
            UserDefaults.standard.set(staged.path, forKey: "stagedVideoPath")
        }
        playVideo(at: staged)
    }

    private func playVideo(at videoURL: URL) {
        guard FileManager.default.isReadableFile(atPath: videoURL.path) else {
            clearWindows()
            refreshMenu()
            return
        }
        activeVideoURL = videoURL
        player.pause()
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: AVURLAsset(url: videoURL)))
        player.defaultRate = playbackRate
        rebuildWindows()
        syncPlayback()
        syncPreview()
    }

    private func syncPlayback() {
        let lowPaused = pauseOnLowPower && ProcessInfo.processInfo.isLowPowerModeEnabled
        if !userPaused && !systemInactive && !lowPaused && activeVideoURL != nil && !windows.isEmpty {
            player.defaultRate = playbackRate
            player.play()
            player.rate = playbackRate
        } else {
            player.pause()
        }
        refreshMenu()
    }

    private func syncPreview() {
        previewController?.updateDesktopState(
            activeURL: currentSourceURL, activePlayableURL: activeVideoURL,
            fillMode: fillMode, playbackRate: playbackRate
        )
    }

    // MARK: - Observers & Actions

    private func registerObservers() {
        let nc = NotificationCenter.default, ws = NSWorkspace.shared.notificationCenter, dn = DistributedNotificationCenter.default()
        nc.addObserver(self, selector: #selector(onScreen), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        nc.addObserver(self, selector: #selector(onPower), name: .NSProcessInfoPowerStateDidChange, object: nil)
        for n in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            ws.addObserver(self, selector: #selector(onPause), name: n, object: nil)
        }
        for n in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            ws.addObserver(self, selector: #selector(onResume), name: n, object: nil)
        }
        dn.addObserver(self, selector: #selector(onPause), name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        dn.addObserver(self, selector: #selector(onResume), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
    }

    @objc private func onScreen() { rebuildWindows(); syncPlayback() }
    @objc private func onPower() { DispatchQueue.main.async { self.syncPlayback() } }
    @objc private func onPause() { DispatchQueue.main.async { self.systemInactive = true; self.syncPlayback() } }
    @objc private func onResume() {
        DispatchQueue.main.async {
            self.systemInactive = false
            if let v = self.activeVideoURL, self.looper?.status == .failed || self.player.currentItem?.status == .failed {
                self.playVideo(at: v)
                return
            }
            self.rebuildWindows()
            self.syncPlayback()
        }
    }

    @objc private func openPreviewWindow() {
        NSApp.activate()
        if let ctrl = previewController {
            syncPreview()
            ctrl.window?.makeKeyAndOrderFront(nil)
            return
        }
        let ctrl = WallpaperPreviewController(
            activeURL: currentSourceURL, activePlayableURL: activeVideoURL,
            fillMode: fillMode, playbackRate: playbackRate
        )
        ctrl.onApplyWallpaper = { [weak self] url, gravity in
            guard let self else { return }
            let fillChanged = self.fillMode != gravity
            if fillChanged {
                self.fillMode = gravity
                UserDefaults.standard.set(gravity.rawValue, forKey: "fillMode")
            }
            if url.standardizedFileURL == self.currentSourceURL?.standardizedFileURL {
                if fillChanged { self.rebuildWindows(); self.refreshMenu(); self.syncPreview() }
            } else {
                self.loadWallpaper(from: url, persist: true)
            }
        }
        ctrl.onClose = { [weak self] in self?.previewController = nil }
        previewController = ctrl
        ctrl.showWindow(nil)
        ctrl.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func togglePlayPause() { userPaused.toggle(); syncPlayback() }
    @objc private func selectFillMode(_ s: NSMenuItem) {
        guard let raw = s.representedObject as? String else { return }
        fillMode = AVLayerVideoGravity(rawValue: raw)
        UserDefaults.standard.set(raw, forKey: "fillMode")
        rebuildWindows(); refreshMenu(); syncPreview()
    }
    @objc private func selectSpeed(_ s: NSMenuItem) {
        guard let num = s.representedObject as? NSNumber else { return }
        playbackRate = num.floatValue
        UserDefaults.standard.set(playbackRate, forKey: "playbackRate")
        player.defaultRate = playbackRate
        syncPlayback(); syncPreview()
    }
    @objc private func chooseWallpaper() {
        NSApp.activate()
        let p = MediaSupport.makeOpenPanel(title: "选择动态壁纸", directories: false, initialDir: currentSourceURL?.deletingLastPathComponent())
        if p.runModal() == .OK, let url = p.url { loadWallpaper(from: url, persist: true) }
    }
    @objc private func toggleLowPower() {
        pauseOnLowPower.toggle()
        UserDefaults.standard.set(pauseOnLowPower, forKey: "pauseOnLowPower")
        syncPlayback()
    }
    @objc private func toggleLogin() { LaunchAgentManager.setEnabled(!LaunchAgentManager.isEnabled); refreshMenu() }
    @objc private func revealInFinder() { if let u = currentSourceURL ?? activeVideoURL { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
    @objc private func quitApp() { NSApp.terminate(nil) }

    private func showAlert(_ title: String, _ msg: String) {
        NSApp.activate()
        let a = NSAlert()
        a.messageText = title
        a.informativeText = msg
        a.alertStyle = .warning
        a.runModal()
    }
}
