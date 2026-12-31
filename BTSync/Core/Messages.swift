import Foundation

public struct TrackInfo: Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var fileExtension: String

    public init(id: UUID = UUID(), name: String, fileExtension: String) {
        self.id = id
        self.name = name
        self.fileExtension = fileExtension
    }

    /// 副檔名來自網路，只保留英數字，避免被拿來組出奇怪的檔案路徑。
    public var safeFileExtension: String {
        let cleaned = fileExtension.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return cleaned.isEmpty ? "audio" : String(cleaned.prefix(5))
    }
}

/// 主機宣告的播放狀態：在主機時鐘 `anchorTime` 那一刻，喇叭應該正好播到 `position` 秒。
public struct PlaybackState: Codable, Equatable, Sendable {
    public var trackID: UUID
    public var isPlaying: Bool
    public var position: Double
    public var anchorTime: Double

    public init(trackID: UUID, isPlaying: Bool, position: Double, anchorTime: Double) {
        self.trackID = trackID
        self.isPlaying = isPlaying
        self.position = position
        self.anchorTime = anchorTime
    }

    public func position(atHostTime time: Double) -> Double {
        isPlaying ? position + max(0, time - anchorTime) : position
    }
}

public enum Message: Codable, Equatable, Sendable {
    // 成員 → 主機
    case ping(sentAt: Double)
    case join(name: String)
    case loaded(trackID: UUID)
    // 主機 → 成員
    case pong(sentAt: Double, hostTime: Double)
    case track(TrackInfo)   // 緊接著一個 blob frame 放音檔內容
    case state(PlaybackState)
}
