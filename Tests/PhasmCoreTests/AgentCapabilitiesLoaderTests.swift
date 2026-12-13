import Foundation
import Testing
@testable import PhasmCore

@Suite("Agent Capabilities Loader")
struct AgentCapabilitiesLoaderTests {
    @Test("discovers Claude skills and commands with frontmatter parsing and project precedence")
    func claudeSkillsAndCommands() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("home", isDirectory: true)
        let project = root.appendingPathComponent("project", isDirectory: true)

        // Global skill that will be overridden by project skill of same name (different case)
        try writeFile(
            at: home.appendingPathComponent(".claude/skills/review/SKILL.md"),
            content: """
            ---
            name: "Review"
            description: 'Global review skill'
            ---
            Body
            """
        )

        // Global skill without frontmatter (falls back to folder name)
        try writeFile(
            at: home.appendingPathComponent(".claude/skills/quick-check/SKILL.md"),
            content: "# Quick Check\nNo frontmatter here."
        )

        // Global command
        try writeFile(
            at: home.appendingPathComponent(".claude/commands/deploy.md"),
            content: """
            ---
            description: >
              Deploy the current branch
              to staging
            ---
            Instructions
            """
        )

        // Project skill overriding global "Review"
        try writeFile(
            at: project.appendingPathComponent(".claude/skills/review/SKILL.md"),
            content: """
            ---
            name: review
            description: Project-level code review
            ---
            """
        )

        // Shared .agents/skills skill
        try writeFile(
            at: project.appendingPathComponent(".agents/skills/shared-audit/SKILL.md"),
            content: """
            ---
            name: shared-audit
            description: Shared across all agents
            ---
            """
        )

        let snapshot = AgentCapabilitiesLoader.load(
            agentKind: .claude,
            workingDirectory: project,
            repositoryRoot: project,
            homeDirectory: home
        )

        #expect(snapshot.skills.map(\.name) == ["deploy", "quick-check", "review", "shared-audit"])

        let review = try #require(snapshot.skills.first { $0.name == "review" })
        #expect(review.scope == .project)
        #expect(review.description == "Project-level code review")
        #expect(review.sourcePath.path == project.appendingPathComponent(".claude/skills/review/SKILL.md").standardizedFileURL.path)

        let deploy = try #require(snapshot.skills.first { $0.name == "deploy" })
        #expect(deploy.scope == .global)
        #expect(deploy.description == "Deploy the current branch to staging")

        let quickCheck = try #require(snapshot.skills.first { $0.name == "quick-check" })
        #expect(quickCheck.scope == .global)
        #expect(quickCheck.description == nil)

