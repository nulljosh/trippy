import XCTest
@testable import TripwireCore

/// `fix.yml` checks the same paths on GitHub's machines as `GitHub.refuse` does in the app.
final class RefusedPathsTests: XCTestCase {
    func testTheWorkflowRefusesWhatTheAppRefuses() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let yaml = try String(contentsOf: root.appendingPathComponent(".github/workflows/fix.yml"), encoding: .utf8)
        func pattern(_ name: String) throws -> NSRegularExpression {
            let line = try XCTUnwrap(yaml.components(separatedBy: "\n").first { $0.hasPrefix("      \(name): '") })
            return try NSRegularExpression(pattern: String(line.dropFirst(name.count + 9).dropLast()), options: .caseInsensitive)
        }
        let refused = try pattern("REFUSED"), env = try pattern("ENV_FILES"), example = try pattern("EXAMPLES")
        func has(_ r: NSRegularExpression, _ f: String) -> Bool { r.firstMatch(in: f, range: NSRange(f.startIndex..., in: f)) != nil }
        let files = [".github/workflows/x.yml", ".github/actions/setup/run.sh", ".github/scripts/a.sh", ".github/CODEOWNERS", ".github/dependabot.yml", "deploy/action.yaml",
                     ".gitlab-ci.yml", ".circleci/config.yml", "ios/ci_scripts/ci_post_clone.sh", "fastlane/Fastfile", ".husky/pre-commit", "lefthook.yml", ".lefthook.yml",
                     ".vscode/tasks.json", ".claude/settings.json", ".mcp.json", ".env", "a/.env.local", ".dev.vars", ".npmrc", ".yarnrc.yml", ".netrc", "keys/id_ed25519",
                     "service-account-prod.json", "a.keystore", "x.pfx", "k/AuthKey.p8", ".aws/config",
                     "src/a.swift", ".github/ISSUE_TEMPLATE.md", ".env.example", ".dev.vars.example", "src/actions/cart.js", "web/credentials.html", "docs/env.md", "src/keys.ts"]
        for f in files {
            XCTAssertEqual(has(refused, f) || has(env, f) && !has(example, f), GitHub.refuse([f]) != nil, f)
        }
    }
}
