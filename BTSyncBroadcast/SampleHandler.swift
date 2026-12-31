import ReplayKit

/// 系統「螢幕直播」的接收端。只處理 App 的聲音，畫面和麥克風都丟掉。
final class SampleHandler: RPBroadcastSampleHandler {
    @MainActor private var host: BroadcastHost?

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        DispatchQueue.main.async {
            let host = BroadcastHost()
            host.onFailure = { [weak self] error in
                self?.finishBroadcastWithError(error)
            }
            host.start(roomName: "直播-\(Int.random(in: 1000...9999))")
            self.host = host
        }
    }

    override func broadcastFinished() {
        DispatchQueue.main.async {
            self.host?.stop()
            self.host = nil
        }
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .audioApp,
              let format = CMSampleBufferGetFormatDescription(sampleBuffer),
              let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              description.mFormatID == kAudioFormatLinearPCM,
              let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }

        var data = Data(count: CMBlockBufferGetDataLength(block))
        let status = data.withUnsafeMutableBytes { bytes -> OSStatus in
            guard let base = bytes.baseAddress else { return -1 }
            return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: base)
        }
        guard status == kCMBlockBufferNoErr else { return }

        let flags = description.mFormatFlags
        let layout = PCMLayout(channels: Int(description.mChannelsPerFrame),
                               bitsPerSample: Int(description.mBitsPerChannel),
                               isFloat: flags & kAudioFormatFlagIsFloat != 0,
                               isBigEndian: flags & kAudioFormatFlagIsBigEndian != 0,
                               isInterleaved: flags & kAudioFormatFlagIsNonInterleaved == 0)
        guard let converted = layout.toInt16(data), !converted.pcm.isEmpty else { return }

        let sampleRate = Int(description.mSampleRate)
        let capturedAt = LocalClock.now()
        DispatchQueue.main.async {
            self.host?.broadcast(pcm: converted.pcm, sampleRate: sampleRate,
                                 channels: converted.channels, capturedAt: capturedAt)
        }
    }
}
