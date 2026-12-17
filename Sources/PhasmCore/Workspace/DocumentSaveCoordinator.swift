import Foundation

public struct DirtyFileTab: Sendable, Equatable {
    public let workspaceID: UUID
    public let tabID: UUID
    public let fileURL: URL

    public init(workspaceID: UUID, tabID: UUID, fileURL: URL) {
        self.workspaceID = workspaceID
        self.tabID = tabID
        self.fileURL = fileURL
    }
}

public struct DirtyClosableTab: Sendable, Equatable {
    public let workspaceID: UUID
    public let tabID: UUID
    public let fileURL: URL
    public let title: String

    public init(workspaceID: UUID, tabID: UUID, fileURL: URL, title: String) {
        self.workspaceID = workspaceID
        self.tabID = tabID
        self.fileURL = fileURL
        self.title = title
    }
}

public struct CloseTabsPlan: Sendable {
    public let dirtyNonScratchTabs: [DirtyClosableTab]
    public let terminalSessions: [TerminalSession]

    public init(dirtyNonScratchTabs: [DirtyClosableTab], terminalSessions: [TerminalSession]) {
        self.dirtyNonScratchTabs = dirtyNonScratchTabs
        self.terminalSessions = terminalSessions
    }
}

@MainActor
public final class DocumentSaveCoordinator {
    public private(set) var formattingTabIDs: Set<UUID> = []
    public private(set) var pendingSaveTabIDs: Set<UUID> = []

    public init() {}

    public func removePendingSave(tabID: UUID) {
        pendingSaveTabIDs.remove(tabID)
    }

    public func clearPendingSaves() {
        pendingSaveTabIDs.removeAll()
    }

    public static func dirtyFileTabs(
        in appState: AppWorkspaceState,
        workspaceID: UUID? = nil
    ) -> [DirtyFileTab] {
        var result: [DirtyFileTab] = []
        var seenTabIDs = Set<UUID>()
        for workspace in appState.workspaces where workspaceID == nil || workspace.id == workspaceID {
            for group in workspace.mainPaneRoot.allTabGroups {
                for tab in group.tabs {
                    if case .file = tab.kind, tab.isDirty, let fileURL = tab.fileURL, seenTabIDs.insert(tab.id).inserted {
                        result.append(DirtyFileTab(workspaceID: workspace.id, tabID: tab.id, fileURL: fileURL))
                    }
                }
            }
        }
        return result
    }

    public static func planCloseTabs(_ tabs: [MainTabItem], in workspaceID: UUID) -> CloseTabsPlan {
        var dirtyNonScratchTabs: [DirtyClosableTab] = []
        var terminalSessions: [TerminalSession] = []

        for tab in tabs {
            switch tab.kind {
            case .terminal(let session):
                terminalSessions.append(session)
            case .file:
                if let fileURL = tab.fileURL, !ScratchFileStore.isScratchFile(fileURL), tab.isDirty {
                    dirtyNonScratchTabs.append(
                        DirtyClosableTab(
                            workspaceID: workspaceID,
                            tabID: tab.id,
                            fileURL: fileURL,
                            title: tab.title
                        )
                    )
                }
            case .diff, .compareFiles, .commitDiff, .turnDiff, .pushPreview, .projectTree, .pluginView:
                break
            }
        }

        return CloseTabsPlan(
            dirtyNonScratchTabs: dirtyNonScratchTabs,
            terminalSessions: terminalSessions
        )
    }

    public func writeTabContent(
        _ content: String,
        to fileURL: URL,
        tabID: UUID,
        workspaceIndex: Int,
        appState: inout AppWorkspaceState
    ) throws {
        appState.workspaces[workspaceIndex].agentTracker.recordEditorSave(for: fileURL)
        appState.workspaces[workspaceIndex].agentTracker.clearAgentTouch(for: fileURL)
        try content.write(to: fileURL, atomically: true, encoding: .utf8)
        appState.workspaces[workspaceIndex].markTabDirty(id: tabID, isDirty: false)
    }

    public func saveDirtyTabs(
        _ dirtyTabs: [DirtyFileTab],
        appState: inout AppWorkspaceState,
        textProvider: (UUID) -> String?,
        onSyncUI: () -> Void,
        onError: (Error) -> Void
    ) -> Bool {
        for item in dirtyTabs {
            guard let wsIndex = appState.workspaces.firstIndex(where: { $0.id == item.workspaceID }),
                  let content = textProvider(item.tabID)
            else { continue }

            do {
                try writeTabContent(content, to: item.fileURL, tabID: item.tabID, workspaceIndex: wsIndex, appState: &appState)
            } catch {
                onSyncUI()
                onError(error)
                return false
            }
        }
        onSyncUI()
        return true
    }

    public func writeTabContentAsync(
        _ content: String,
        to fileURL: URL,
        tabID: UUID,
        workspaceID: UUID,
        recordEditorSave: () -> Void,
        currentTextProvider: @escaping @MainActor (UUID) -> String?,
        markCleanIfUnchanged: @escaping @MainActor (UUID, UUID) -> Void,
        onSuccess: (@MainActor @Sendable () -> Void)? = nil,
        onError: (@MainActor @Sendable (Error) -> Void)? = nil
    ) {
        recordEditorSave()

        Task { [weak self] in
            let writeError: Error? = await Task.detached(priority: .userInitiated) {
                do {
                    try content.write(to: fileURL, atomically: true, encoding: .utf8)
                    return nil
                } catch {
                    return error
                }
            }.value
            guard let self else { return }
            if let writeError {
                self.pendingSaveTabIDs.remove(tabID)
                onError?(writeError)
            } else {
                let currentText = currentTextProvider(tabID)
                if currentText == nil || currentText == content {
                    markCleanIfUnchanged(workspaceID, tabID)
                }
                self.pendingSaveTabIDs.remove(tabID)
                onSuccess?()
            }
        }
    }

