import AppKit
import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum AppConfig {
    static let bundleID = Bundle.main.bundleIdentifier ?? "com.zephyrfan.livewallpaper"
    static var cacheDir: URL { userDir(.cachesDirectory) }
    static var supportDir: URL { userDir(.applicationSupportDirectory) }
    static var launchAgentURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/LaunchAgents/com.zephyrfan.livewallpaper.plist")
    }

    private static func userDir(_ dir: FileManager.SearchPathDirectory) -> URL {
        (FileManager.default.urls(for: dir, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory()))
            .appendingPathComponent(bundleID, isDirectory: true)
    }
}

enum MediaSupport {
    static func isVideo(_ url: URL) -> Bool {
        switch url.pathExtension.lowercased() {
        case "mov", "mp4", "m4v": return true
        default: return false
        }
    }

    static func isAnimatedImage(_ url: URL) -> Bool {
        switch url.pathExtension.lowercased() {
        case "webp", "gif": return true
        default: return false
        }
    }

    static func isSupported(_ url: URL) -> Bool { isVideo(url) || isAnimatedImage(url) }

    static func noAnim(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    static func configurePlayer(_ player: AVQueuePlayer, rate: Float) {
        player.isMuted = true
        player.volume = 0
        player.actionAtItemEnd = .none
        player.automaticallyWaitsToMinimizeStalling = false
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.defaultRate = rate
    }

    static func makeOpenPanel(title: String, directories: Bool, initialDir: URL?) -> NSOpenPanel {
        let p = NSOpenPanel()
        p.title = title
        p.canChooseFiles = !directories
        p.canChooseDirectories = directories
        p.allowsMultipleSelection = false
        if !directories {
            p.message = "支持 .mov / .mp4 / .m4v 视频或动态 .webp / .gif 图片"
            p.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .webP, .gif, .movie]
        }
        if let dir = initialDir, FileManager.default.fileExists(atPath: dir.path) {
            p.directoryURL = dir
        }
        return p
    }

