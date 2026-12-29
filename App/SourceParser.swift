import Foundation

/// 一个台：名字 + 地址 + 这个源自己要求的请求头
struct LiveSource: Identifiable, Hashable {
    let id: UUID
    var name: String
    var url: String
    var userAgent: String?
    var referer: String?
    var group: String?

    init(name: String, url: String, userAgent: String? = nil, referer: String? = nil, group: String? = nil) {
        self.id = UUID()
        self.name = name
        self.url = url
        self.userAgent = userAgent
        self.referer = referer
        self.group = group
    }
}

enum SourceParser {

    static func looksLikePlaylist(_ text: String) -> Bool {
        let head = text.prefix(400).lowercased()
        return head.contains("#extm3u") || head.contains("#extinf")
    }

    /// 解析 m3u / m3u8 播放列表。base 用来把相对路径补成绝对地址。
    static func parse(_ text: String, base: URL?) -> [LiveSource] {
        var out: [LiveSource] = []
        var pendingName: String?
        var pendingUA: String?
        var pendingRef: String?
        var pendingGroup: String?

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if line.hasPrefix("#") {
                // 属性写在 #EXTINF 行尾：http-user-agent="xxx" / http-referrer="xxx"
                if line.hasPrefix("#EXTINF") {
                    pendingName = parseTitle(line)
                    pendingUA = attr(line, "http-user-agent") ?? pendingUA
                    pendingRef = attr(line, "http-referrer") ?? pendingRef
                } else if line.hasPrefix("#EXTVLCOPT") {
                    let l = line.lowercased()
                    if l.contains("user-agent") {
                        pendingUA = value(after: "=", in: line)
                    } else if l.contains("referrer") || l.contains("referer") {
                        pendingRef = value(after: "=", in: line)
                    }
                } else if line.hasPrefix("#EXTGRP:") {
                    pendingGroup = String(line.dropFirst("#EXTGRP:".count)).trimmingCharacters(in: .whitespaces)
                } else if line.hasPrefix("#EXT-X-SUB-URL") {
                    // 订阅套订阅：记个名字就好，不递归
                    continue
                }
                continue
            }

            // 非 # 行 = 地址
            guard let absolute = absolutize(line, base: base) else { continue }
            let lower = absolute.lowercased()
            guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { continue }

            let name = (pendingName?.isEmpty == false ? pendingName! : "台 \(out.count + 1)")
            out.append(LiveSource(name: name,
                                  url: absolute,
                                  userAgent: pendingUA,
                                  referer: pendingRef,
                                  group: pendingGroup))
            pendingName = nil
            pendingUA = nil
            pendingRef = nil
            pendingGroup = nil
        }
        return out
    }

    private static func parseTitle(_ line: String) -> String? {
        // #EXTINF:-1 tvg-id="x" tvg-name="CCTV1" group-title="央视",CCTV-1 综合
        guard let comma = lastCommaOutsideQuotes(line) else { return nil }
        let tail = String(line[line.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
        return tail.isEmpty ? nil : tail
    }

    private static func lastCommaOutsideQuotes(_ s: String) -> String.Index? {
        var inQuote = false
        var result: String.Index?
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c == "\"" { inQuote.toggle() }
            if c == "," && !inQuote { result = i }
            i = s.index(after: i)
        }
        return result
    }

    private static func attr(_ line: String, _ key: String) -> String? {
        guard let range = line.range(of: key + "=\"") else { return nil }
        let start = range.upperBound
        guard let end = line[start...].firstIndex(of: "\"") else { return nil }
        let v = String(line[start..<end]).trimmingCharacters(in: .whitespaces)
        return v.isEmpty ? nil : v
    }

    private static func value(after mark: String, in line: String) -> String? {
        guard let r = line.range(of: mark) else { return nil }
        let v = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        return v.isEmpty ? nil : v
    }

    private static func absolutize(_ raw: String, base: URL?) -> String? {
        if raw.lowercased().hasPrefix("http://") || raw.lowercased().hasPrefix("https://") {
            return raw
        }
        guard let base else { return nil }
        if raw.hasPrefix("//") {
            return (base.scheme ?? "https") + ":" + raw
        }
        if raw.hasPrefix("/") {
            var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
            comps?.path = ""
            comps?.query = nil
            if let host = comps {
                return (host.scheme ?? "https") + "://" + (host.host ?? "") + raw
            }
            return nil
        }
        // 相对路径
        let dir = base.deletingLastPathComponent()
        return dir.appendingPathComponent(raw).absoluteString
    }
}
