import Foundation
import Network

/// 本机小代理：播放器只能播「不带请求头」的地址，而很多直播源必须要 UA / Referer。
/// 这里在 127.0.0.1 起一个极小的 HTTP 服务，播放器向它要数据，它再带着这些头去要真货。
/// m3u8 里的分片地址会被改写成同样走代理，保证分片也带上头。
final class Forwarder {
    static let shared = Forwarder()

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "liveplayer.forwarder")
    private(set) var port: Int = 0

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    var isRunning: Bool { port > 0 }

    func start() {
        guard listener == nil else { return }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let l = try NWListener(using: params, on: .any)
            l.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                if case .ready = state, let p = l.port?.rawValue {
                    self.port = Int(p)
                }
            }
            l.newConnectionHandler = { [weak self] conn in
                self?.accept(conn)
            }
            l.start(queue: queue)
            listener = l
        } catch {
            port = 0
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        port = 0
    }

    /// 把原地址包成走代理的本地地址
    func proxied(_ source: LiveSource) -> String? {
        guard port > 0 else { return nil }
        return proxyURL(source.url, userAgent: source.userAgent, referer: source.referer)
    }

    private func proxyURL(_ absolute: String, userAgent: String?, referer: String?) -> String? {
        guard port > 0 else { return nil }
        var comps = URLComponents()
        comps.scheme = "http"
        comps.host = "127.0.0.1"
        comps.port = port
        comps.path = "/p"
        comps.queryItems = [
            URLQueryItem(name: "u", value: Self.encode(absolute)),
            URLQueryItem(name: "ua", value: Self.encode(userAgent ?? "")),
            URLQueryItem(name: "rf", value: Self.encode(referer ?? ""))
        ]
        return comps.url?.absoluteString
    }

    static func encode(_ text: String) -> String {
        let data = Data(text.utf8).base64EncodedString()
        return data.replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ text: String) -> String? {
        var s = text.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        guard let data = Data(base64Encoded: s) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - 极简 HTTP 服务

    private func accept(_ conn: NWConnection) {
        conn.start(queue: queue)
        readHead(conn, collected: Data())
    }

    private func readHead(_ conn: NWConnection, collected: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 128 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { conn.cancel(); return }
            var buf = collected
            if let data { buf.append(data) }
            if let sep = buf.range(of: Data("\r\n\r\n".utf8)) {
                let headData = buf[buf.startIndex..<sep.lowerBound]
                let head = String(decoding: headData, as: UTF8.self)
                self.handle(conn, head: head)
                return
            }
            if isComplete || error != nil || buf.count > 200_000 {
                conn.cancel()
                return
            }
            self.readHead(conn, collected: buf)
        }
    }

    private func handle(_ conn: NWConnection, head: String) {
        guard let firstLine = head.components(separatedBy: "\r\n").first else {
            send(conn, status: 400, type: "text/plain", body: Data("bad".utf8))
            return
        }
        let parts = firstLine.components(separatedBy: " ")
        guard parts.count >= 2 else {
            send(conn, status: 400, type: "text/plain", body: Data("bad".utf8))
            return
        }
        let method = parts[0].uppercased()
        let target = parts[1]

        guard let comps = URLComponents(string: "http://127.0.0.1" + target),
              let items = comps.queryItems,
              let rawURL = items.first(where: { $0.name == "u" })?.value,
              let decoded = Self.decode(rawURL),
              let realURL = URL(string: decoded) else {
            send(conn, status: 404, type: "text/plain", body: Data("missing target".utf8))
            return
        }

        let ua = items.first(where: { $0.name == "ua" })?.value.flatMap { Self.decode($0) } ?? ""
        let rf = items.first(where: { $0.name == "rf" })?.value.flatMap { Self.decode($0) } ?? ""

        var request = URLRequest(url: realURL)
        request.httpMethod = method == "HEAD" ? "HEAD" : "GET"
        if !ua.isEmpty { request.setValue(ua, forHTTPHeaderField: "User-Agent") }
        if !rf.isEmpty { request.setValue(rf, forHTTPHeaderField: "Referer") }
        request.setValue("*/*", forHTTPHeaderField: "Accept")

        session.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            if let error {
                self.send(conn, status: 502, type: "text/plain", body: Data("上游失败：\(error.localizedDescription)".utf8))
                return
            }
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 502
            let mime = (http?.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            let payload = data ?? Data()

            let isPlaylist = mime.contains("mpegurl") || mime.contains("m3u")
                || payload.range(of: Data("#EXTM3U".utf8)) != nil

            if method == "HEAD" {
                self.send(conn, status: status,
                          type: isPlaylist ? "application/vnd.apple.mpegurl" : (mime.isEmpty ? "video/mp2t" : mime),
                          body: Data(), headOnly: true)
                return
            }

            if isPlaylist, let text = String(data: payload, encoding: .utf8) {
                let rewritten = self.rewritePlaylist(text, base: realURL, userAgent: ua, referer: rf)
                self.send(conn, status: 200, type: "application/vnd.apple.mpegurl",
                          body: Data(rewritten.utf8))
            } else {
                self.send(conn, status: status,
                          type: mime.isEmpty ? "video/mp2t" : mime,
                          body: payload)
            }
        }.resume()
    }

    /// 把 m3u8 里的分片 / 子清单 / 密钥地址都换成走本代理
    private func rewritePlaylist(_ text: String, base: URL, userAgent: String, referer: String) -> String {
        var out: [String] = []
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { out.append(raw); continue }

            if line.hasPrefix("#") {
                if line.contains("URI=\"") {
                    out.append(rewriteURIAttribute(line, base: base, userAgent: userAgent, referer: referer))
                } else {
                    out.append(raw)
                }
                continue
            }

            if let abs = Self.absolute(line, base: base), let local = proxyURL(abs, userAgent: userAgent, referer: referer) {
                out.append(local)
            } else {
                out.append(raw)
            }
        }
        return out.joined(separator: "\n")
    }

    private func rewriteURIAttribute(_ line: String, base: URL, userAgent: String, referer: String) -> String {
        guard let keyRange = line.range(of: "URI=\"") else { return line }
        let start = keyRange.upperBound
        guard let end = line[start...].firstIndex(of: "\"") else { return line }
        let uri = String(line[start..<end])
        guard let abs = Self.absolute(uri, base: base), let local = proxyURL(abs, userAgent: userAgent, referer: referer) else {
            return line
        }
        return line.replacingOccurrences(of: "URI=\"\(uri)\"", with: "URI=\"\(local)\"")
    }

    private static func absolute(_ raw: String, base: URL) -> String? {
        if raw.lowercased().hasPrefix("http://") || raw.lowercased().hasPrefix("https://") { return raw }
        if raw.hasPrefix("//") { return (base.scheme ?? "https") + ":" + raw }
        if raw.hasPrefix("/") {
            return (base.scheme ?? "https") + "://" + (base.host ?? "") + raw
        }
        return base.deletingLastPathComponent().appendingPathComponent(raw).absoluteString
    }

    private func send(_ conn: NWConnection, status: Int, type: String, body: Data, headOnly: Bool = false) {
        var head = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "ERROR")\r\n"
        head += "Content-Type: \(type)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Access-Control-Allow-Origin: *\r\n"
        head += "Connection: close\r\n\r\n"
        var payload = Data(head.utf8)
        if !headOnly { payload.append(body) }
        conn.send(content: payload, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }
}
