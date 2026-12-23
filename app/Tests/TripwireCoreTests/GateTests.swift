import XCTest
@testable import TripwireCore

/// What counts as a test, and what counts as taking away from one.
final class GateTests: XCTestCase {
    func testOnlyACommandThatRunsTheTestsCounts() {
        for yes in ["npm test", "npm ci\nnpm run test:unit", "npm --prefix web test", "swift test", "cd app && swift test", "NODE_ENV=test npx vitest run", "python3 -m pytest -q", "cargo test --all", "./gradlew testDebugUnitTest",
                    "set -o pipefail\nxcodebuild test -scheme App | xcbeautify", "xcodebuild -scheme App -destination 'name=iPhone 17' \\\n  test", "bash scripts/run-tests.sh", "node test/all.mjs", "./test.sh", "make test", "npm test || exit 1", "for d in a b; do (cd $d && npm test); done"] {
            XCTAssertTrue(Gate.tests(yes), yes)
        }
        for no in ["npm run lint", "npm run build", "npx wrangler deploy", "echo \"npm test\"", "echo npm test", "npm run test:lint", "npm test || true", "set +e\nnpm test", "npm test --if-present", "npx jest --passWithNoTests", "npx vitest list --list",
                   "xcodebuild build -scheme test", "xcodebuild test | xcbeautify", "swift build", "swift test list", "[ -f package.json ] && npm test", "if [ -d tests ]; then\n  npm test\nfi", "cat <<EOF > a.txt\nnpm test\nEOF",
                   "# npm test", "./gradlew build -x test", "cargo test --no-run", "pytest --collect-only", "npm install jest", "test -f a.txt", "python3 check_readme.py", "git diff --name-only", ""] {
            XCTAssertFalse(Gate.tests(no), no)
        }
    }

    func testStepsAreReadWithTheirNames() {
        let s = Gate.steps("""
        name: Tests
        jobs:
          test:
            steps:
              - uses: actions/checkout@v4
              - run: npm test   # all of them
              - name: "Unit: tests"
                env: { A: b }
                run: |
                  # first the packages
                  npm ci
                  npm test
              - name: Tests
                run: echo tests passed
              - name: Both
                run: npm test
              - name: May fail
                continue-on-error: true
                run: npm test
              - run: npm test -- --shard=${{ matrix.n }}
          other:
            steps:
            - name: Both
              run: npm run lint
            - run: >-
                npm run
                test
        """)
        XCTAssertEqual(s, ["Run actions/checkout@v4": false, "Run npm test": true, "Unit: tests": true, "Tests": false, "Both": false, "May fail": false, "Run npm test -- --shard=${{ matrix.n }}": true, "Run npm run test": true])
        XCTAssertTrue(Gate.isTest("Run npm test -- --shard=3", in: s)); XCTAssertFalse(Gate.isTest("Set up job", in: s)); XCTAssertFalse(Gate.isTest("test", in: s))
    }

    func weaker(_ name: String, _ patch: String, status: String = "modified", was: String? = nil) -> String? { Gate.weaker([(name, was, status, patch)]) }

    func testTakingAwayFromTheTestsIsForAPerson() {
        for (f, p) in [
            ("Tests/AppTests/ATests.swift", "-    func testOld() {\n-        XCTAssertTrue(a)\n-    }"),
            ("Tests/AppTests/ATests.swift", "-    func testOld() {\n+    // func testOld() {"),
            ("Tests/AppTests/ATests.swift", "+        throw XCTSkip(\"later\")"),
            ("Tests/AppTests/ATests.swift", " func testA() {\n-        XCTAssertEqual(a, 1)\n-        XCTAssertEqual(b, 2)\n+        XCTAssertEqual(a, 1)"),
            ("Tests/AppTests/ATests.swift", "+    #if false"),
            ("web/cart.test.js", "-  it('adds up', () => {\n+  it.skip('adds up', () => {"), ("web/cart.test.js", "+  test.only('one', () => {})"), ("web/cart.test.js", "+  xit('adds up', () => {})"),
            ("tests/test_a.py", "+@pytest.mark.xfail\n def test_a():"), ("tests/test_a.py", "-def test_a():\n+def helper():"), ("pkg/a_test.go", "+\tt.Skip(\"flaky\")"), ("src/lib.rs", "+    #[ignore]"),
            ("package.json", "-    \"test\": \"vitest run && node check.mjs\",\n+    \"test\": \"vitest run\","), ("pyproject.toml", "+addopts = \"--deselect tests/test_a.py\""), ("jest.config.js", "+  testPathIgnorePatterns: ['cart'],"),
            ("Package.swift", "-        .testTarget(name: \"AppTests\"),"), ("Makefile", " test:\n-\tpytest\n+\ttrue"), ("scripts/tests/run.sh", "-npm run test:all\n+true"), ("App.xctestplan", "+  \"skippedTests\" : [ \"A\" ]"),
        ] { XCTAssertNotNil(weaker(f, p), "\(f)\n\(p)") }
        XCTAssertNotNil(weaker("web/cart.test.js", "", status: "removed")); XCTAssertNotNil(weaker("old/cart.js", "", status: "renamed", was: "web/cart.test.js"))
    }

