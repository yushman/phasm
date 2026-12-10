import Foundation

public enum AgentSessionResume {
    public static func detectKind(fromName raw: String, allowAliases: Bool = false) -> AgentResumeKind? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let basename = URL(fileURLWithPath: trimmed).lastPathComponent.lowercased()
        switch basename {
        case "claude":
            return .claude
        case "claude-code" where allowAliases, "claude code" where allowAliases:
            return .claude
        case "codex":
            return .codex
        case "agy":
            return .agy
        case "antigravity" where allowAliases:
            return .agy
        case "opencode":
            return .opencode
        case "open-code" where allowAliases, "open code" where allowAliases:
            return .opencode
        default:
            return nil
        }
    }

    public static func detectKind(inCommand command: String) -> AgentResumeKind? {
        let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCommand.isEmpty else {
            return nil
        }

        let tokens = scanTokens(in: trimmedCommand)
        guard let execIndex = executableTokenIndex(in: tokens) else {
            return nil
        }

        return detectKind(fromName: tokens[execIndex].value)
    }

    public static func resumeCommand(
        for command: String,
        externalSessionID: String,
        agentKind: AgentResumeKind? = nil
    ) -> String {
        let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedID = externalSessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCommand.isEmpty, !trimmedID.isEmpty else {
            return trimmedCommand
        }

        let tokens = scanTokens(in: trimmedCommand)
        guard let execIndex = executableTokenIndex(in: tokens) else {
            return trimmedCommand
        }

        let resolvedKind = agentKind ?? detectKind(fromName: tokens[execIndex].value)
        guard let resolvedKind else {
            return trimmedCommand
        }

        let quotedID = ShellQuoting.quoteIfNeeded(trimmedID)

        switch resolvedKind {
        case .claude, .agy:
            let hasResume = tokens.dropFirst(execIndex + 1).contains { token in
                token.value == "--resume" || token.value.hasPrefix("--resume=")
            }
            if hasResume {
                return trimmedCommand
            }
            return "\(trimmedCommand) --resume \(quotedID)"

        case .codex:
            if execIndex + 1 < tokens.count, tokens[execIndex + 1].value == "resume" {
                return trimmedCommand
            }
            let insertionPoint = tokens[execIndex].range.upperBound
            let prefix = trimmedCommand[..<insertionPoint]
            let suffix = trimmedCommand[insertionPoint...]
            return "\(prefix) resume \(quotedID)\(suffix)"

        case .opencode:
            let hasSession = tokens.dropFirst(execIndex + 1).contains { token in
                token.value == "--session"
                    || token.value.hasPrefix("--session=")
                    || token.value == "-s"
                    || token.value.hasPrefix("-s=")
            }
            if hasSession {
                return trimmedCommand
            }
            return "\(trimmedCommand) --session \(quotedID)"
        }
    }

    private struct Token {
        let value: String
        let range: Range<String.Index>
    }

    private static func scanTokens(in command: String) -> [Token] {
        var result: [Token] = []
        var idx = command.startIndex
        let end = command.endIndex

        while idx < end {
            while idx < end && command[idx].isWhitespace {
                idx = command.index(after: idx)
            }
            guard idx < end else { break }

            let start = idx
            var value = ""
            var inSingleQuote = false
            var inDoubleQuote = false

            while idx < end {
                let ch = command[idx]
                if inSingleQuote {
                    if ch == "'" {
                        inSingleQuote = false
                    } else {
                        value.append(ch)
                    }
                    idx = command.index(after: idx)
                } else if inDoubleQuote {
                    if ch == "\"" {
                        inDoubleQuote = false
                        idx = command.index(after: idx)
                    } else if ch == "\\", command.index(after: idx) < end {
                        let next = command.index(after: idx)
                        value.append(command[next])
                        idx = command.index(after: next)
                    } else {
                        value.append(ch)
                        idx = command.index(after: idx)
                    }
                } else {
                    if ch.isWhitespace {
                        break
                    } else if ch == "'" {
                        inSingleQuote = true
                        idx = command.index(after: idx)
                    } else if ch == "\"" {
                        inDoubleQuote = true
                        idx = command.index(after: idx)
                    } else if ch == "\\", command.index(after: idx) < end {
                        let next = command.index(after: idx)
                        value.append(command[next])
                        idx = command.index(after: next)
                    } else {
                        value.append(ch)
                        idx = command.index(after: idx)
                    }
                }
            }

            result.append(Token(value: value, range: start..<idx))
        }

        return result
    }

    private static func executableTokenIndex(in tokens: [Token]) -> Int? {
        for (index, token) in tokens.enumerated() {
            if isEnvAssignment(token.value) {
                continue
            }
            return index
        }
        return nil
    }

    private static func isEnvAssignment(_ token: String) -> Bool {
        guard let eqIndex = token.firstIndex(of: "="),
              eqIndex != token.startIndex,
              !token.hasPrefix("-") else {
            return false
        }
        let name = token[..<eqIndex]
        return name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }
}
