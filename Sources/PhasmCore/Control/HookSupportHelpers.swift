import Foundation

enum HookSupportHelpers {
    static func stringValue(_ raw: Any?) -> String? {
        guard let str = raw as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func extractExternalSessionID(from json: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = stringValue(json[key]) {
                return value
            }
        }
        return nil
    }

    static func firstQuestionText(
        from container: [String: Any]?,
        itemKeys: [String] = ["question", "header", "text"],
        fallbackKeys: [String] = ["question", "header"]
    ) -> String? {
        guard let container else { return nil }
        if let questions = container["questions"] as? [[String: Any]] {
            for item in questions {
                for key in itemKeys {
                    if let text = stringValue(item[key]) {
                        return text
                    }
                }
            }
        }
        if let questions = container["questions"] as? [String] {
            for item in questions {
                if let text = stringValue(item) {
                    return text
                }
            }
        }
        for key in fallbackKeys {
            if let text = stringValue(container[key]) {
                return text
            }
        }
        return nil
    }

    static func readJSONObject(at url: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return [:]
        }
        let data = try Data(contentsOf: url)
        guard !data.isEmpty else { return [:] }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return obj
    }

    static func writeJSONObject(
        _ object: [String: Any],
        to url: URL,
        options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    ) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: object, options: options)
        try data.write(to: url, options: .atomic)
    }
}
