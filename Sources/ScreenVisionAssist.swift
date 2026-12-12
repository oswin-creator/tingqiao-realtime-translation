import AppKit
import ApplicationServices
import CoreGraphics
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

struct ScreenFrameDiffer {
    var sensitivity: VisionSensitivity = .slideChange
    var minSendIntervalSeconds: Double = 1.5
    private(set) var previous: [UInt8]?
    private(set) var lastSent: Date?

    static func metrics(_ a: [UInt8], _ b: [UInt8]) -> (meanDiff: Double, changedRatio: Double) {
        guard a.count == b.count, !a.isEmpty else { return (1, 1) }
        var total = 0, changed = 0
        for (x, y) in zip(a, b) {
            let delta = abs(Int(x) - Int(y)); total += delta
            if delta > 20 { changed += 1 }
        }
        return (Double(total) / Double(a.count * 255), Double(changed) / Double(a.count))
    }
    mutating func shouldSend(_ pixels: [UInt8], at now: Date = Date()) -> Bool {
        if let lastSent, now.timeIntervalSince(lastSent) < minSendIntervalSeconds { return false }
        if let previous {
            let m = Self.metrics(previous, pixels)
            let thresholds: (Double, Double)
            switch sensitivity {
            case .precise: thresholds = (0.015, 0.008)
            case .slideChange: thresholds = (0.08, 0.032)
            case .majorChange: thresholds = (0.22, 0.085)
            }
            guard m.changedRatio >= thresholds.0 || m.meanDiff >= thresholds.1 else { return false }
        }
        previous = pixels; lastSent = now
        return true
    }
    static func grid(_ image: CGImage) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: 64 * 36)
        let ok = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: 64, height: 36, bitsPerComponent: 8,
                                          bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 36))
            return true
        }
        return ok ? pixels : nil
    }
}

enum ScreenVisionJPEG {
    static func encode(_ image: CGImage, maxHeight: Int = 480) -> Data? {
        let scale = min(1, Double(maxHeight) / Double(image.height))
        let width = max(1, Int(Double(image.width) * scale)), height = max(1, Int(Double(image.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let resized = context.makeImage() else { return nil }
        var last: Data?
        for quality in [0.72, 0.55, 0.40] {
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, resized, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return nil }
            last = data as Data
            if data.length <= 380 * 1024 { return last }
        }
        guard let last, last.count < 480 * 1024 else { return nil }
        return last
    }
}

@MainActor
final class ScreenVisionMonitor {
    private var timer: Timer?
    private var debounce: Task<Void, Never>?
    private var captureTask: Task<Void, Never>?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var generation = 0
    private var differ = ScreenFrameDiffer()
    private var onFrame: ((Data) -> Void)?
    private var onHint: ((String) -> Void)?

    func start(settings: AppSettings, onFrame: @escaping (Data) -> Void, onHint: @escaping (String) -> Void) {
        stop(); self.onFrame = onFrame; self.onHint = onHint
        differ = ScreenFrameDiffer(sensitivity: settings.visionSensitivity)
        guard CGPreflightScreenCaptureAccess() else { onHint("请在系统设置中允许屏幕录制，以使用画面辅助。 "); return }
        onHint("")
        let mode = settings.visionTriggerMode
        var canListen = true
        if mode != .scheduled {
            let mask: NSEvent.EventTypeMask = [.leftMouseUp, .rightMouseUp, .scrollWheel, .keyDown]
            canListen = AXIsProcessTrusted() && CGPreflightListenEventAccess()
            if canListen {
                globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
                    Task { @MainActor in self?.input() }
                }
                localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                    Task { @MainActor in self?.input() }; return event
                }
                canListen = globalMonitor != nil
            }
            if !canListen { onHint("未获得键鼠监听权限，已改为定时检测画面。") }
        }
        let interval = mode == .scheduled ? ([1.0, 2.0, 3.0, 5.0].contains(settings.visionIntervalSeconds) ? settings.visionIntervalSeconds : 2.0) : 4.5
        if mode != .inputTriggered || !canListen {
            timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.capture() }
            }
        }
        capture()
    }
    private func input() {
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }; self?.capture()
        }
    }
    private func capture() {
        guard captureTask == nil else { return }
        let current = generation
        captureTask = Task { [weak self] in
            defer { if let self, self.generation == current { self.captureTask = nil } }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard !Task.isCancelled, let display = content.displays.first else { return }
                let filter = SCContentFilter(display: display, excludingWindows: [])
                let config = SCStreamConfiguration(); config.width = display.width; config.height = display.height
                config.showsCursor = false
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                guard !Task.isCancelled, let self, self.generation == current, let grid = ScreenFrameDiffer.grid(image) else { return }
                var candidate = self.differ
                guard candidate.shouldSend(grid), let jpeg = ScreenVisionJPEG.encode(image) else { return }
                self.differ = candidate; self.onFrame?(jpeg)
            } catch {
                guard !Task.isCancelled, let self, self.generation == current else { return }
                self.onHint?("暂时无法获取画面，请检查屏幕录制权限。")
            }
        }
    }
    func stop() {
        generation += 1; timer?.invalidate(); timer = nil
        debounce?.cancel(); debounce = nil; captureTask?.cancel(); captureTask = nil
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }; globalMonitor = nil
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }; localMonitor = nil
        differ = ScreenFrameDiffer(); onFrame = nil; onHint = nil
    }
}
