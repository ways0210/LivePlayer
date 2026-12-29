import Foundation
import AVFoundation

struct ProbeReport {
    var ok: Bool = false
    var videoTracks: Int = 0
    var audioTracks: Int = 0
    var width: Int = 0
    var height: Int = 0
    var fps: Double = 0
    var codecs: String = "-"
    var seconds: Double = 0
    var message: String = ""
    var requestURL: String = "-"

    var summary: String {
        if ok {
            return "✅ \(width)×\(height) · \(String(format: "%.0f", fps))fps · \(codecs) · \(String(format: "%.1f", seconds))s"
        }
        return "❌ \(message)"
    }
}

enum Prober {

    static func makeAsset(source: LiveSource, mode: RequestMode) -> AVURLAsset? {
        switch mode {
        case .direct:
            guard let url = URL(string: source.url) else { return nil }
            return AVURLAsset(url: url)

        case .headerKey:
            guard let url = URL(string: source.url) else { return nil }
            var headers: [String: String] = ["Accept": "*/*"]
            if let ua = source.userAgent, !ua.isEmpty { headers["User-Agent"] = ua }
            if let rf = source.referer, !rf.isEmpty { headers["Referer"] = rf }
            // 私有 key：自签 ipa 能用，App Store 不能用
            let options: [String: Any] = ["AVURLAssetHTTPHeaderFieldsKey": headers]
            return AVURLAsset(url: url, options: options)

        case .proxy:
            Forwarder.shared.start()
            guard let local = Forwarder.shared.proxied(source), let url = URL(string: local) else { return nil }
            return AVURLAsset(url: url)
        }
    }

    static func probe(_ source: LiveSource, mode: RequestMode, timeout: Double = 15) async -> ProbeReport {
        await withTaskGroup(of: ProbeReport?.self) { group in
            group.addTask { await work(source, mode: mode) }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                return nil as ProbeReport?
            }
            var result: ProbeReport?
            for await item in group {
                if let item { result = item }
                break
            }
            group.cancelAll()
            if let r = result { return r }
            var t = ProbeReport()
            t.message = "超过 \(Int(timeout)) 秒没有任何回应"
            return t
        }
    }

    private static func work(_ source: LiveSource, mode: RequestMode) async -> ProbeReport {
        let start = Date()
        var report = ProbeReport()
        guard let asset = makeAsset(source: source, mode: mode) else {
            report.message = "地址不合法"
            return report
        }
        report.requestURL = asset.url.absoluteString

        do {
            let playable = try await asset.load(.isPlayable)
            guard playable else {
                report.seconds = Date().timeIntervalSince(start)
                report.message = "这份清单播不了（isPlayable = false）"
                return report
            }

            let videos = try await asset.loadTracks(withMediaType: .video)
            let audios = try await asset.loadTracks(withMediaType: .audio)
            report.videoTracks = videos.count
            report.audioTracks = audios.count

            if let track = videos.first {
                let size = try await track.load(.naturalSize)
                let fps = try await track.load(.nominalFrameRate)
                let formats = try await track.load(.formatDescriptions)
                report.width = Int(size.width)
                report.height = Int(size.height)
                report.fps = Double(fps)
                if let desc = formats.first {
                    report.codecs = Self.codecName(desc)
                }
            }

            report.seconds = Date().timeIntervalSince(start)
            if videos.isEmpty {
                report.message = audios.isEmpty
                    ? "一个流都没有，清单是空的或者拉不到分片"
                    : "只有音频轨，没有视频轨（这就是只出声不出画面）"
                return report
            }
            report.ok = true
            report.message = "有画面"
            return report
        } catch {
            report.seconds = Date().timeIntervalSince(start)
            report.message = shorthand(error.localizedDescription)
            return report
        }
    }

    private static func codecName(_ desc: CMFormatDescription) -> String {
        let code = CMFormatDescriptionGetMediaSubType(desc)
        let bytes = [UInt8((code >> 24) & 0xff), UInt8((code >> 16) & 0xff),
                     UInt8((code >> 8) & 0xff), UInt8(code & 0xff)]
        let name = String(bytes: bytes, encoding: .ascii) ?? "?"
        return name.trimmingCharacters(in: .whitespaces)
    }

    private static func shorthand(_ text: String) -> String {
        if text.contains("Cannot Open") || text.contains("cannot be opened") {
            return "播放器打不开这个地址（多半是 403/404 或者被拦了）"
        }
        if text.contains("timed out") || text.contains("Timeout") {
            return "请求超时，源站没响应"
        }
        return text
    }
}