        let shared = try #require(snapshot.skills.first { $0.name == "shared-audit" })
        #expect(shared.scope == .project)
        #expect(shared.description == "Shared across all agents")
    }

    @Test("discovers Agy builtin, global, plugin, and project skills with project > plugin > global precedence")
    func agySkillsPrecedence() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("home", isDirectory: true)
        let project = root.appendingPathComponent("project", isDirectory: true)
        let agyConfig = home.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)

        // Global builtin skill
        try writeFile(
            at: agyConfig.appendingPathComponent("builtin/skills/guide/SKILL.md"),
            content: """
            ---
            name: guide
            description: Builtin guide
            ---
            """
        )

        // Global skill overridden by plugin
        try writeFile(
            at: agyConfig.appendingPathComponent("skills/spec/SKILL.md"),
            content: """
            ---
            name: spec
            description: Global spec
            ---
            """
        )

        // Plugin skill overriding global
        try writeFile(
            at: agyConfig.appendingPathComponent("config/plugins/slimspec/skills/spec/SKILL.md"),
            content: """
            ---
            name: spec
            description: Plugin spec
            ---
            """
        )

        // Project .agents/skills
        try writeFile(
            at: project.appendingPathComponent(".agents/skills/local-helper/SKILL.md"),
            content: """
            ---
            name: local-helper
            description: Project helper
            ---
            """
        )

        let snapshot = AgentCapabilitiesLoader.load(
            agentKind: .agy,
            workingDirectory: project,
            homeDirectory: home
        )

        #expect(snapshot.skills.map(\.name) == ["guide", "local-helper", "spec"])

        let spec = try #require(snapshot.skills.first { $0.name == "spec" })
        #expect(spec.scope == .plugin)
        #expect(spec.description == "Plugin spec")

        let guide = try #require(snapshot.skills.first { $0.name == "guide" })
        #expect(guide.scope == .global)

        let local = try #require(snapshot.skills.first { $0.name == "local-helper" })
        #expect(local.scope == .project)
    }

    @Test("discovers Claude MCP servers from .mcp.json, ~/.claude.json, and settings.json")
    func claudeMCPDiscovery() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("home", isDirectory: true)
        let project = root.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)

        try writeFile(
            at: project.appendingPathComponent(".mcp.json"),
            content: """
            {
              "mcpServers": {
                "github": {
                  "command": "npx",
                  "args": ["-y", "@modelcontextprotocol/server-github"]
                }
              }
            }
            """
        )

        try writeFile(
            at: home.appendingPathComponent(".claude.json"),
            content: """
            {
              "mcpServers": {
                "github": {
                  "command": "old-github"
                },
                "linear": {
                  "url": "https://mcp.linear.app/sse"
                }
              },
              "projects": {
                "\(project.path)": {
                  "mcpServers": {
                    "postgres": {
                      "command": "uvx",
                      "args": ["mcp-server-postgres"]
                    }
                  }
                }
              }
            }
            """
        )

        try writeFile(
            at: home.appendingPathComponent(".claude/settings.json"),
            content: """
            {
              "mcpServers": {
                "sentry": {
                  "url": "https://mcp.sentry.dev"
                }
              }
            }
            """
        )

        let snapshot = AgentCapabilitiesLoader.load(
            agentKind: .claude,
            workingDirectory: project,
            homeDirectory: home
        )

        #expect(snapshot.mcpServers.map(\.name) == ["github", "linear", "postgres", "sentry"])

        let github = try #require(snapshot.mcpServers.first { $0.name == "github" })
        #expect(github.scope == .project)
        #expect(github.detail == "npx -y @modelcontextprotocol/server-github")

        let linear = try #require(snapshot.mcpServers.first { $0.name == "linear" })
        #expect(linear.scope == .global)
        #expect(linear.detail == "https://mcp.linear.app/sse")

        let postgres = try #require(snapshot.mcpServers.first { $0.name == "postgres" })
        #expect(postgres.scope == .project)
        #expect(postgres.detail == "uvx mcp-server-postgres")

        let sentry = try #require(snapshot.mcpServers.first { $0.name == "sentry" })
        #expect(sentry.scope == .global)
        #expect(sentry.detail == "https://mcp.sentry.dev")
    }

    @Test("discovers Codex MCP servers from project and global config.toml")
    func codexTOMLMCPDiscovery() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("home", isDirectory: true)
        let project = root.appendingPathComponent("project", isDirectory: true)

        try writeFile(
            at: project.appendingPathComponent(".codex/config.toml"),
            content: """
            # Project config
            [mcp_servers.docs]
            url = "https://docs.example.com/mcp" # inline comment

            [mcp_servers.docs.env]
            API_KEY = "secret"
            """
        )

        try writeFile(
            at: home.appendingPathComponent(".codex/config.toml"),
            content: """
            [mcp_servers.docs]
            url = "https://global.example.com/mcp"

            [mcp_servers."my-server"]
            command = "npx"
            args = ["-y", "my-mcp-server"]
            """
        )

        let snapshot = AgentCapabilitiesLoader.load(
            agentKind: .codex,
            workingDirectory: project,
            homeDirectory: home
        )

        #expect(snapshot.mcpServers.map(\.name) == ["docs", "my-server"])

        let docs = try #require(snapshot.mcpServers.first { $0.name == "docs" })
        #expect(docs.scope == .project)
        #expect(docs.detail == "https://docs.example.com/mcp")

        let myServer = try #require(snapshot.mcpServers.first { $0.name == "my-server" })
        #expect(myServer.scope == .global)
        #expect(myServer.detail == "npx -y my-mcp-server")
    }

    @Test("discovers Agy MCP servers and MCP tool schemas")
    func agyMCPAndToolsDiscovery() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("home", isDirectory: true)
        let agyConfig = home.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)

        try writeFile(
            at: agyConfig.appendingPathComponent("mcp_config.json"),
            content: """
            {
              "mcpServers": {
                "playwright": {
                  "command": "npx",
                  "args": ["@playwright/mcp"]
                }
              }
            }
            """
        )

        try writeFile(at: agyConfig.appendingPathComponent("mcp/playwright/browser_click.json"), content: "{}")
        try writeFile(at: agyConfig.appendingPathComponent("mcp/playwright/browser_navigate.json"), content: "{}")
        try writeFile(at: agyConfig.appendingPathComponent("mcp/localdb/query_sql.json"), content: "{}")

        let snapshot = AgentCapabilitiesLoader.load(
            agentKind: .agy,
            homeDirectory: home
        )

        #expect(snapshot.mcpServers.map(\.name) == ["localdb", "playwright"])

        let playwright = try #require(snapshot.mcpServers.first { $0.name == "playwright" })
        #expect(playwright.detail == "npx @playwright/mcp")
        #expect(playwright.toolCount == 2)
        #expect(playwright.sourcePath.lastPathComponent == "mcp_config.json")

        let localdb = try #require(snapshot.mcpServers.first { $0.name == "localdb" })
        #expect(localdb.toolCount == 1)
        #expect(localdb.detail == nil)

        #expect(snapshot.tools.map(\.name) == ["browser_click", "browser_navigate", "query_sql"])
        #expect(snapshot.tools.first { $0.name == "browser_click" }?.source == "MCP: playwright")
        #expect(snapshot.tools.first { $0.name == "query_sql" }?.source == "MCP: localdb")
    }

    @Test("discovers OpenCode MCP servers and skills from project and global configs")
    func openCodeDiscovery() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("home", isDirectory: true)
        let project = root.appendingPathComponent("project", isDirectory: true)

        try writeFile(
            at: project.appendingPathComponent("opencode.json"),
            content: """
            {
              "mcp": {
                "filesystem": {
                  "command": ["npx", "-y", "@mcp/fs"]
                }
              }
            }
            """
        )

        try writeFile(
            at: home.appendingPathComponent(".config/opencode/opencode.json"),
            content: """
            {
              "mcp": {
                "remote": {
                  "url": "https://mcp.remote.dev"
                }
              }
            }
            """
        )

        try writeFile(
            at: home.appendingPathComponent(".config/opencode/skills/refactor/SKILL.md"),
            content: """
            ---
            name: refactor
            description: Safe refactoring workflow
            ---
            """
        )

        let snapshot = AgentCapabilitiesLoader.load(
            agentKind: .opencode,
            workingDirectory: project,
            homeDirectory: home
        )

        #expect(snapshot.mcpServers.map(\.name) == ["filesystem", "remote"])
        #expect(snapshot.mcpServers.first { $0.name == "filesystem" }?.detail == "npx -y @mcp/fs")
        #expect(snapshot.mcpServers.first { $0.name == "filesystem" }?.scope == .project)
        #expect(snapshot.mcpServers.first { $0.name == "remote" }?.detail == "https://mcp.remote.dev")
        #expect(snapshot.mcpServers.first { $0.name == "remote" }?.scope == .global)
        #expect(snapshot.skills.map(\.name) == ["refactor"])
    }

    @Test("discovers Claude session init tools and settings.json permissions.allow")
    func claudeToolsDiscovery() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("home", isDirectory: true)
        let project = root.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)

        let normalizedProjectPath = project.standardizedFileURL.resolvingSymlinksInPath().path
        let encodedDir = normalizedProjectPath.replacingOccurrences(of: "/", with: "-")
        let sessionFile = home
            .appendingPathComponent(".claude/projects", isDirectory: true)
            .appendingPathComponent(encodedDir, isDirectory: true)
            .appendingPathComponent("sess-123.jsonl")

        try writeFile(
            at: sessionFile,
            content: """
            {"type":"system","subtype":"init","session_id":"sess-123","tools":["Read","Edit","Bash"]}
            {"type":"user","message":{"content":"hello"}}
            """
        )

        try writeFile(
            at: project.appendingPathComponent(".claude/settings.json"),
            content: """
            {
              "permissions": {
                "allow": ["Bash(git status)", "Read"]
              }
            }
            """
        )

        try writeFile(
            at: home.appendingPathComponent(".claude/settings.json"),
            content: """
            {
              "permissions": {
                "allow": ["WebFetch"]
              }
            }
            """
        )

        let snapshot = AgentCapabilitiesLoader.load(
            agentKind: .claude,
            workingDirectory: project,
            externalSessionID: "sess-123",
            homeDirectory: home
        )

        #expect(snapshot.tools.map(\.name) == ["Bash", "Bash(git status)", "Edit", "Read", "WebFetch"])

        let readTool = try #require(snapshot.tools.first { $0.name == "Read" })
        #expect(readTool.scope == .session)
        #expect(readTool.source == "Session")

        let gitStatus = try #require(snapshot.tools.first { $0.name == "Bash(git status)" })
        #expect(gitStatus.scope == .project)
        #expect(gitStatus.source == "Allowed")

        let webFetch = try #require(snapshot.tools.first { $0.name == "WebFetch" })
        #expect(webFetch.scope == .global)
        #expect(webFetch.source == "Allowed")
    }

    @Test("honors custom config_path override in AgentPreset")
    func customConfigPathOverride() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("home", isDirectory: true)
        let customConfig = home.appendingPathComponent(".claude-custom", isDirectory: true)

        try writeFile(
            at: customConfig.appendingPathComponent("skills/work-skill/SKILL.md"),
            content: """
            ---
            name: work-skill
            description: From custom config_path
            ---
            """
        )
        try writeFile(
            at: customConfig.appendingPathComponent("settings.json"),
            content: """
            {
              "mcpServers": {
                "internal-api": {
                  "url": "https://internal.example.com/mcp"
                }
              }
            }
            """
        )

        let preset = AgentPreset(
            name: "Claude Work",
            command: "claude",
            configPath: "~/.claude-custom"
        )

        let snapshot = AgentCapabilitiesLoader.load(
            agentKind: .claude,
            preset: preset,
            homeDirectory: home
        )

        #expect(snapshot.skills.map(\.name) == ["work-skill"])
        #expect(snapshot.mcpServers.map(\.name) == ["internal-api"])
    }

    // MARK: - Helpers

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-capabilities-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func writeFile(at url: URL, content: String) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(content.utf8).write(to: url, options: .atomic)
    }
}
