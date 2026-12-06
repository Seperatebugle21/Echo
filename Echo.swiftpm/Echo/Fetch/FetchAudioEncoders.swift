import AudioToolbox
import AVFoundation
import CoreMedia
import Foundation

/// AAC and ALAC (M4A) and FLAC output for Fetch. MP3 stays with LAME in
/// FetchAudioProcessor.
enum FetchAudioEncoders {

    struct Tags: Sendable {
        let title: String
        let artist: String
        let album: String?
        let artwork: Data?
        /// Plain or LRC lyrics to store in the file.
        var lyrics: String? = nil
    }

    enum EncoderError: LocalizedError {
        case noAudioTrack
        case cannotRead(String)
        case cannotWrite(String)

        var errorDescription: String? {
            switch self {
            case .noAudioTrack: return "The downloaded file does not contain an audio track."
            case .cannotRead(let detail): return "Audio decoding failed: \(detail)"
            case .cannotWrite(let detail): return "Echo could not write the audio file: \(detail)"
            }
        }
    }

    /// The first audio track's stream description, or nil when it cannot be read.
    static func probe(_ url: URL) async -> FetchSourceAudio? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let description = try? await track.load(.formatDescriptions).first,
              let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee
        else { return nil }
        return FetchSourceAudio(basic)
    }

    // MARK: - M4A (AAC, ALAC)

    static func encodeM4A(
        source: URL,
        destination: URL,
        format: FetchFormat,
        bitrate: Int,
        sourceAudio: FetchSourceAudio?,
        tags: Tags,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let lossless = format == .alac
        let sampleRate = lossless ? (sourceAudio?.sampleRate ?? 44_100) : 44_100
        let channels = lossless ? (sourceAudio?.channels ?? 2) : 2
        let bitDepth = sourceAudio?.losslessBitDepth ?? 16

        let (asset, reader, output) = try await makeReader(source: source, sampleRate: sampleRate, channels: channels)
        let duration = max(CMTimeGetSeconds(try await asset.load(.duration)), 0.001)

        try? FileManager.default.removeItem(at: destination)
        let writer = try AVAssetWriter(outputURL: destination, fileType: .m4a)
        var settings: [String: Any] = [
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels
        ]
        if lossless {
            settings[AVFormatIDKey] = kAudioFormatAppleLossless
            settings[AVEncoderBitDepthHintKey] = bitDepth
        } else {
            settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
            settings[AVEncoderBitRateKey] = bitrate * 1000
        }
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw EncoderError.cannotWrite("audio input") }
        writer.add(input)
        writer.metadata = m4aMetadata(tags)

        guard reader.startReading() else {
            throw EncoderError.cannotRead(reader.error?.localizedDescription ?? "AVAssetReader could not start.")
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw EncoderError.cannotWrite(writer.error?.localizedDescription ?? "start")
        }
        writer.startSession(atSourceTime: .zero)

        let state = PumpState()
        let queue = DispatchQueue(label: "com.echomusic.fetch.m4a")
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            input.requestMediaDataWhenReady(on: queue) {
                guard !state.finished else { return }
                while input.isReadyForMoreMediaData {
                    guard let buffer = output.copyNextSampleBuffer() else {
                        state.finished = true
                        input.markAsFinished()
                        if reader.status == .failed {
                            continuation.resume(throwing: EncoderError.cannotRead(reader.error?.localizedDescription ?? "unknown"))
                        } else {
                            continuation.resume()
                        }
                        return
                    }
                    let time = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(buffer))
                    if time.isFinite { progress(0.15 + min(time / duration, 1) * 0.8) }
                    if !input.append(buffer) {
                        state.finished = true
                        reader.cancelReading()
                        input.markAsFinished()
                        continuation.resume(throwing: EncoderError.cannotWrite(writer.error?.localizedDescription ?? "append"))
                        return
                    }
                }
            }
        }

        await writer.finishWriting()
        guard writer.status == .completed else {
            throw EncoderError.cannotWrite(writer.error?.localizedDescription ?? "finish")
        }
        progress(0.96)
    }

    private final class PumpState: @unchecked Sendable {
        var finished = false
    }

    private static func m4aMetadata(_ tags: Tags) -> [AVMetadataItem] {
        func item(_ identifier: AVMetadataIdentifier, _ value: NSCopying & NSObjectProtocol, dataType: String? = nil) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value
            if let dataType { item.dataType = dataType }
            return item
        }
        var items = [
            item(.iTunesMetadataSongName, tags.title as NSString),
            item(.iTunesMetadataArtist, tags.artist as NSString)
        ]
        if let album = tags.album, !album.isEmpty {
            items.append(item(.iTunesMetadataAlbum, album as NSString))
        }
        if let artwork = tags.artwork, !artwork.isEmpty {
            let type = FetchArtwork.isPNG(artwork) ? kCMMetadataBaseDataType_PNG : kCMMetadataBaseDataType_JPEG
            items.append(item(.iTunesMetadataCoverArt, artwork as NSData, dataType: type as String))
        }
        if let lyrics = tags.lyrics, !lyrics.isEmpty {
            items.append(item(.iTunesMetadataLyrics, lyrics as NSString))
        }
        return items
    }

    // MARK: - FLAC

    static func encodeFLAC(
        source: URL,
        destination: URL,
        sourceAudio: FetchSourceAudio,
        tags: Tags,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let sampleRate = sourceAudio.sampleRate
        let channels = sourceAudio.channels
        let bitDepth = sourceAudio.losslessBitDepth ?? 16

        let (asset, reader, output) = try await makeReader(source: source, sampleRate: sampleRate, channels: channels)
        let duration = max(CMTimeGetSeconds(try await asset.load(.duration)), 0.001)

        var fileFormat = AudioStreamBasicDescription()
        fileFormat.mFormatID = kAudioFormatFLAC
        fileFormat.mSampleRate = sampleRate
        fileFormat.mChannelsPerFrame = UInt32(channels)
        fileFormat.mFormatFlags = AudioFormatFlags(bitDepth == 24 ? kAppleLosslessFormatFlag_24BitSourceData : kAppleLosslessFormatFlag_16BitSourceData)
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        AudioFormatGetProperty(kAudioFormatProperty_FormatInfo, 0, nil, &size, &fileFormat)

        try? FileManager.default.removeItem(at: destination)
        var fileRef: ExtAudioFileRef?
        var status = ExtAudioFileCreateWithURL(destination as CFURL, kAudioFileFLACType, &fileFormat, nil,
                                               AudioFileFlags.eraseFile.rawValue, &fileRef)
        guard status == noErr, let file = fileRef else { throw EncoderError.cannotWrite("FLAC file (\(status))") }

        var clientFormat = floatFormat(sampleRate: sampleRate, channels: channels)
        status = ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat,
                                         UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &clientFormat)
        guard status == noErr else {
            ExtAudioFileDispose(file)
            throw EncoderError.cannotWrite("FLAC input format (\(status))")
        }

        guard reader.startReading() else {
            ExtAudioFileDispose(file)
            throw EncoderError.cannotRead(reader.error?.localizedDescription ?? "AVAssetReader could not start.")
        }

        var writeError: OSStatus = noErr
        while reader.status == .reading, writeError == noErr {
            let more: Bool = autoreleasepool {
                guard let buffer = output.copyNextSampleBuffer() else { return false }
                let frames = UInt32(CMSampleBufferGetNumSamples(buffer))
                var blockBuffer: CMBlockBuffer?
                var list = AudioBufferList()
                let result = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
                    buffer, bufferListSizeNeededOut: nil, bufferListOut: &list,
                    bufferListSize: MemoryLayout<AudioBufferList>.size,
                    blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
                    flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
                    blockBufferOut: &blockBuffer)
                if result != noErr {
                    writeError = result
                } else if frames > 0 {
                    writeError = ExtAudioFileWrite(file, frames, &list)
                }
                let time = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(buffer))
                if time.isFinite { progress(0.15 + min(time / duration, 1) * 0.75) }
                return true
            }
            if !more { break }
        }
        let closeStatus = ExtAudioFileDispose(file)

        if writeError != noErr {
            reader.cancelReading()
            throw EncoderError.cannotWrite("FLAC (\(writeError))")
        }
        if reader.status == .failed {
            throw EncoderError.cannotRead(reader.error?.localizedDescription ?? "unknown")
        }
        guard closeStatus == noErr else { throw EncoderError.cannotWrite("FLAC close (\(closeStatus))") }

        progress(0.92)
        let encoded = try Data(contentsOf: destination)
        guard let tagged = FLACTags.tagged(encoded, title: tags.title, artist: tags.artist,
                                           album: tags.album, artwork: tags.artwork,
                                           lyrics: tags.lyrics) else {
            throw EncoderError.cannotWrite("FLAC tags")
        }
        try tagged.write(to: destination, options: .atomic)
        progress(0.96)
    }

    // MARK: - Reading

    private static func floatFormat(sampleRate: Double, channels: Int) -> AudioStreamBasicDescription {
        let bytesPerFrame = UInt32(4 * channels)
        return AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: bytesPerFrame,
            mFramesPerPacket: 1,
            mBytesPerFrame: bytesPerFrame,
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32,
            mReserved: 0)
    }

    /// Interleaved 32-bit float PCM: exact for 16- and 24-bit sources, so the
    /// lossless formats keep every bit.
    private static func makeReader(source: URL, sampleRate: Double, channels: Int) async throws
        -> (AVURLAsset, AVAssetReader, AVAssetReaderTrackOutput) {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw EncoderError.noAudioTrack
        }
        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw EncoderError.cannotRead(error.localizedDescription)
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw EncoderError.cannotRead("PCM output") }
        reader.add(output)
        return (asset, reader, output)
    }
}
