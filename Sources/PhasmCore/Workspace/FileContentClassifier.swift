import Foundation

public enum FileDisplayKind: Equatable, Sendable {
    case text
    case image
    case binary
}

public enum FileContentClassifier: Sendable {
    public static let sampleByteLimit: Int = 8192

    public static let supportedImageExtensions: Set<String> = BinaryFileExtensions.imageExtensions

    public static let knownBinaryExtensions: Set<String> = BinaryFileExtensions.nonImageBinaryExtensions

    public static func classify(url: URL, sampleBytes: Data? = nil) -> FileDisplayKind {
        let ext = url.pathExtension.lowercased()
        if supportedImageExtensions.contains(ext) {
            return .image
        }
        if knownBinaryExtensions.contains(ext) {
            return .binary
        }
        guard let sampleBytes else {
            return .text
        }
        if sampleBytes.isEmpty {
            return .text
        }
        if sampleBytes.contains(0x00) {
            return .binary
        }

        let checkData: Data
        if sampleBytes.count >= sampleByteLimit {
            checkData = trimTrailingIncompleteUTF8(sampleBytes)
        } else {
            checkData = sampleBytes
        }

        return String(data: checkData, encoding: .utf8) != nil ? .text : .binary
    }

    public static func classifyFile(at url: URL) -> FileDisplayKind {
        let ext = url.pathExtension.lowercased()
        if supportedImageExtensions.contains(ext) {
            return .image
        }
        if knownBinaryExtensions.contains(ext) {
            return .binary
        }
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return .text
        }
        defer { try? handle.close() }
        let sample = (try? handle.read(upToCount: sampleByteLimit)) ?? Data()
        return classify(url: url, sampleBytes: sample)
    }

    private static func trimTrailingIncompleteUTF8(_ data: Data) -> Data {
        guard !data.isEmpty else { return data }

        var trailingContinuations = 0
        var index = data.index(before: data.endIndex)
        while trailingContinuations < 3 && (data[index] & 0xC0) == 0x80 {
            trailingContinuations += 1
            if index == data.startIndex {
                return data
            }
            index = data.index(before: index)
        }

        let leadByte = data[index]
        let expectedLength: Int
        if (leadByte & 0xE0) == 0xC0 {
            expectedLength = 2
        } else if (leadByte & 0xF0) == 0xE0 {
            expectedLength = 3
        } else if (leadByte & 0xF8) == 0xF0 {
            expectedLength = 4
        } else {
            return data
        }

        let actualLength = 1 + trailingContinuations
        if actualLength < expectedLength {
            return data[data.startIndex..<index]
        }
        return data
    }
}