    public func saveTab(
        id tabID: UUID,
        content: String,
        fileURL: URL,
        workspaceID: UUID,
        workspaceRootURL: URL,
        config: PhasmConfig,
        currentTextProvider: @escaping @MainActor (UUID) -> String?,
        tabStillExists: @escaping @MainActor (UUID) -> Bool,
        replaceBufferText: @escaping @MainActor (UUID, String, Bool) -> Void,
        finishSave: @escaping @MainActor (String, URL, UUID) -> Void,
        onFormatterError: @escaping @MainActor (String, Error) -> Void
    ) {
        if formattingTabIDs.contains(tabID) {
            pendingSaveTabIDs.insert(tabID)
            return
        }

        if let formatter = config.formatter(for: fileURL, forSave: true) {
            formattingTabIDs.insert(tabID)
            Task { @MainActor [weak self] in
                defer {
                    self?.formattingTabIDs.remove(tabID)
                    self?.pendingSaveTabIDs.remove(tabID)
                }
                do {
                    let formatted = try await CLIFormatterService.format(
                        text: content,
                        fileURL: fileURL,
                        workspaceRoot: workspaceRootURL,
                        formatter: formatter
                    )
                    guard self != nil, tabStillExists(tabID) else { return }

                    let currentBuffer = currentTextProvider(tabID)
                    let textToWrite: String
                    if currentBuffer == content {
                        if formatted != content {
                            replaceBufferText(tabID, formatted, false)
                        }
                        textToWrite = formatted
                    } else {
                        textToWrite = currentBuffer ?? content
                    }

                    finishSave(textToWrite, fileURL, tabID)
                } catch {
                    guard self != nil else { return }
                    if tabStillExists(tabID) {
                        let textToWrite = currentTextProvider(tabID) ?? content
                        finishSave(textToWrite, fileURL, tabID)
                    }
                    onFormatterError(formatter.name, error)
                }
            }
            return
        }

        finishSave(content, fileURL, tabID)
    }

    public func formatActiveDocument(
        tabID: UUID,
        fileURL: URL,
        content: String,
        workspaceRootURL: URL,
        config: PhasmConfig,
        currentTextProvider: @escaping @MainActor (UUID) -> String?,
        replaceBufferText: @escaping @MainActor (UUID, String, Bool) -> Void,
        finishPendingSave: @escaping @MainActor (UUID) -> Void,
        onNoFormatter: @MainActor (String) -> Void,
        onFormatterError: @escaping @MainActor (String, Error) -> Void
    ) {
        guard !formattingTabIDs.contains(tabID) else { return }

        guard let formatter = config.formatter(for: fileURL, forSave: false) else {
            let ext = fileURL.pathExtension.isEmpty ? fileURL.lastPathComponent : ".\(fileURL.pathExtension)"
            onNoFormatter(ext)
            return
        }

        formattingTabIDs.insert(tabID)
        Task { @MainActor [weak self] in
            defer {
                if let self {
                    self.formattingTabIDs.remove(tabID)
                    if self.pendingSaveTabIDs.remove(tabID) != nil {
                        finishPendingSave(tabID)
                    }
                }
            }
            do {
                let formatted = try await CLIFormatterService.format(
                    text: content,
                    fileURL: fileURL,
                    workspaceRoot: workspaceRootURL,
                    formatter: formatter
                )
                guard self != nil else { return }
                guard currentTextProvider(tabID) == content else { return }
                if formatted != content {
                    replaceBufferText(tabID, formatted, true)
                }
            } catch {
                onFormatterError(formatter.name, error)
            }
        }
    }

    public func reloadExternalChange(
        tabID: UUID,
        fileURL: URL,
        workspaceID: UUID,
        onReloaded: @escaping @MainActor (UUID, UUID, String?) -> Void
    ) {
        Task {
            let loaded: (shouldReload: Bool, content: String?) = await Task.detached(priority: .userInitiated) {
                if FileContentClassifier.classifyFile(at: fileURL) == .text {
                    guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else {
                        return (false, nil)
                    }
                    return (true, text)
                } else {
                    return (true, nil)
                }
            }.value
            guard loaded.shouldReload else { return }
            onReloaded(workspaceID, tabID, loaded.content)
        }
    }

    public func reloadCleanOpenFiles(
        in workspace: WorkspaceContext,
        onReloaded: @escaping @MainActor (UUID, [(tabID: UUID, content: String?)]) -> Void
    ) {
        var targets: [(tabID: UUID, url: URL)] = []
        for group in workspace.mainPaneRoot.allTabGroups {
            for tab in group.tabs where !tab.isDirty {
                if case .file = tab.kind, let fileURL = tab.fileURL {
                    targets.append((tab.id, fileURL))
                }
            }
        }
        guard !targets.isEmpty else { return }
        let wsID = workspace.id
        let reloadTargets = targets
        Task {
            let reloadPairs = await Task.detached(priority: .userInitiated) {
                var loaded: [(tabID: UUID, content: String?)] = []
                loaded.reserveCapacity(reloadTargets.count)
                for target in reloadTargets {
                    if FileContentClassifier.classifyFile(at: target.url) == .text {
                        if let text = try? String(contentsOf: target.url, encoding: .utf8) {
                            loaded.append((target.tabID, text))
                        }
                    } else {
                        loaded.append((target.tabID, nil))
                    }
                }
                return loaded
            }.value
            onReloaded(wsID, reloadPairs)
        }
    }
}
