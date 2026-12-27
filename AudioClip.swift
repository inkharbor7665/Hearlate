// 从存档录音里截一段出来，发给别人听。不重新压缩，两小时的录音也是一下就好。

import AVFoundation

enum AudioClip {
    enum Failure: LocalizedError {
        case noAudio, badRange, failed
        var errorDescription: String? {
            switch self {
            case .noAudio: return L("这场会议没有留下录音")
            case .badRange: return L("这一段不在录音里")
            case .failed: return L("没有截出来，请检查磁盘空间")
            }
        }
    }

    /// 前后各多留半秒，免得吃掉字。写到 target，已有同名文件时换掉。返回实际截了多长。
    @discardableResult
    static func export(from source: URL, start: Double, end: Double, to target: URL) async throws -> Double {
        guard FileManager.default.fileExists(atPath: source.path) else { throw Failure.noAudio }
        let asset = AVURLAsset(url: source, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let total = try? await asset.load(.duration).seconds else { throw Failure.noAudio }
        let from = max(0, start - 0.5), until = min(total, end + 0.5)
        guard end > start, until - from > 0.1 else { throw Failure.badRange }
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { throw Failure.failed }
        // 先写到旁边，成功了再换上去，不留半截文件
        let draft = target.deletingLastPathComponent().appendingPathComponent(".clip-" + UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: draft) }
        session.outputURL = draft
        session.outputFileType = .m4a
        session.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 16000), end: CMTime(seconds: until, preferredTimescale: 16000))
        await session.export()
        guard session.status == .completed else {
            log("clip failed: \(session.error.map { errorCode($0) } ?? "unknown")")
            throw Failure.failed
        }
        if FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: draft)
        } else {
            try FileManager.default.moveItem(at: draft, to: target)
        }
        return until - from
    }

    /// 文件名写清是哪场会议的哪一段，例如「周会 12分34秒.m4a」。
    static func name(_ meeting: String, start: Double) -> String {
        let s = Int(start)
        let stamp = s >= 3600 ? L("{0}小时{1}分{2}秒", s / 3600, s / 60 % 60, s % 60) : L("{0}分{1}秒", s / 60, s % 60)
        let clean = meeting.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return "\(clean.isEmpty ? L("会议") : String(clean.prefix(60))) \(stamp).m4a"
    }
}