    static func cachedVideoURL(for sourceURL: URL) -> URL {
        let attrs = try? FileManager.default.attributesOfItem(atPath: sourceURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = Int64((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
        return AppConfig.cacheDir.appendingPathComponent("\(sourceURL.deletingPathExtension().lastPathComponent)-\(size)-\(mtime).mov")
    }

    static func stageActiveVideo(from videoURL: URL) -> URL {
        let fm = FileManager.default, dir = AppConfig.supportDir
        if videoURL.standardizedFileURL.deletingLastPathComponent() == dir.standardizedFileURL { return videoURL }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let ext = videoURL.pathExtension.isEmpty ? "mov" : videoURL.pathExtension.lowercased()
            let target = dir.appendingPathComponent("active.\(ext)")
            (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))?
                .filter { $0.lastPathComponent.hasPrefix("active.") }
                .forEach { try? fm.removeItem(at: $0) }
            try fm.copyItem(at: videoURL, to: target)
            return target
        } catch {
            return videoURL
        }
    }

    static func pruneCache(keeping limit: Int = 3, excluding keepURL: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: AppConfig.cacheDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        let movs = files
            .filter { $0.pathExtension.lowercased() == "mov" && $0.path != keepURL.path }
            .sorted {
                let d1 = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let d2 = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return d1 > d2
            }
        let allowed = max(0, limit - 1)
        if movs.count > allowed { movs[allowed...].forEach { try? fm.removeItem(at: $0) } }
    }

    static func frameDelay(source: CGImageSource, index: Int) -> Double {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return 1.0 / 15.0
        }
        if let webp = props[kCGImagePropertyWebPDictionary] as? [CFString: Any] {
            if let d = webp[kCGImagePropertyWebPUnclampedDelayTime] as? Double, d > 0.005 { return d }
            if let d = webp[kCGImagePropertyWebPDelayTime] as? Double, d > 0.005 { return d }
        }
        if let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            if let d = gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double, d > 0.005 { return d }
            if let d = gif[kCGImagePropertyGIFDelayTime] as? Double, d > 0.005 { return d }
        }
        return 1.0 / 15.0
    }

    static func animatedInfo(for url: URL, sizeText: String) -> String? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let count = CGImageSourceGetCount(src)
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let w = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        var dur = 0.0
        for i in 0..<count { dur += frameDelay(source: src, index: i) }
        return String(format: "%d × %d · %.0f fps · %.1fs · %@", w, h, dur > 0 ? Double(count) / dur : 0, dur, sizeText)
    }

    static func convertAnimatedToMOV(inputURL: URL, outputURL: URL) throws {
        guard let src = CGImageSourceCreateWithURL(inputURL as CFURL, nil) else {
            throw fail("无法打开文件：\(inputURL.lastPathComponent)")
        }
        let count = CGImageSourceGetCount(src)
        guard count > 1 else { throw fail("该图片仅包含 \(count) 帧，请选择动态图片或视频") }
        guard let first = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw fail("解码首帧失败") }

        let width = max(2, first.width & ~1), height = max(2, first.height & ~1)
        let delays = (0..<count).map { frameDelay(source: src, index: $0) }
        let totalSec = delays.reduce(0, +), avg = totalSec / Double(count)
        let roundedFPS = max(1, Int((1.0 / avg).rounded()))
        let constFPS = delays.allSatisfy { abs($0 - avg) <= 0.004 }
            && abs((Double(count) / Double(roundedFPS)) - totalSec) <= 0.05

        let fm = FileManager.default, dir = outputURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(".\(outputURL.lastPathComponent).tmp-\(UUID().uuidString).mov")
        defer { try? fm.removeItem(at: tmp) }

        let writer = try AVAssetWriter(outputURL: tmp, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(6_000_000, min(18_000_000, width * height * 8)),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: constFPS ? roundedFPS : 15,
                AVVideoAllowFrameReorderingKey: false,
            ],
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        input.expectsMediaDataInRealTime = false

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ])
        guard writer.canAdd(input) else { throw fail("无法添加视频轨道") }
        writer.add(input)
        guard writer.startWriting() else { throw fail(writer.error?.localizedDescription ?? "startWriting 失败") }
        writer.startSession(atSourceTime: .zero)

        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bmp = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let rect = CGRect(x: 0, y: 0, width: width, height: height)

        var elapsed = 0.0
        for i in 0..<count {
            let pts = constFPS
                ? CMTime(value: CMTimeValue(i), timescale: CMTimeScale(roundedFPS))
                : CMTime(value: CMTimeValue((elapsed * 1000).rounded()), timescale: 1000)
            elapsed += delays[i]

            var err: Error?
            autoreleasepool {
                guard let img = (i == 0 ? first : CGImageSourceCreateImageAtIndex(src, i, nil)) else {
                    err = fail("解码第 \(i) 帧失败"); return
                }
                while !input.isReadyForMoreMediaData {
                    if writer.status == .failed || writer.status == .cancelled {
                        err = fail(writer.error?.localizedDescription ?? "写入中断"); return
                    }
                    Thread.sleep(forTimeInterval: 0.005)
                }
                var pb: CVPixelBuffer?
                guard let pool = adaptor.pixelBufferPool,
                      CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pb) == kCVReturnSuccess,
                      let buf = pb else {
                    err = fail("创建 PixelBuffer 失败"); return
                }
                CVPixelBufferLockBaseAddress(buf, [])
                defer { CVPixelBufferUnlockBaseAddress(buf, []) }
                guard let base = CVPixelBufferGetBaseAddress(buf),
                      let ctx = CGContext(data: base, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: CVPixelBufferGetBytesPerRow(buf), space: cs, bitmapInfo: bmp) else {
                    err = fail("创建绘图上下文失败"); return
                }
                ctx.interpolationQuality = .high
                ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
                ctx.fill(rect)
                ctx.draw(img, in: rect)
                if !adaptor.append(buf, withPresentationTime: pts) {
                    err = fail(writer.error?.localizedDescription ?? "写入第 \(i) 帧失败")
                }
            }
            if let err { writer.cancelWriting(); throw err }
        }

        let end = constFPS
            ? CMTime(value: CMTimeValue(count), timescale: CMTimeScale(roundedFPS))
            : CMTime(value: CMTimeValue((elapsed * 1000).rounded()), timescale: 1000)
        input.markAsFinished()
        writer.endSession(atSourceTime: end)
        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        sem.wait()
        guard writer.status == .completed else { throw fail(writer.error?.localizedDescription ?? "编码未完成") }

        if fm.fileExists(atPath: outputURL.path) { try fm.removeItem(at: outputURL) }
        try fm.moveItem(at: tmp, to: outputURL)
    }

    private static func fail(_ msg: String) -> NSError {
        NSError(domain: AppConfig.bundleID, code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
    }
}
