import CoreMedia
import VideoToolbox

/// H.264 Annex B para imagens, com o decodificador do aparelho.
final class VideoDecoder {
    private var format: CMVideoFormatDescription?
    private var session: VTDecompressionSession?
    private var parameters: [Data] = []

    /// Devolve false quando é preciso um quadro completo para continuar.
    func decode(_ data: Data, output: @escaping @Sendable (CVPixelBuffer) -> Void) -> Bool {
        var picture = Data()
        var found: [Data] = []
        for unit in Self.units(in: data) {
            guard let first = unit.first else { continue }
            switch first & 31 {
            case 7, 8: found.append(unit)
            case 1...5:
                withUnsafeBytes(of: UInt32(unit.count).bigEndian) { picture.append(contentsOf: $0) }
                picture.append(unit)
            default: break
            }
        }
        if found.count >= 2, found != parameters { configure(found) }
        guard !picture.isEmpty, let session, let sample = sample(picture) else { return false }
        let status = VTDecompressionSessionDecodeFrame(
            session, sampleBuffer: sample, flags: [._EnableAsynchronousDecompression, ._1xRealTimePlayback], infoFlagsOut: nil
        ) { status, _, image, _, _ in
            if status == noErr, let image { output(image) }
        }
        if status != noErr {
            reset()
            return false
        }
        return true
    }

    func reset() {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
        format = nil
        parameters = []
    }

    deinit { reset() }

    private func configure(_ sets: [Data]) {
        reset()
        // O SPS vem antes do PPS.
        let ordered = sets.sorted { ($0[$0.startIndex] & 31) < ($1[$1.startIndex] & 31) }.map { [UInt8]($0) }
        let pointers = ordered.map { bytes -> UnsafeMutablePointer<UInt8> in
            let copy = UnsafeMutablePointer<UInt8>.allocate(capacity: bytes.count)
            copy.initialize(from: bytes, count: bytes.count)
            return copy
        }
        defer { pointers.forEach { $0.deallocate() } }
        var description: CMFormatDescription?
        guard CMVideoFormatDescriptionCreateFromH264ParameterSets(
            allocator: nil, parameterSetCount: ordered.count, parameterSetPointers: pointers.map { UnsafePointer($0) },
            parameterSetSizes: ordered.map(\.count), nalUnitHeaderLength: 4, formatDescriptionOut: &description
        ) == noErr, let description else { return }
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any]()
        ]
        var created: VTDecompressionSession?
        guard VTDecompressionSessionCreate(
            allocator: nil, formatDescription: description, decoderSpecification: nil,
            imageBufferAttributes: attributes as CFDictionary, outputCallback: nil, decompressionSessionOut: &created
        ) == noErr, let created else { return }
        VTSessionSetProperty(created, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        format = description
        session = created
        parameters = sets
    }

    private func sample(_ picture: Data) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: picture.count, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: picture.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        ) == noErr, let block else { return nil }
        let copied = picture.withUnsafeBytes { bytes in
            CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: picture.count)
        }
        guard copied == noErr else { return nil }
        var sample: CMSampleBuffer?
        var size = picture.count
        CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0,
            sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample
        )
        return sample
    }

    /// Separa as unidades marcadas por 00 00 01.
    static func units(in data: Data) -> [Data] {
        let bytes = [UInt8](data)
        var starts: [Int] = []
        var index = 0
        while index + 2 < bytes.count {
            if bytes[index + 2] > 1 {
                index += 3
            } else if bytes[index] == 0, bytes[index + 1] == 0, bytes[index + 2] == 1 {
                starts.append(index + 3)
                index += 3
            } else {
                index += 1
            }
        }
        return starts.enumerated().compactMap { order, start in
            var end = order + 1 < starts.count ? starts[order + 1] - 3 : bytes.count
            // O zero antes do próximo marcador não faz parte da unidade.
            while end > start, bytes[end - 1] == 0 { end -= 1 }
            return end > start ? Data(bytes[start..<end]) : nil
        }
    }
}
