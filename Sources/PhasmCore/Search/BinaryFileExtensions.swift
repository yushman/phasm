import Foundation

public enum BinaryFileExtensions: Sendable {
    public static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "bmp", "tiff", "tif", "heic", "heif", "ico", "icns",
    ]

    public static let nonImageBinaryExtensions: Set<String> = [
        // JVM
        "class", "jar", "war", "ear", "jmod", "dex", "apk", "aab", "hprof",
        // Native / compiled
        "o", "obj", "a", "lib", "so", "dylib", "dll", "exe", "pdb", "ilk", "exp",
        "rlib", "rmeta", "swiftmodule", "swiftdoc", "bc", "wasm", "nib", "car",
        // Python / BEAM / .NET / Dart
        "pyc", "pyo", "pyd", "beam", "nupkg", "dill",
        // Archives
        "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "dmg", "pkg", "iso",
        "deb", "rpm", "whl", "egg",
        // Media / non-previewable graphics
        "psd", "sketch", "ai", "avif", "mp3", "wav", "flac", "aac", "ogg", "m4a",
        "mp4", "mov", "avi", "mkv", "webm",
        // Fonts / docs / DB
        "ttf", "otf", "woff", "woff2", "eot", "pdf", "doc", "docx", "xls", "xlsx",
        "ppt", "pptx", "sqlite", "sqlite3", "db", "realm", "bin", "dat", "parquet", "avro",
    ]

    public static let defaultExcluded: Set<String> = imageExtensions.union(nonImageBinaryExtensions)

    public static let sortedExcluded: [String] = defaultExcluded.sorted()

    public static func isBinaryExtension(for url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return !ext.isEmpty && defaultExcluded.contains(ext)
    }

    public static func isBinaryExtension(forPath path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return !ext.isEmpty && defaultExcluded.contains(ext)
    }
}
