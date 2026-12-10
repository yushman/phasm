import Foundation

public struct TerminalCloseConfirmation: Sendable, Equatable {
    public let title: String
    public let message: String
    public let confirmButtonTitle: String

    public static func make(
        session: TerminalSession,
        closingPaneOnly: Bool
    ) -> TerminalCloseConfirmation {
        make(
            sessionTitle: session.title,
            paneCount: session.splitRoot.leafSessionIDs.count,
            closingPaneOnly: closingPaneOnly
        )
    }

    public static func make(
        sessionTitle: String,
        paneCount: Int,
        closingPaneOnly: Bool
    ) -> TerminalCloseConfirmation {
        let trimmed = sessionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = trimmed.isEmpty ? "Terminal" : trimmed

        if closingPaneOnly, paneCount > 1 {
            return TerminalCloseConfirmation(
                title: "Close terminal pane in \"\(displayTitle)\"?",
                message: "This tab has \(paneCount) panes. Closing this pane will terminate any running process in it.",
                confirmButtonTitle: "Close Pane"
            )
        }

        if paneCount > 1 {
            return TerminalCloseConfirmation(
                title: "Close \"\(displayTitle)\"?",
                message: "This terminal tab has \(paneCount) panes. Closing it will terminate any running processes.",
                confirmButtonTitle: "Close Terminal"
            )
        }

        return TerminalCloseConfirmation(
            title: "Close \"\(displayTitle)\"?",
            message: "Closing this terminal will terminate any running process.",
            confirmButtonTitle: "Close Terminal"
        )
    }
}

public struct WorkspaceCloseSummary: Sendable, Equatable {
    public let terminalCount: Int
    public let terminalPaneCount: Int
    public let dirtyFileCount: Int

    public init(terminalCount: Int, terminalPaneCount: Int, dirtyFileCount: Int) {
        self.terminalCount = terminalCount
        self.terminalPaneCount = terminalPaneCount
        self.dirtyFileCount = dirtyFileCount
    }
}

public struct WorkspaceCloseConfirmation: Sendable, Equatable {
    public let title: String
    public let message: String

    public static func make(
        workspaceName: String,
        summary: WorkspaceCloseSummary
    ) -> WorkspaceCloseConfirmation {
        let trimmed = workspaceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = trimmed.isEmpty ? "Workspace" : trimmed
        let title = "Close workspace \"\(displayName)\"?"

        let terminalSummary: String? = {
            guard summary.terminalCount > 0 else { return nil }
            let termWord = summary.terminalCount == 1 ? "terminal" : "terminals"
            let paneSuffix = summary.terminalPaneCount > summary.terminalCount
                ? " (\(summary.terminalPaneCount) panes)"
                : ""
            return "\(summary.terminalCount) open \(termWord)\(paneSuffix)"
        }()

        let message: String
        if summary.dirtyFileCount > 0 {
            let fileWord = summary.dirtyFileCount == 1 ? "file" : "files"
            if let terminalSummary {
                message = "You have \(summary.dirtyFileCount) unsaved \(fileWord). Closing this workspace will also terminate \(terminalSummary). Do you want to save your changes before closing?"
            } else {
                message = "You have \(summary.dirtyFileCount) unsaved \(fileWord). Do you want to save your changes before closing?"
            }
        } else if let terminalSummary {
            message = "Closing this workspace will terminate \(terminalSummary)."
        } else {
            message = "Are you sure you want to close this workspace?"
        }

        return WorkspaceCloseConfirmation(title: title, message: message)
    }
}

extension WorkspaceContext {
    public func closeSummary(dirtyFileCountOverride: Int? = nil) -> WorkspaceCloseSummary {
        var seenTabIDs = Set<UUID>()
        var terminalCount = 0
        var terminalPaneCount = 0
        var dirtyFileCount = 0

        for group in mainPaneRoot.allTabGroups {
            for tab in group.tabs where seenTabIDs.insert(tab.id).inserted {
                switch tab.kind {
                case .terminal(let session):
                    terminalCount += 1
                    terminalPaneCount += max(1, session.splitRoot.leafSessionIDs.count)
                case .file:
                    if tab.isDirty {
                        dirtyFileCount += 1
                    }
                case .diff, .compareFiles, .commitDiff, .turnDiff, .pushPreview, .projectTree, .pluginView:
                    break
                }
            }
        }

        return WorkspaceCloseSummary(
            terminalCount: terminalCount,
            terminalPaneCount: terminalPaneCount,
            dirtyFileCount: dirtyFileCountOverride ?? dirtyFileCount
        )
    }
}
