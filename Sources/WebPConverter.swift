import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO

enum ConverterError: LocalizedError {
    case cannotOpenSource(URL)
    case notAnimated(Int)
    case invalidFrame(Int)
    case writerFailed(String)

    var errorDescription: String? {
        switch self {
        case .cannotOpenSource(let url):
            return "无法打开文件：\(url.lastPathComponent)"
        case .notAnimated(let count):
            return "该图片仅包含 \(count) 帧，请选择动态图片或视频"
        case .invalidFrame(let idx):
            return "解码第 \(idx) 帧失败"
        case .writerFailed(let msg):
            return "视频编码失败：\(msg)"
        }
    }
}

enum AnimatedImageConverter {
    static func convertToMOV(inputURL: URL, outputURL: URL) throws {
        guard let source = CGImageSourceCreateWithURL(inputURL as CFURL, nil) else {
            throw ConverterError.cannotOpenSource(inputURL)
        }
        let frameCount = CGImageSourceGetCount(source)
        guard frameCount > 1 else {
            throw ConverterError.notAnimated(frameCount)
        }
        guard let firstImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ConverterError.invalidFrame(0)
        }

        // H.264 requires even dimensions
        let width = max(2, firstImage.width & ~1)
        let height = max(2, firstImage.height & ~1)

        var delays: [Double] = []
        delays.reserveCapacity(frameCount)
        for i in 0..<frameCount {
            delays.append(frameDelay(source: source, index: i))
        }

        let totalSeconds = delays.reduce(0, +)
        let avgDelay = totalSeconds / Double(frameCount)
        let isUniform = delays.allSatisfy { abs($0 - avgDelay) <= 0.004 }
        let roundedFPS = max(1, Int((1.0 / avgDelay).rounded()))
        let useConstantFPS = isUniform && abs((Double(frameCount) / Double(roundedFPS)) - totalSeconds) <= 0.05

        let fm = FileManager.default
        let parentDir = outputURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let tempURL = parentDir.appendingPathComponent(".\(outputURL.lastPathComponent).tmp-\(UUID().uuidString).mov")
        defer { try? fm.removeItem(at: tempURL) }

        let writer = try AVAssetWriter(outputURL: tempURL, fileType: .mov)
        let targetBitrate = max(6_000_000, min(18_000_000, width * height * 8))
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: targetBitrate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: useConstantFPS ? roundedFPS : 15,
                AVVideoAllowFrameReorderingKey: false,
            ],
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]

        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        writerInput.expectsMediaDataInRealTime = false

        let pixelBufferAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: pixelBufferAttrs
        )

        guard writer.canAdd(writerInput) else {
            throw ConverterError.writerFailed("无法添加视频轨道")
        }
        writer.add(writerInput)

        guard writer.startWriting() else {
            throw ConverterError.writerFailed(writer.error?.localizedDescription ?? "startWriting 失败")
        }
        writer.startSession(atSourceTime: .zero)

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let canvasRect = CGRect(x: 0, y: 0, width: width, height: height)

        var elapsedSeconds: Double = 0
        for i in 0..<frameCount {
            let presentationTime = useConstantFPS
                ? CMTime(value: CMTimeValue(i), timescale: CMTimeScale(roundedFPS))
                : CMTime(value: CMTimeValue((elapsedSeconds * 1000.0).rounded()), timescale: 1000)
            elapsedSeconds += delays[i]

            var appendError: Error?
            autoreleasepool {
                guard let cgImage = (i == 0 ? firstImage : CGImageSourceCreateImageAtIndex(source, i, nil)) else {
                    appendError = ConverterError.invalidFrame(i)
                    return
                }

                while !writerInput.isReadyForMoreMediaData {
                    if writer.status == .failed || writer.status == .cancelled {
                        appendError = ConverterError.writerFailed(writer.error?.localizedDescription ?? "写入中断")
                        return
                    }
                    Thread.sleep(forTimeInterval: 0.005)
                }

                guard let pool = adaptor.pixelBufferPool else {
                    appendError = ConverterError.writerFailed("无法获取 PixelBufferPool")
                    return
                }
                var pb: CVPixelBuffer?
                let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pb)
                guard status == kCVReturnSuccess, let pixelBuffer = pb else {
                    appendError = ConverterError.writerFailed("创建 PixelBuffer 失败 (\(status))")
                    return
                }

                CVPixelBufferLockBaseAddress(pixelBuffer, [])
                defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

                guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer),
                      let ctx = CGContext(
                        data: baseAddress,
                        width: width,
                        height: height,
                        bitsPerComponent: 8,
                        bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                        space: colorSpace,
                        bitmapInfo: bitmapInfo
                      ) else {
                    appendError = ConverterError.writerFailed("创建绘图上下文失败")
                    return
                }

                ctx.interpolationQuality = .high
                ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
                ctx.fill(canvasRect)
                ctx.draw(cgImage, in: canvasRect)

                if !adaptor.append(pixelBuffer, withPresentationTime: presentationTime) {
                    appendError = ConverterError.writerFailed(writer.error?.localizedDescription ?? "写入第 \(i) 帧失败")
                }
            }

            if let err = appendError {
                writer.cancelWriting()
                throw err
            }
        }

        let endTime = useConstantFPS
            ? CMTime(value: CMTimeValue(frameCount), timescale: CMTimeScale(roundedFPS))
            : CMTime(value: CMTimeValue((elapsedSeconds * 1000.0).rounded()), timescale: 1000)

        writerInput.markAsFinished()
        writer.endSession(atSourceTime: endTime)

        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting { sem.signal() }
        sem.wait()

        guard writer.status == .completed else {
            throw ConverterError.writerFailed(writer.error?.localizedDescription ?? "finishWriting 未完成")
        }

        if fm.fileExists(atPath: outputURL.path) {
            try fm.removeItem(at: outputURL)
        }
        try fm.moveItem(at: tempURL, to: outputURL)
    }

    private static func frameDelay(source: CGImageSource, index: Int) -> Double {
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
}
