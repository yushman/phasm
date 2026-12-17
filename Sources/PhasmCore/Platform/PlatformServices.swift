import Foundation

@MainActor
public protocol PlatformFileAssociationService {
    static func isSupportedBundle() -> Bool
    static func groupStatuses(for groups: [FileTypeGroup]) -> [String: FileTypeGroupStatus]
    static func setAsDefault(for extensions: [String]) async -> (succeeded: [String], failed: [(String, Error)])
}

@MainActor
public protocol PlatformClipboard {
    func readString() -> String?
    func writeString(_ value: String)
}

@MainActor
public protocol PlatformShellOpener {
    @discardableResult
    func openURL(_ url: URL) -> Bool
    func revealInFileManager(_ urls: [URL])
}

@MainActor
public protocol PlatformNotificationService: AnyObject {
    var onSelectTerminal: ((UUID, UUID) -> Void)? { get set }
    func activateIfSupported()
    func post(title: String, body: String, workspaceID: UUID, tabID: UUID)
}
