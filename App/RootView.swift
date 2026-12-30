import SwiftUI
import AVKit
import AVFoundation

struct RootView: View {
    @State private var input = "https://ldncctvcpudbyte.volcfcdn.com/ldncctvcpud/udrmldcctv1_1/index.m3u8?BR=ud"
    @State private var sources: [LiveSource] = []
    @State private var reports: [UUID: [RequestMode: ProbeReport]] = [:]
    @State private var mode: RequestMode = .direct
    @State private var selected: LiveSource?
    @State private var player: AVPlayer?
    @State private var playerNote = ""
    @State private var busy = false
    @State private var status = "贴一个 m3u8 直接播；贴 m3u 列表会铺开成一台台。"
    @State private var progress = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Color.white.opacity(0.12))
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let player {
                        videoCard(player)
                    }
                    modeRow
                    actionRow
                    if sources.isEmpty {
                        tipCard
                    } else {
                        channelList
                    }
                }
                .padding(14)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .onAppear { Forwarder.shared.start() }
    }

    // MARK: - 顶部

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("直播探针")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                Text(Forwarder.shared.isRunning ? "代理 \(Forwarder.shared.port)" : "代理未起")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
            }
            HStack(spacing: 8) {
                TextField("m3u8 或 m3u 地址", text: $input)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background(Color.white.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button(busy ? "…" : "打开") { open() }
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.orange)
                    .foregroundStyle(.black)
                    .clipShape(Capsule())
                    .disabled(busy)
            }
            Text(status)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
            if !progress.isEmpty {
                Text(progress)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    // MARK: - 播放

    private func videoCard(_ player: AVPlayer) -> some View {
        let w = max(200, UIScreen.main.bounds.width - 28)
        return VStack(alignment: .leading, spacing: 8) {
            VideoSurface(player: player)
                .frame(width: w, height: w * 9.0 / 16.0)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            if !playerNote.isEmpty {
                Text(playerNote)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 三种方式

    private var modeRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("取源方式")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
            HStack(spacing: 8) {
                ForEach(RequestMode.allCases) { m in
                    Button {
                        mode = m
                    } label: {
                        Text(m.rawValue)
                            .font(.system(size: 12, weight: mode == m ? .semibold : .regular))
                            .foregroundStyle(mode == m ? .black : .white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(mode == m ? Color.orange : Color.white.opacity(0.12))
                            .clipShape(Capsule())
                    }
                }
            }
            Text(mode.explanation)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            Button("测这个台的三种方式") { compareSelected() }
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.14))
                .foregroundStyle(.white)
                .clipShape(Capsule())
                .disabled(busy || selected == nil)
            Button("全部按当前方式体检") { probeAll() }
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.14))
                .foregroundStyle(.white)
                .clipShape(Capsule())
                .disabled(busy || sources.isEmpty)
        }
    }

    private var tipCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("怎么用")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
            Text("· 贴一个 .m3u8（或带 ?BR=ud 的单档地址）→ 直接开播，下面能看到有没有视频轨\n· 贴一个 .m3u 列表 → 铺成一台台，挨个点\n· 每台会记三种方式的结论：直连 / 私有头 / 本机代理，哪条通一眼就看出来")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - 台列表

    private var channelList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("共 \(sources.count) 个台")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
            ForEach(sources) { item in
                channelRow(item)
            }
        }
    }

    private func channelRow(_ item: LiveSource) -> some View {
        let result = reports[item.id]?[mode]
        return Button {
            selected = item
            play(item, mode: mode)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(item.url)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.4))
                        .lineLimit(1)
                    if let result {
                        Text(result.summary)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(result.ok ? Color.green : Color.red.opacity(0.9))
                            .lineLimit(2)
                    }
                    if selected?.id == item.id, let set = reports[item.id] {
                        HStack(spacing: 6) {
                            ForEach(RequestMode.allCases) { m in
                                Text("\(m.rawValue)：\(set[m]?.ok == true ? "✅" : "❌")")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                        }
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: selected?.id == item.id ? "play.circle.fill" : "play.circle")
                    .font(.system(size: 18))
                    .foregroundStyle(.orange)
            }
            .padding(10)
            .background(selected?.id == item.id ? Color.orange.opacity(0.16) : Color.white.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 行为

    private func open() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), !text.isEmpty else {
            status = "这个地址不太对"
            return
        }
        busy = true
        reports = [:]
        sources = []
        selected = nil
        player?.pause()
        player = nil

        Task {
            var got: [LiveSource]?
            if text.lowercased().contains(".m3u") && !text.lowercased().contains(".m3u8") {
                got = await fetchPlaylist(url)
            } else if text.lowercased().contains(".m3u8") {
                got = nil
            } else {
                got = await fetchPlaylist(url)
            }

            if let list = got, !list.isEmpty {
                await MainActor.run {
                    sources = list
                    status = "读出来 \(list.count) 个台，点一个就能播，也可以整体体检"
                    busy = false
                }
            } else {
                let single = LiveSource(name: "单个源", url: text)
                await MainActor.run {
                    sources = [single]
                    selected = single
                    status = got == nil ? "按单个 m3u8 处理，直接开播" : "列表里没解析出台，按单个源处理"
                    busy = false
                    play(single, mode: mode)
                }
            }
        }
    }

    private func fetchPlaylist(_ url: URL) async -> [LiveSource]? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("AptvPlayer-UA", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let text = String(data: data, encoding: .utf8),
              SourceParser.looksLikePlaylist(text) else { return nil }
        let list = SourceParser.parse(text, base: url)
        return list.isEmpty ? nil : list
    }

    private func play(_ item: LiveSource, mode: RequestMode) {
        player?.pause()
        player = nil
        playerNote = ""
        guard let asset = Prober.makeAsset(source: item, mode: mode) else {
            playerNote = "地址拼不出来"
            return
        }
        let item2 = AVPlayerItem(asset: asset)
        let p = AVPlayer(playerItem: item2)
        p.isMuted = false
        player = p
        p.play()

        Task {
            for step in 1...6 {
                try? await Task.sleep(nanoseconds: UInt64(step) * 900_000_000)
                if player !== p { return }
                let note: String?
                switch item2.status {
                case .readyToPlay:
                    let size = item2.presentationSize
                    note = "播放器状态：readyToPlay · \(Int(size.width))×\(Int(size.height)) · 轨 \(item2.tracks.count)"
                case .failed:
                    note = "播放器状态：failed · \(item2.error?.localizedDescription ?? "未知")"
                case .unknown:
                    note = "播放器状态：还在转（第 \(step) 次检查）"
                @unknown default:
                    note = nil
                }
                if let note { await MainActor.run { playerNote = note } }
                if item2.status == .readyToPlay || item2.status == .failed { return }
            }
        }
    }

    private func compareSelected() {
        guard let target = selected else { return }
        busy = true
        Task {
            var set: [RequestMode: ProbeReport] = reports[target.id] ?? [:]
            for m in RequestMode.allCases {
                await MainActor.run { progress = "测 \(target.name) · \(m.rawValue)…" }
                let r = await Prober.probe(target, mode: m)
                set[m] = r
                await MainActor.run { reports[target.id] = set }
            }
            await MainActor.run {
                progress = ""
                busy = false
                status = "三种方式都测完了，看那一行三个 ✅❌"
            }
        }
    }

    private func probeAll() {
        busy = true
        Task {
            for (index, item) in sources.enumerated() {
                await MainActor.run { progress = "\(index + 1)/\(sources.count) · \(item.name)" }
                let r = await Prober.probe(item, mode: mode, timeout: 12)
                await MainActor.run {
                    var set = reports[item.id] ?? [:]
                    set[mode] = r
                    reports[item.id] = set
                }
            }
            let okCount = sources.filter { reports[$0.id]?[mode]?.ok == true }.count
            await MainActor.run {
                progress = ""
                busy = false
                status = "\(mode.rawValue) 体检完：\(okCount)/\(sources.count) 能出画面"
            }
        }
    }
}

struct VideoSurface: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player
        vc.showsPlaybackControls = true
        vc.videoGravity = .resizeAspect
        vc.view.backgroundColor = .black
        vc.updatesNowPlayingInfoCenter = false
        return vc
    }

    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        if vc.player !== player { vc.player = player }
    }
}
