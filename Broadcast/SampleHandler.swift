import ReplayKit
import CoreImage
import ImageIO
import UIKit

final class SampleHandler: RPBroadcastSampleHandler {
    private let queue = DispatchQueue(label: "winter.capture")
    private let gate = NSLock()
    private var queued = false
    private let ci = CIContext(options: [.cacheIntermediates: false])
    private var ticket: [String: String] = [:]
    private var lastSample: TimeInterval = 0
    private var lastSent: TimeInterval = 0
    private var stableAt: TimeInterval = 0
    private var candidate: [UInt8] = []
    private var sent: [UInt8] = []
    private var uploading = false
    private var ended = false

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        guard let t = WinterCaptureSettings.read(), let token = t["token"], !token.isEmpty else { fail("请先在助手里准备屏幕共享；签名需保留共享容器权限。"); return }
        ticket = t
        post("capture-start", data: Data()) { ok in self.queue.async { if !ok { self.fail("助手未就绪，请打开助手后重试。") } } }
    }
    override func broadcastPaused() { queue.async { self.lastSample = Date().timeIntervalSince1970 } }
    override func broadcastResumed() { queue.async { self.candidate = []; self.sent = []; self.stableAt = 0 } }
    override func broadcastFinished() { queue.async { self.ended = true; self.post("capture-end", data: Data()) { _ in } } }
    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }
        gate.lock()
        guard !queued else { gate.unlock(); return }
        queued = true; gate.unlock()
        queue.async {
            defer { self.gate.lock(); self.queued = false; self.gate.unlock() }
            let now = Date().timeIntervalSince1970
            guard !self.ended, !self.uploading, now - self.lastSample > 1 else { return }
            guard let current = WinterCaptureSettings.read(), current["token"] == self.ticket["token"] else { self.fail("共享已结束。"); return }
            guard current["paused"] != "true" else { return }
            self.lastSample = now
            autoreleasepool {
                guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
                var image = CIImage(cvPixelBuffer: buffer)
                if let orientation = CMGetAttachment(sampleBuffer, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber { image = image.oriented(forExifOrientation: orientation.int32Value) }
                let size = image.extent.size
                guard size.width > 0 && size.height > 0 else { return }
                let tiny = image.transformed(by: CGAffineTransform(scaleX: 32 / size.width, y: 32 / size.height))
                var pixels = [UInt8](repeating: 0, count: 32 * 32 * 4)
                self.ci.render(tiny, toBitmap: &pixels, rowBytes: 128, bounds: CGRect(x: 0, y: 0, width: 32, height: 32), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
                if self.difference(pixels, self.candidate) > 0.035 { self.candidate = pixels; self.stableAt = now; return }
                guard now - self.stableAt >= 1.2, now - self.lastSent >= 12, self.difference(pixels, self.sent) > 0.045 else { return }
                let scale = min(1, 960 / max(size.width, size.height))
                let resized = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                guard let cg = self.ci.createCGImage(resized, from: resized.extent), let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.62), jpeg.count <= 650000 else { return }
                self.uploading = true; self.lastSent = now; self.sent = pixels
                self.post("frame", data: jpeg) { ok in self.queue.async { self.uploading = false; if !ok && WinterCaptureSettings.read()?["paused"] != "true" { self.fail("画面传递中断，请回助手检查连接。"); } } }
            }
        }
    }
    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 1 }
        return Double(zip(a,b).reduce(0) { $0 + abs(Int($1.0)-Int($1.1)) }) / Double(a.count * 255)
    }
    private func post(_ path: String, data: Data, done: @escaping (Bool) -> Void) {
        var r = URLRequest(url: URL(string: "http://127.0.0.1:27182/winter/" + path)!)
        r.httpMethod = "POST"; r.httpBody = data; r.timeoutInterval = 8
        r.setValue(ticket["token"], forHTTPHeaderField: "X-Winter-Capture-Token")
        r.setValue(ticket["id"], forHTTPHeaderField: "X-Winter-Session")
        r.setValue(UUID().uuidString, forHTTPHeaderField: "X-Winter-Frame")
        r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        URLSession.shared.dataTask(with: r) { _, response, error in done(error == nil && (response as? HTTPURLResponse)?.statusCode == 200) }.resume()
    }
    private func fail(_ text: String) { if ended { return }; ended = true; finishBroadcastWithError(NSError(domain: "Winter", code: 1, userInfo: [NSLocalizedDescriptionKey: text])) }
}
