@preconcurrency import AVFoundation
import CoreMedia
import Foundation

enum AudioBufferCopy {
    static func makeFormatDescription(from format: AVAudioFormat) -> CMAudioFormatDescription? {
        var formatDescription: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: format.streamDescription,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDescription
        )
        guard status == noErr else { return nil }
        return formatDescription
    }

    static func makeSampleBuffer(
        from pcmBuffer: AVAudioPCMBuffer,
        presentationTime: CMTime,
        formatDescription: CMAudioFormatDescription? = nil
    ) -> CMSampleBuffer? {
        let frameCount = CMItemCount(pcmBuffer.frameLength)
        guard frameCount > 0,
              let resolvedDesc = formatDescription ?? makeFormatDescription(from: pcmBuffer.format)
        else {
            return nil
        }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(max(1, Int32(pcmBuffer.format.sampleRate.rounded())))),
            presentationTimeStamp: presentationTime,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        let createStatus = CMSampleBufferCreate(
            allocator: kCFAllocatorDefault,
            dataBuffer: nil,
            dataReady: false,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: resolvedDesc,
            sampleCount: frameCount,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard createStatus == noErr, let sampleBuffer else { return nil }
        let attachStatus = CMSampleBufferSetDataBufferFromAudioBufferList(
            sampleBuffer,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0,
            bufferList: pcmBuffer.audioBufferList
        )
        guard attachStatus == noErr else { return nil }
        return sampleBuffer
    }

    static func copyPCMBuffer(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard source.frameLength > 0,
              let copy = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength)
        else {
            return nil
        }
        copy.frameLength = source.frameLength
        let channelCount = Int(source.format.channelCount)
        let frameCount = Int(source.frameLength)
        let bufferCount = source.format.isInterleaved ? 1 : channelCount
        let samplesPerBuffer = source.format.isInterleaved ? frameCount * channelCount : frameCount

        switch source.format.commonFormat {
        case .pcmFormatFloat32:
            guard copyChannels(
                from: source.floatChannelData,
                to: copy.floatChannelData,
                bufferCount: bufferCount,
                byteCount: samplesPerBuffer * MemoryLayout<Float>.size
            ) else { return nil }
        case .pcmFormatInt16:
            guard copyChannels(
                from: source.int16ChannelData,
                to: copy.int16ChannelData,
                bufferCount: bufferCount,
                byteCount: samplesPerBuffer * MemoryLayout<Int16>.size
            ) else { return nil }
        case .pcmFormatInt32:
            guard copyChannels(
                from: source.int32ChannelData,
                to: copy.int32ChannelData,
                bufferCount: bufferCount,
                byteCount: samplesPerBuffer * MemoryLayout<Int32>.size
            ) else { return nil }
        case .pcmFormatFloat64, .otherFormat:
            return nil
        @unknown default:
            return nil
        }
        return copy
    }

    private static func copyChannels<Sample>(
        from src: UnsafePointer<UnsafeMutablePointer<Sample>>?,
        to dst: UnsafePointer<UnsafeMutablePointer<Sample>>?,
        bufferCount: Int,
        byteCount: Int
    ) -> Bool {
        guard let src, let dst else { return false }
        for index in 0 ..< bufferCount {
            memcpy(dst[index], src[index], byteCount)
        }
        return true
    }
}
