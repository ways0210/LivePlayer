import Foundation
import AVFoundation

/// 拿地址的三种姿势，正好对着「APTV 能播、这里不能播」的差别
enum RequestMode: String, CaseIterable, Identifiable {
    case direct = "直连"
    case headerKey = "私有头"
    case proxy = "本机代理"

    var id: String { rawValue }

    var explanation: String {
        switch self {
        case .direct: return "什么都不带，跟系统播放器默认一样"
        case .headerKey: return "用 AVURLAssetHTTPHeaderFieldsKey 把 UA/Referer 塞进去（私有 key，自签能用）"
        case .proxy: return "走 127.0.0.1 小代理，由代理带 UA/Referer，m3u8 里的分片也改写过去"
        }
    }
}
