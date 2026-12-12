import Foundation
import VideoToolbox
import CoreMedia

/// Codifica quadros da tela em H.264 (hardware) e entrega pacotes em formato Annex B,
/// com SPS/PPS antes de cada keyframe (o que o WebCodecs do navegador espera).
final class H264Encoder {
    struct Packet {
        let isKey: Bool
        let orientation: UInt8
        let ptsMicros: Double
        let data: Data
    }

    var onPacket: ((Packet) -> Void)?

    private let bitrate: Int
    private var session: VTCompressionSession?
    private var width: Int32 = 0
    private var height: Int32 = 0
    private let lock = NSLock()
    private var wantsKeyframe = true

    init(bitrate: Int) {
        self.bitrate = bitrate
    }

    func requestKeyframe() {
        lock.lock(); wantsKeyframe = true; lock.unlock()
    }

    private func takeKeyframeRequest() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let v = wantsKeyframe
        wantsKeyframe = false
        return v
    }

    func encode(_ pixelBuffer: CVPixelBuffer, pts: CMTime, orientation: UInt8) {
        let w = Int32(CVPixelBufferGetWidth(pixelBuffer))
        let h = Int32(CVPixelBufferGetHeight(pixelBuffer))
        if session == nil || w != width || h != height {
            rebuild(width: w, height: h)
        }
        guard let session = session else { return }

        var frameProps: CFDictionary?
        if takeKeyframeRequest() {
            frameProps = [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary
        }

        VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: pts,
            duration: .invalid,
            frameProperties: frameProps,
            infoFlagsOut: nil
        ) { [weak self] status, _, sampleBuffer in
            guard status == noErr, let sampleBuffer = sampleBuffer else { return }
            self?.handleOutput(sampleBuffer, orientation: orientation)
        }
    }

    func stop() {
        if let s = session {
            VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(s)
        }
        session = nil
    }

    private func rebuild(width: Int32, height: Int32) {
        stop()
        self.width = width
        self.height = height

        var s: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil,
            width: width,
            height: height,
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &s
        )
        guard status == noErr, let session = s else { return }

        func set(_ key: CFString, _ value: CFTypeRef) {
            VTSessionSetProperty(session, key: key, value: value)
        }
        set(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        set(kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_High_AutoLevel)
        set(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
        set(kVTCompressionPropertyKey_AverageBitRate, NSNumber(value: bitrate))
        set(kVTCompressionPropertyKey_DataRateLimits, [NSNumber(value: bitrate / 8 * 2), NSNumber(value: 1)] as CFArray)
        set(kVTCompressionPropertyKey_ExpectedFrameRate, NSNumber(value: 30))
        set(kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, NSNumber(value: 2))
        VTCompressionSessionPrepareToEncodeFrames(session)

        self.session = session
        requestKeyframe()
    }

    private func handleOutput(_ sb: CMSampleBuffer, orientation: UInt8) {
        guard CMSampleBufferDataIsReady(sb), let block = CMSampleBufferGetDataBuffer(sb) else { return }

        var isKey = true
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[CFString: Any]],
           let first = attachments.first {
            isKey = !((first[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false)
        }

        let startCode: [UInt8] = [0, 0, 0, 1]
        var out = Data()

        if isKey, let format = CMSampleBufferGetFormatDescription(sb) {
            var count = 0
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                format, parameterSetIndex: 0,
                parameterSetPointerOut: nil, parameterSetSizeOut: nil,
                parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil
            )
            for i in 0..<count {
                var ptr: UnsafePointer<UInt8>?
                var size = 0
                let r = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    format, parameterSetIndex: i,
                    parameterSetPointerOut: &ptr, parameterSetSizeOut: &size,
                    parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil
                )
                if r == noErr, let ptr = ptr {
                    out.append(contentsOf: startCode)
                    out.append(ptr, count: size)
                }
            }
        }

        var totalLength = 0
        var dataPointer: UnsafeMutablePointer<CChar>?
        let status = CMBlockBufferGetDataPointer(
            block, atOffset: 0, lengthAtOffsetOut: nil,
            totalLengthOut: &totalLength, dataPointerOut: &dataPointer
        )
        guard status == kCMBlockBufferNoErr, let base = dataPointer else { return }

        base.withMemoryRebound(to: UInt8.self, capacity: totalLength) { p in
            var offset = 0
            // Converte o prefixo de tamanho (4 bytes) de cada NAL em start code.
            while offset + 4 <= totalLength {
                let length = Int(p[offset]) << 24 | Int(p[offset + 1]) << 16 | Int(p[offset + 2]) << 8 | Int(p[offset + 3])
                offset += 4
                guard length > 0, offset + length <= totalLength else { break }
                out.append(contentsOf: startCode)
                out.append(p + offset, count: length)
                offset += length
            }
        }

        let pts = CMSampleBufferGetPresentationTimeStamp(sb)
        let micros = (CMTimeGetSeconds(pts) * 1_000_000).rounded()
        onPacket?(Packet(isKey: isKey, orientation: orientation, ptsMicros: micros, data: out))
    }
}
