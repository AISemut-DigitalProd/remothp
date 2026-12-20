import Foundation
import CoreMedia

public enum AnnexBParser {
    /// Splits an Annex-B byte stream (`00 00 01` or `00 00 00 01` start codes) into raw NAL unit payloads (without start codes).
    public static func splitNALUnits(_ data: Data) -> [Data] {
        let bytes = [UInt8](data)
        let count = bytes.count
        guard count >= 4 else { return [] }

        var startPositions: [(startCodeIndex: Int, payloadIndex: Int)] = []
        var i = 0
        while i < count - 2 {
            if bytes[i] == 0 && bytes[i + 1] == 0 {
                if bytes[i + 2] == 1 {
                    startPositions.append((i, i + 3))
                    i += 3
                    continue
                } else if i + 3 < count && bytes[i + 2] == 0 && bytes[i + 3] == 1 {
                    startPositions.append((i, i + 4))
                    i += 4
                    continue
                }
            }
            i += 1
        }

        guard !startPositions.isEmpty else { return [] }

        var units: [Data] = []
        units.reserveCapacity(startPositions.count)
        for idx in 0..<startPositions.count {
            let payloadStart = startPositions[idx].payloadIndex
            let payloadEnd = (idx + 1 < startPositions.count)
                ? startPositions[idx + 1].startCodeIndex
                : count
            if payloadEnd > payloadStart {
                units.append(Data(bytes[payloadStart..<payloadEnd]))
            }
        }
        return units
    }

    /// Converts an array of raw NAL units into 4-byte big-endian length-prefixed AVCC/HVCC data.
    public static func packLengthPrefixed(_ nalUnits: [Data]) -> Data {
        let totalSize = nalUnits.reduce(0) { $0 + 4 + $1.count }
        var out = Data(capacity: totalSize)
        for nal in nalUnits {
            var lengthBE = UInt32(nal.count).bigEndian
            withUnsafeBytes(of: &lengthBE) { out.append(contentsOf: $0) }
            out.append(nal)
        }
        return out
    }

    /// Extracts H.264 SPS (type 7) and PPS (type 8) and creates a CMVideoFormatDescription.
    public static func makeH264FormatDescription(from nalUnits: [Data]) -> CMVideoFormatDescription? {
        var spsList: [Data] = []
        var ppsList: [Data] = []

        for nal in nalUnits {
            guard let first = nal.first else { continue }
            let nalType = first & 0x1F
            if nalType == 7 {
                spsList.append(nal)
            } else if nalType == 8 {
                ppsList.append(nal)
            }
        }

        guard !spsList.isEmpty, !ppsList.isEmpty else { return nil }
        let paramSets = spsList + ppsList
        let sizes = paramSets.map { $0.count }

        var formatDesc: CMVideoFormatDescription?
        let status = withParameterSetPointers(paramSets) { pointers in
            CMVideoFormatDescriptionCreateFromH264ParameterSets(
                allocator: kCFAllocatorDefault,
                parameterSetCount: pointers.count,
                parameterSetPointers: pointers,
                parameterSetSizes: sizes,
                nalUnitHeaderLength: 4,
                formatDescriptionOut: &formatDesc
            )
        }
        return status == noErr ? formatDesc : nil
    }

    /// Extracts H.265 VPS (type 32), SPS (type 33), PPS (type 34) and creates a CMVideoFormatDescription.
    public static func makeH265FormatDescription(from nalUnits: [Data]) -> CMVideoFormatDescription? {
        var vpsList: [Data] = []
        var spsList: [Data] = []
        var ppsList: [Data] = []

        for nal in nalUnits {
            guard let first = nal.first else { continue }
            let nalType = (first >> 1) & 0x3F
            if nalType == 32 {
                vpsList.append(nal)
            } else if nalType == 33 {
                spsList.append(nal)
            } else if nalType == 34 {
                ppsList.append(nal)
            }
        }

        guard !vpsList.isEmpty, !spsList.isEmpty, !ppsList.isEmpty else { return nil }
        let paramSets = vpsList + spsList + ppsList
        let sizes = paramSets.map { $0.count }

        var formatDesc: CMVideoFormatDescription?
        let status = withParameterSetPointers(paramSets) { pointers in
            CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                allocator: kCFAllocatorDefault,
                parameterSetCount: pointers.count,
                parameterSetPointers: pointers,
                parameterSetSizes: sizes,
                nalUnitHeaderLength: 4,
                extensions: nil,
                formatDescriptionOut: &formatDesc
            )
        }
        return status == noErr ? formatDesc : nil
    }

    /// Filters out parameter set NAL units so only decodable slice/VCL NALs are placed in a video CMSampleBuffer.
    public static func filterVCLUnits(_ nalUnits: [Data], codec: ScrcpyVideoCodec) -> [Data] {
        nalUnits.filter { nal in
            guard let first = nal.first else { return false }
            switch codec {
            case .h264:
                let nalType = first & 0x1F
                return nalType != 7 && nalType != 8
            case .h265:
                let nalType = (first >> 1) & 0x3F
                return nalType != 32 && nalType != 33 && nalType != 34
            }
        }
    }

    private static func withParameterSetPointers<R>(
        _ arrays: [Data],
        _ body: ([UnsafePointer<UInt8>]) -> R
    ) -> R {
        func recurse(index: Int, accumulated: [UnsafePointer<UInt8>]) -> R {
            if index == arrays.count {
                return body(accumulated)
            }
            return arrays[index].withUnsafeBytes { rawBuf in
                let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress!
                return recurse(index: index + 1, accumulated: accumulated + [ptr])
            }
        }
        return recurse(index: 0, accumulated: [])
    }
}
