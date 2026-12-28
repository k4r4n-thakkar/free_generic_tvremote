import AVFoundation
import AudioToolbox
import Foundation

final class OpusAudioDecoder {
    private var converter: AudioConverterRef?
    private let outputFormat: AVAudioFormat
    private var packet = Data()
    private var packetConsumed = false
    private var packetPointer: UnsafeRawPointer?

    init() throws {
        var input = AudioStreamBasicDescription(
            mSampleRate: 48_000,
            mFormatID: kAudioFormatOpus,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: 960,
            mBytesPerFrame: 0,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 0,
            mReserved: 0
        )
        guard let outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 48_000,
            channels: 2,
            interleaved: false
        ) else {
            throw PrivateListeningError.audioUnavailable
        }
        self.outputFormat = outputFormat
        var output = outputFormat.streamDescription.pointee
        var created: AudioConverterRef?
        let status = AudioConverterNew(&input, &output, &created)
        guard status == noErr, let created else {
            throw PrivateListeningError.audioUnavailable
        }
        converter = created
    }

    deinit {
        if let converter {
            AudioConverterDispose(converter)
        }
    }

    func decode(_ opusPacket: Data) -> AVAudioPCMBuffer? {
        guard let converter, !opusPacket.isEmpty else { return nil }
        packet = opusPacket
        packetConsumed = false

        let maxFrames: AVAudioFrameCount = 5_760
        guard let buffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: maxFrames) else {
            return nil
        }

        var produced: AVAudioFrameCount = maxFrames
        let status = packet.withUnsafeBytes { raw -> OSStatus in
            packetPointer = raw.baseAddress
            defer { packetPointer = nil }
            return AudioConverterFillComplexBuffer(
            converter,
            { _, ioNumberDataPackets, ioData, outPacketDescription, userData in
                let decoder = Unmanaged<OpusAudioDecoder>.fromOpaque(userData!).takeUnretainedValue()
                return decoder.fill(ioNumberDataPackets, ioData, outPacketDescription)
            },
            Unmanaged.passUnretained(self).toOpaque(),
            &produced,
            buffer.mutableAudioBufferList,
            nil
            )
        }
        guard status == noErr, produced > 0 else { return nil }
        buffer.frameLength = produced
        return buffer
    }

    private func fill(
        _ ioNumberDataPackets: UnsafeMutablePointer<UInt32>,
        _ ioData: UnsafeMutablePointer<AudioBufferList>,
        _ outPacketDescription: UnsafeMutablePointer<UnsafeMutablePointer<AudioStreamPacketDescription>?>?
    ) -> OSStatus {
        if packetConsumed || packet.isEmpty {
            ioNumberDataPackets.pointee = 0
            return noErr
        }
        packetConsumed = true
        ioData.pointee.mNumberBuffers = 1
        ioData.pointee.mBuffers.mNumberChannels = 2
        ioData.pointee.mBuffers.mDataByteSize = UInt32(packet.count)
        ioData.pointee.mBuffers.mData = UnsafeMutableRawPointer(mutating: packetPointer)
        ioNumberDataPackets.pointee = 1
        if let outPacketDescription {
            packetDescription.mStartOffset = 0
            packetDescription.mVariableFramesInPacket = 0
            packetDescription.mDataByteSize = UInt32(packet.count)
            outPacketDescription.pointee = packetDescriptionPointer
        }
        return noErr
    }

    private var packetDescription = AudioStreamPacketDescription()
    private var packetDescriptionPointer: UnsafeMutablePointer<AudioStreamPacketDescription> {
        withUnsafeMutablePointer(to: &packetDescription) { $0 }
    }
}

enum PrivateListeningError: LocalizedError {
    case missingLocalAddress
    case socketFailed
    case televisionRejected
    case audioUnavailable
    case timedOut

    var errorDescription: String? {
        switch self {
        case .missingLocalAddress:
            return "Could not find this phone’s Wi-Fi address."
        case .socketFailed:
            return "Could not open the audio connection to the TV."
        case .televisionRejected:
            return "The TV did not start private listening."
        case .audioUnavailable:
            return "This phone could not start audio playback."
        case .timedOut:
            return "The TV did not send audio. Keep the phone and TV on the same Wi-Fi and try again."
        }
    }
}
