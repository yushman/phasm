import AppKit
import Foundation
import GhosttyKit
@testable import GhosttyTerminal
import Testing

private final class CollectedOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    func append(_ data: Data) {
        lock.lock()
        buffer.append(data)
        lock.unlock()
    }

    var string: String {
        lock.lock()
        defer { lock.unlock() }
        return String(bytes: buffer, encoding: .utf8) ?? ""
    }
}

@MainActor
private final class OSC7501Harness {
    let output = CollectedOutput()
    let session: InMemoryTerminalSession
    let coordinator = TerminalSurfaceCoordinator()
    private let platformView = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))

    init(delegate: (any TerminalSurfaceViewDelegate)? = nil) {
        let collected = output
        session = InMemoryTerminalSession(
            write: { data in
                collected.append(data)
            },
            resize: { _ in }
        )
        platformView.wantsLayer = true
        coordinator.delegate = delegate
        coordinator.isAttached = { true }
        coordinator.scaleFactor = { 1 }
        coordinator.viewSize = { (800, 500) }
        coordinator.platformSetup = { [platformView] config in
            config.platform_tag = GHOSTTY_PLATFORM_MACOS
            config.platform = ghostty_platform_u(
                macos: ghostty_platform_macos_s(
                    nsview: Unmanaged.passUnretained(platformView).toOpaque()
                )
            )
        }
        coordinator.configuration = TerminalSurfaceOptions(backend: .inMemory(session))
        coordinator.controller = TerminalController()
        precondition(coordinator.surface != nil, "surface must build for the harness")
    }

    func receive(_ text: String) {
        session.receive(Data(text.utf8))
        session.waitForPendingOutput()
        if let raw = coordinator.surface?.rawValue {
            ghostty_app_tick(ghostty_surface_app(raw))
        }
    }

    func tearDown() {
        coordinator.freeSurface()
    }
}

@MainActor
private final class RecordingProgramStatusDelegate: TerminalSurfaceProgramStatusDelegate {
    var reports: [TerminalProgramStatusReport] = []

    func terminalDidReportProgramStatus(_ report: TerminalProgramStatusReport) {
        reports.append(report)
    }
}

@Suite("OSC 7501 Program Status")
struct OSC7501Tests {
    @MainActor
    @Test("responds to OSC 7501 capability query with supported states and kinds")
    func respondsToCapabilityQuery() {
        let harness = OSC7501Harness()
        defer { harness.tearDown() }

        harness.receive("\u{1b}]7501;?\u{1b}\\")

        #expect(
            harness.output.string
                == "\u{1b}]7501;?:states=idle,working,done,blocked,error:kinds=permission,question,auth\u{1b}\\"
        )
    }

    @MainActor
    @Test("dispatches parsed OSC 7501 working, blocked kinds, progress, app, title, msg, id, and clear reports to delegate")
    func dispatchesParsedProgramStatusReports() {
        let delegate = RecordingProgramStatusDelegate()
        let harness = OSC7501Harness(delegate: delegate)
        defer { harness.tearDown() }

        let titleB64 = Data("Claude Code".utf8).base64EncodedString()
        let msgB64 = Data("Running tests".utf8).base64EncodedString()
        let permMsgB64 = Data("Allow git push?".utf8).base64EncodedString()

        harness.receive(
            "\u{1b}]7501;state=working:id=agent/test-runner:progress=42:app=claude-code:title=\(titleB64):msg=\(msgB64)\u{1b}\\"
        )
        harness.receive(
            "\u{1b}]7501;state=blocked:kind=permission:progress=75:msg=\(permMsgB64)\u{1b}\\"
        )
        harness.receive("\u{1b}]7501;state=blocked:kind=question\u{1b}\\")
        harness.receive("\u{1b}]7501;state=blocked:kind=auth\u{1b}\\")
        harness.receive("\u{1b}]7501;state=done\u{1b}\\")
        harness.receive("\u{1b}]7501;state=error\u{1b}\\")
        harness.receive("\u{1b}]7501;state=idle\u{1b}\\")
        harness.receive("\u{1b}]7501;state=clear:id=agent/test-runner\u{1b}\\")

        #expect(
            delegate.reports == [
                TerminalProgramStatusReport(
                    state: .working,
                    id: "agent/test-runner",
                    blockKind: nil,
                    progress: 42,
                    app: "claude-code",
                    title: "Claude Code",
                    message: "Running tests"
                ),
                TerminalProgramStatusReport(
                    state: .blocked,
                    id: nil,
                    blockKind: .permission,
                    progress: 75,
                    app: nil,
                    title: nil,
                    message: "Allow git push?"
                ),
                TerminalProgramStatusReport(state: .blocked, blockKind: .question),
                TerminalProgramStatusReport(state: .blocked, blockKind: .auth),
                TerminalProgramStatusReport(state: .done),
                TerminalProgramStatusReport(state: .error),
                TerminalProgramStatusReport(state: .idle),
                TerminalProgramStatusReport(state: .clear, id: "agent/test-runner"),
            ]
        )
    }
}
