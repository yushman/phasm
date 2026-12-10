import Foundation

public enum ShellQuoting {
    private static let defaultSafeScalars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-"))
    private static let asciiSafeWithColon = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-:"
    )

    public static func quoteSingle(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    public static func quoteIfNeeded(_ value: String, allowColon: Bool = false) -> String {
        guard !value.isEmpty else { return "''" }
        let safe = allowColon ? asciiSafeWithColon : defaultSafeScalars
        if value.unicodeScalars.allSatisfy({ safe.contains($0) }) {
            return value
        }
        return quoteSingle(value)
    }
}