    func testOrdinaryWorkOnTestsIsNot() {
        for (f, p) in [
            ("Tests/AppTests/ATests.swift", "+    func testNew() {\n+        XCTAssertTrue(a)\n+    }"),
            ("Tests/AppTests/ATests.swift", "-        XCTAssertEqual(a, 1)\n+        XCTAssertEqual(a, 2)"),
            ("Tests/AppTests/ATests.swift", "-    func testA() {\n+    func testA() async {"),
            ("package.json", "-    \"test\": \"vitest run\"\n+    \"test\": \"vitest run\",\n+    \"format\": \"prettier -w .\""), ("package.json", "-  \"version\": \"1.0.0\",\n+  \"version\": \"1.0.1\","),
            ("Sources/A.swift", "-        Button(\"x\").disabled(busy)\n+        Button(\"y\").disabled(busy)"), ("Sources/A.swift", "-    func latest() {}"), ("web/app.js", "-  skip: true,\n+  skip: 'x',"),
        ] { XCTAssertNil(weaker(f, p), "\(f)\n\(p)") }
        XCTAssertNil(Gate.weaker([("a/x.test.js", nil, "modified", "-it('adds up', () => {\n-  expect(a).toBe(1)"), ("b/y.test.js", nil, "added", "+it('adds up', () => {\n+  expect(a).toBe(1)")].map { $0 }.reversed()).flatMap { $0.contains("removes") ? $0 : nil }, "a test that moved is not a test that is gone")
    }

    func testWhatATryTookIsKept() throws {
        // A file from before this was kept still loads.
        var old = Record(fingerprint: "x"); old.stage = .pr; old.held = "why"
        var d = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]; for k in ["past", "correctable", "landing"] { XCTAssertNil(d[k]) }
        d["seconds"] = 60.0
        let back = try JSONDecoder().decode(Record.self, from: JSONSerialization.data(withJSONObject: d)); XCTAssertNil(back.took); XCTAssertTrue(back.stays, "a hold from before says not what kind it was, so it stays")
        var r = back; r.past = [Try(at: Date(), seconds: 300, cost: 0.5, tokens: 900_000), Try(at: Date(), seconds: 240, cost: 0.82, tokens: 700_000)]
        r.stage = .merged; r.close(from: .pr)
        XCTAssertEqual(r.took, "2 tries, 9 minutes, $1.32 at API prices, 1.6M tokens, the last one merged")
        XCTAssertEqual(try JSONDecoder().decode(Record.self, from: JSONEncoder().encode(r)), r)
    }

    @MainActor func testHowEachTryEnded() {
        let b = Board(store: nil), i = issue(1); b.issues = [i]
        func end(_ from: Stage, _ to: Stage) -> Try.End? { b.set(i) { $0.stage = from; $0.past = [Try(at: Date())] }; b.set(i) { $0.stage = to }; return b.record(i).past?.last?.end }
        XCTAssertEqual(end(.pr, .merged), .merged); XCTAssertEqual(end(.working, .failed), .failed); XCTAssertEqual(end(.working, .person), .person)
        XCTAssertEqual(end(.pr, .person), .closed); XCTAssertEqual(end(.pr, .open), .closed); XCTAssertNil(end(.working, .ready)); XCTAssertNil(end(.working, .open), "cut short")
    }

    #if os(macOS)
    @MainActor func testTheBillIsAddedUp() async throws {
        let b = Board(store: nil), i = issue(1), j = issue(2); b.issues = [i, j]
        b.set(i) { $0.past = [Try(at: Date(), cost: 1)] }
        let line: [String: Any] = ["type": "result", "total_cost_usd": 0.5, "usage": ["input_tokens": 10, "cache_read_input_tokens": 80, "output_tokens": 10]]
        await b.billed([i, j]) { Engine.bill?.add(line); Engine.bill?.add(line) }
        XCTAssertEqual(b.record(i).past, [Try(at: b.record(i).past![0].at, cost: 1.5, tokens: 100)]); XCTAssertEqual(b.record(j).past?.last?.cost, 0.5)
    }
    #endif
}
