import Foundation

/// Fail-closed JPEG metadata stripper that drops APP1-APP15 and COM segments
/// everywhere (including between scans) and truncates at EOI.
enum FeedbackDuckJPEGStripper {
    private enum SegmentAction {
        case stopAtEOI
        case advance(Int)
    }

    nonisolated static func strip(fromJPEG data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count >= 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else {
            return nil
        }

        var output = Data([0xFF, 0xD8])
        var index = 2
        while index < bytes.count {
            guard let markerIndex = nextMarkerIndex(in: bytes, from: index) else {
                return nil
            }
            index = markerIndex
            switch processSegment(in: bytes, at: index, into: &output) {
            case .stopAtEOI:
                return output
            case let .advance(nextIndex):
                index = nextIndex
            case nil:
                return nil
            }
        }
        return nil
    }

    private nonisolated static func nextMarkerIndex(in bytes: [UInt8], from start: Int) -> Int? {
        var index = start
        guard bytes[index] == 0xFF else { return nil }
        while index + 1 < bytes.count, bytes[index + 1] == 0xFF {
            index += 1
        }
        return index + 1 < bytes.count ? index : nil
    }

    private nonisolated static func processSegment(
        in bytes: [UInt8],
        at index: Int,
        into output: inout Data
    ) -> SegmentAction? {
        let marker = bytes[index + 1]
        if marker == 0xD9 {
            output.append(contentsOf: [0xFF, 0xD9])
            return .stopAtEOI
        }
        if marker == 0x01 {
            output.append(contentsOf: [0xFF, 0x01])
            return .advance(index + 2)
        }
        guard !isInvalidOutsideScan(marker), index + 3 < bytes.count else {
            return nil
        }
        let segmentLength = (Int(bytes[index + 2]) << 8) | Int(bytes[index + 3])
        let totalLength = 2 + segmentLength
        guard segmentLength >= 2, index + totalLength <= bytes.count else {
            return nil
        }
        if marker == 0xDA {
            output.append(contentsOf: bytes[index ..< (index + totalLength)])
            guard let nextIndex = copyEntropyCodedScan(
                from: bytes,
                startingAt: index + totalLength,
                into: &output
            ) else {
                return nil
            }
            return .advance(nextIndex)
        }
        if isMetadataMarker(marker) {
            return .advance(index + totalLength)
        }
        guard isKeptJPEGMarker(marker) else { return nil }
        output.append(contentsOf: bytes[index ..< (index + totalLength)])
        return .advance(index + totalLength)
    }

    private nonisolated static func isInvalidOutsideScan(_ marker: UInt8) -> Bool {
        marker == 0x00 || marker == 0xD8 || (0xD0 ... 0xD7).contains(marker)
    }

    private nonisolated static func isMetadataMarker(_ marker: UInt8) -> Bool {
        (0xE1 ... 0xEF).contains(marker) || marker == 0xFE
    }

    private nonisolated static func isKeptJPEGMarker(_ marker: UInt8) -> Bool {
        if marker == 0xE0 || marker == 0xDB {
            return true
        }
        if (0xC0 ... 0xCF).contains(marker) {
            return marker != 0xC8
        }
        return (0xDC ... 0xDF).contains(marker)
    }

    private nonisolated static func copyEntropyCodedScan(
        from bytes: [UInt8],
        startingAt startIndex: Int,
        into output: inout Data
    ) -> Int? {
        var index = startIndex
        var chunkStart = startIndex
        while index < bytes.count {
            guard bytes[index] == 0xFF else {
                index += 1
                continue
            }
            guard index + 1 < bytes.count else { return nil }
            let next = bytes[index + 1]
            if next == 0x00 || (0xD0 ... 0xD7).contains(next) {
                index += 2
                continue
            }
            if index > chunkStart {
                output.append(contentsOf: bytes[chunkStart ..< index])
            }
            guard next == 0xFF else { return index }
            guard let resolved = resolveFillBytesInScan(from: bytes, at: index, into: &output) else {
                return nil
            }
            if resolved.continueScan {
                index = resolved.nextIndex
                chunkStart = index
                continue
            }
            return resolved.nextIndex
        }
        return nil
    }

    private nonisolated static func resolveFillBytesInScan(
        from bytes: [UInt8],
        at startIndex: Int,
        into output: inout Data
    ) -> (nextIndex: Int, continueScan: Bool)? {
        var index = startIndex
        while index + 1 < bytes.count, bytes[index + 1] == 0xFF {
            index += 1
        }
        guard index + 1 < bytes.count else { return nil }
        let afterFill = bytes[index + 1]
        if afterFill == 0x00 {
            return nil
        }
        if (0xD0 ... 0xD7).contains(afterFill) {
            output.append(contentsOf: [0xFF, afterFill])
            return (index + 2, true)
        }
        return (index, false)
    }
}
