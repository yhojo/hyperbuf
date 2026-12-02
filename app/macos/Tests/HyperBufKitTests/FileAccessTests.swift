// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Yasuo Hojo

import Foundation
import Testing

@testable import HyperBufKit

@Suite struct FileAccessTests {
    private func access(_ t: TempProject, warn: [String] = [], allow: [String] = []) -> FileAccess {
        FileAccess(
            policy: PathPolicy(home: t.real, warn: warn, allow: allow),
            remembered: RememberedPaths(url: t.url.appendingPathComponent("state/r.json")))
    }

    @Test func readsAbsoluteMarkdown() throws {
        let t = try TempProject(files: ["docs/a.md": "# A\n"])
        defer { t.remove() }
        #expect(try access(t).readMarkdown(t.url.path + "/docs/a.md") == "# A\n")
    }

    @Test func rejectsRelativeTraversalAndNul() throws {
        let t = try TempProject(files: ["a.md": "x"])
        defer { t.remove() }
        let a = access(t)
        #expect(throws: AccessError.invalidPath) { try a.readMarkdown("a.md") }
        #expect(throws: AccessError.invalidPath) { try a.readMarkdown(t.url.path + "/../a.md") }
        #expect(throws: AccessError.invalidPath) { try a.readMarkdown(t.url.path + "/a.md\0.md") }
        #expect(throws: AccessError.notFound) { try a.readMarkdown(t.url.path + "/none.md") }
        #expect(throws: AccessError.notMarkdown) { try a.readMarkdown(t.url.path + "/a.txt") }
    }

    @Test func markdownReadingDoesNotJudgeTheWarnPaths() throws {
        // Paths the user typed or chose, already-judged external requests and restored sessions are read without judging
        let t = try TempProject(files: ["w/a.md": "warned"])
        defer { t.remove() }
        let a = access(t, warn: [t.real + "/w"])
        #expect(try a.readMarkdown(t.url.path + "/w/a.md") == "warned")
        #expect(try a.decide(t.url.path + "/w/a.md") != .allow)
    }

    @Test func aSymlinkToANonMarkdownTargetIsRefused() throws {
        let t = try TempProject(files: ["secret.txt": "s", "ok.md": "ok"])
        defer { t.remove() }
        try FileManager.default.createSymbolicLink(
            at: t.url.appendingPathComponent("link.md"), withDestinationURL: t.url.appendingPathComponent("secret.txt"))
        let a = access(t)
        #expect(throws: AccessError.notMarkdown) { try a.readMarkdown(t.url.path + "/link.md") }
    }

    @Test func readsTextFilesByContentNotByExtension() throws {
        let t = try TempProject(files: [
            "src/a.ts": "const a = 1;\n", "Makefile": "all:\n", "日本語.txt": "こんにちは", "empty": "",
        ])
        defer { t.remove() }
        let a = access(t)
        #expect(try a.readText(t.url.path + "/src/a.ts") == "const a = 1;\n")
        #expect(try a.readText(t.url.path + "/Makefile") == "all:\n")
        #expect(try a.readText(t.url.path + "/日本語.txt") == "こんにちは")
        #expect(try a.readText(t.url.path + "/empty") == "")
        #expect(throws: AccessError.invalidPath) { try a.readText("a.ts") }
        #expect(throws: AccessError.invalidPath) { try a.readText(t.url.path + "/src/../Makefile") }
        #expect(throws: AccessError.notFound) { try a.readText(t.url.path + "/none.ts") }
    }

    @Test func textReadingRefusesBinaryAndNonFiles() throws {
        let t = try TempProject(files: ["dir/x.txt": "x"])
        defer { t.remove() }
        try Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01]).write(to: t.url.appendingPathComponent("image.txt"))
        try Data("abc\0def".utf8).write(to: t.url.appendingPathComponent("nul.txt"))
        try Data([0x82, 0xA0, 0x82, 0xA2]).write(to: t.url.appendingPathComponent("sjis.txt"))  // Shift_JIS
        #expect(mkfifo(t.url.path + "/pipe", 0o600) == 0)
        let a = access(t)
        #expect(throws: AccessError.notText) { try a.readText(t.url.path + "/image.txt") }
        #expect(throws: AccessError.notText) { try a.readText(t.url.path + "/nul.txt") }
        #expect(throws: AccessError.notText) { try a.readText(t.url.path + "/sjis.txt") }
        #expect(throws: AccessError.notText) { try a.readText(t.url.path + "/dir") }
        // A FIFO is refused without opening it (opening would block until a writer appears)
        #expect(throws: AccessError.notText) { try a.readText(t.url.path + "/pipe") }
    }

    @Test func textReadingRefusesLargeFiles() throws {
        let t = try TempProject()
        defer { t.remove() }
        let limit = FileAccess.maxTextBytes
        try Data(repeating: 0x61, count: limit).write(to: t.url.appendingPathComponent("max.log"))
        try Data(repeating: 0x61, count: limit + 1).write(to: t.url.appendingPathComponent("big.log"))
        let a = access(t)
        #expect(try a.readText(t.url.path + "/max.log").utf8.count == limit)
        #expect(throws: AccessError.tooLarge) { try a.readText(t.url.path + "/big.log") }
    }

    @Test func textReadingDoesNotJudgeTheWarnPaths() throws {
        // The Web core asks (`checkAccess`) before following a link; reload and session restore read without asking again
        let t = try TempProject(files: ["w/a.json": "{}"])
        defer { t.remove() }
        let a = access(t, warn: [t.real + "/w"])
        #expect(try a.readText(t.url.path + "/w/a.json") == "{}")
        #expect(try a.decide(t.url.path + "/w/a.json") != .allow)
    }

    @Test func recordsFingerprints() throws {
        let t = try TempProject(files: ["a.md": "abc"])
        defer { t.remove() }
        let a = access(t)
        _ = try a.readMarkdown(t.url.path + "/a.md")
        #expect(a.fingerprints.get(t.real + "/a.md")?.size == 3)
    }

    @Test func resourcesAreJudgedAndOnlyImages() throws {
        let t = try TempProject(files: ["img/p.png": "PNG", "w/q.png": "PNG", "n.txt": "x"])
        defer { t.remove() }
        let a = access(t, warn: [t.real + "/w"])
        let ok = try a.readResource(t.url.path + "/img/p.png")
        #expect(ok.mime == "image/png")
        #expect(throws: AccessError.needsConfirmation) { try a.readResource(t.url.path + "/w/q.png") }
        #expect(throws: AccessError.unsupportedResource) { try a.readResource(t.url.path + "/n.txt") }
        #expect(throws: AccessError.invalidPath) { try a.readResource("img/p.png") }
    }

    @Test func rememberedPathsAllowResources() throws {
        let t = try TempProject(files: ["w/q.png": "PNG"])
        defer { t.remove() }
        let a = access(t, warn: [t.real + "/w"])
        #expect(a.remembered.add(t.real + "/w"))
        #expect(try a.readResource(t.url.path + "/w/q.png").mime == "image/png")
    }
}
