import Foundation
import AVFoundation
import CoreMedia
import VideoToolbox

/// Hardware-accelerated H.264 / H.265 video decoder using VideoToolbox + AVSampleBufferDisplayLayer.
public final class VideoDecoder: @unchecked Sendable {
    public let displayLayer: AVSampleBufferDisplayLayer

    private let decodeQueue = DispatchQueue(label: "com.remothp.videodecoder", qos: .userInteractive)
    private var codec: ScrcpyVideoCodec = .h264
    private var formatDescription: CMVideoFormatDescription?
    private var decompressionSession: VTDecompressionSession?
    private var lastDimensions: CGSize = .zero
    private var waitingForKeyFrame: Bool = true
    private var cachedVPS: [Data] = []
    private var cachedSPS: [Data] = []
    private var cachedPPS: [Data] = []

    /// Called on the main queue whenever the video dimensions change (initial stream or device rotation).
    public var onVideoSizeChanged: ((CGSize) -> Void)?

    public init() {
        let layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = CGColor.black
        self.displayLayer = layer
    }

    public func configure(codec: ScrcpyVideoCodec, initialSize: CGSize) {
        decodeQueue.async { [weak self] in
            guard let self else { return }
            self.codec = codec
            self.formatDescription = nil
            self.invalidateVTSession()
            self.cachedVPS.removeAll()
            self.cachedSPS.removeAll()
            self.cachedPPS.removeAll()
            self.waitingForKeyFrame = true
            self.lastDimensions = initialSize

            self.displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true)
            if initialSize.width > 0, initialSize.height > 0 {
                DispatchQueue.main.async {
                    self.onVideoSizeChanged?(initialSize)
                }
            }
        }
    }

    public func reset() {
        decodeQueue.async { [weak self] in
            guard let self else { return }
            self.formatDescription = nil
            self.invalidateVTSession()
            self.cachedVPS.removeAll()
            self.cachedSPS.removeAll()
            self.cachedPPS.removeAll()
            self.waitingForKeyFrame = true
            self.lastDimensions = .zero
            self.displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true)
        }
    }

    /// Processes a single video packet from scrcpy-server.
    public func decode(packet: ScrcpyVideoPacket) {
        decodeQueue.async { [weak self] in
            self?.processPacket(packet)
        }
    }

    private func processPacket(_ packet: ScrcpyVideoPacket) {
        let nalUnits = AnnexBParser.splitNALUnits(packet.payload)
        guard !nalUnits.isEmpty else { return }

        let detectedKeyFrame = packet.isKeyFrame || containsIDR(nalUnits)

        // Always inspect parameter sets when flagged config, not initialized yet, or on keyframes
        if packet.isConfig || formatDescription == nil || detectedKeyFrame {
            updateFormatDescriptionIfPossible(from: nalUnits)
        }

        guard let formatDesc = formatDescription else { return }

        let vclUnits = AnnexBParser.filterVCLUnits(nalUnits, codec: codec)
        guard !vclUnits.isEmpty else { return }

        if waitingForKeyFrame {
            if detectedKeyFrame {
                waitingForKeyFrame = false
            } else {
                return
            }
        }

        let avccData = AnnexBParser.packLengthPrefixed(vclUnits)
        guard let sampleBuffer = createSampleBuffer(
            avccData: avccData,
            formatDescription: formatDesc,
            ptsMicroseconds: packet.ptsMicroseconds,
            isKeyFrame: detectedKeyFrame
        ) else {
            return
        }

        enqueueSampleBuffer(sampleBuffer, isKeyFrame: detectedKeyFrame)
    }

    private func containsIDR(_ nalUnits: [Data]) -> Bool {
        for nal in nalUnits {
            guard let first = nal.first else { continue }
            switch codec {
            case .h264:
                if (first & 0x1F) == 5 { return true } // IDR slice
            case .h265:
                let t = (first >> 1) & 0x3F
                if t == 19 || t == 20 { return true } // IDR_W_RADL / IDR_N_LP
            }
        }
        return false
    }

    private func updateFormatDescriptionIfPossible(from nalUnits: [Data]) {
        var sawParam = false
        for nal in nalUnits {
            guard let first = nal.first else { continue }
            switch codec {
            case .h264:
                let t = first & 0x1F
                if t == 7 { cachedSPS = [nal]; sawParam = true }
                else if t == 8 { cachedPPS = [nal]; sawParam = true }
            case .h265:
                let t = (first >> 1) & 0x3F
                if t == 32 { cachedVPS = [nal]; sawParam = true }
                else if t == 33 { cachedSPS = [nal]; sawParam = true }
                else if t == 34 { cachedPPS = [nal]; sawParam = true }
            }
        }
        guard sawParam else { return }

        let combined = cachedVPS + cachedSPS + cachedPPS
        let newDesc: CMVideoFormatDescription?
        switch codec {
        case .h264:
            newDesc = AnnexBParser.makeH264FormatDescription(from: combined)
        case .h265:
            newDesc = AnnexBParser.makeH265FormatDescription(from: combined)
        }

        guard let validDesc = newDesc else { return }
        self.formatDescription = validDesc
        self.prepareHardwareDecompressionSession(for: validDesc)

        let presDims = CMVideoFormatDescriptionGetPresentationDimensions(
            validDesc,
            usePixelAspectRatio: true,
            useCleanAperture: true
        )
        let newSize = CGSize(width: round(presDims.width), height: round(presDims.height))
        if newSize.width > 0, newSize.height > 0, newSize != lastDimensions {
            let hadPrevious = lastDimensions.width > 0 && lastDimensions.height > 0
            lastDimensions = newSize
            if hadPrevious {
                displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: false)
                waitingForKeyFrame = true
            }
            DispatchQueue.main.async { [weak self] in
                self?.onVideoSizeChanged?(newSize)
            }
        }
    }

    /// Initializes a hardware-accelerated VTDecompressionSession to validate VideoToolbox pipeline capability.
    private func prepareHardwareDecompressionSession(for formatDesc: CMVideoFormatDescription) {
        invalidateVTSession()
        let decoderSpec: [CFString: Any] = [
            kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: kCFBooleanTrue!
        ]
        let pixelBufferAttrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferMetalCompatibilityKey: kCFBooleanTrue!
        ]
        var session: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: formatDesc,
            decoderSpecification: decoderSpec as CFDictionary,
            imageBufferAttributes: pixelBufferAttrs as CFDictionary,
            outputCallback: nil,
            decompressionSessionOut: &session
        )
        if status == noErr, let session {
            VTSessionSetProperty(session, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
            self.decompressionSession = session
        }
    }

    private func invalidateVTSession() {
        if let session = decompressionSession {
            VTDecompressionSessionInvalidate(session)
            decompressionSession = nil
        }
    }

    private func createSampleBuffer(
        avccData: Data,
        formatDescription: CMVideoFormatDescription,
        ptsMicroseconds: UInt64,
        isKeyFrame: Bool
    ) -> CMSampleBuffer? {
        let dataCount = avccData.count
        var blockBuffer: CMBlockBuffer?
        let createStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: dataCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: dataCount,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard createStatus == kCMBlockBufferNoErr, let blockBuffer else { return nil }

        let replaceStatus = avccData.withUnsafeBytes { rawBuf -> OSStatus in
            guard let base = rawBuf.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(
                with: base,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: dataCount
            )
        }
        guard replaceStatus == kCMBlockBufferNoErr else { return nil }

        var sampleSize = dataCount
        let pts = CMTime(value: Int64(ptsMicroseconds), timescale: 1_000_000)
        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )

        var sampleBuffer: CMSampleBuffer?
        let sampleStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDescription,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard sampleStatus == noErr, let sampleBuffer else { return nil }

        // Display immediately with zero presentation buffer lag
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true) {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
            if !isKeyFrame {
                CFDictionarySetValue(
                    dict,
                    Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(),
                    Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
                )
            }
        }

        return sampleBuffer
    }

    private func enqueueSampleBuffer(_ sampleBuffer: CMSampleBuffer, isKeyFrame: Bool) {
        let renderer = displayLayer.sampleBufferRenderer
        if renderer.status == .failed {
            renderer.flush(removingDisplayedImage: false)
            waitingForKeyFrame = true
            return
        }
        if isKeyFrame || renderer.isReadyForMoreMediaData {
            renderer.enqueue(sampleBuffer)
        }
    }
}
