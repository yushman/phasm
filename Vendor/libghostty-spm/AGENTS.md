# libghostty-spm

Local `GhosttyKit` C wrapper and `GhosttyTerminal` Swift package used by Phasm.

## GhosttyKit Binary and Patches
- `Package.swift` points the `libghostty` binary target to local `../GhosttyKit.xcframework` rather than an upstream `Lakr233/libghostty-spm` binary because the pinned upstream `ghostty.h` (`upstream.0538f7535be0`) lacks `OSC 7501` `apprt` actions and query responses while `libghostty` owns the PTY directly.
- `Scripts/patches/ghostty-osc-7501.patch` extends Ghostty across `include/ghostty.h`, `src/Surface.zig`, `src/apprt/action.zig`, `src/apprt/surface.zig`, and `src/termio/stream_handler.zig` (stripping `#pragma clang assume_nonnull` in `include/ghostty.h` so `GhosttyTerminal` compiles cleanly):
  - Handles `OSC 7501 ; ?` queries in `StreamHandler.programStatus` by writing `\x1b]7501;` + `terminal.osc.program_status.query_reply` (`?:states=idle,working,done,blocked,error:kinds=permission,question,auth`) + the query's terminator (`\x1b\\` or `\x07`) back to the PTY via `write_alloc`.
  - Dispatches `OSC 7501` reports through `apprt.surface.Message.ProgramStatus` and `GHOSTTY_ACTION_PROGRAM_STATUS` (`ghostty_action_program_status_s` carrying `state`: `IDLE|WORKING|DONE|BLOCKED|ERROR|CLEAR`, `kind`: `NONE|PERMISSION|QUESTION|AUTH`, `progress`: `-1` when omitted else `0...100`, and nullable UTF-8 C strings `id`, `app`, `title`, `message`, with Base64 `title`/`msg` decoded via `report.writeText`).

## OSC 7501 Surface Bridge
- `TerminalProgramStatusState` (`idle`, `working`, `done`, `blocked`, `error`, `clear`), `TerminalProgramStatusBlockKind` (`permission`, `question`, `auth`), `TerminalProgramStatusReport` (`state`, `id`, `blockKind`, `progress`, `app`, `title`, `message`), and `@MainActor` `TerminalSurfaceProgramStatusDelegate` (`terminalDidReportProgramStatus(_:)`) expose decoded reports in `GhosttyTerminal`.
- `TerminalCallbackBridge.handleAction(_:)` maps `GHOSTTY_ACTION_PROGRAM_STATUS` to `TerminalProgramStatusReport` (mapping `progress < 0` and `GHOSTTY_PROGRAM_STATUS_KIND_NONE` to `nil`) and dispatches it to `delegate as? any TerminalSurfaceProgramStatusDelegate`, ignoring null payloads or unknown states.
