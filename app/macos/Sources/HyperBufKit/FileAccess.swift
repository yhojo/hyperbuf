// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Yasuo Hojo

import Foundation

public enum AccessError: Error, Equatable {
    /// Not an absolute path, or contains NUL or `..`.
    case invalidPath
    case notFound
    case notMarkdown
    /// Not a regular file, or its content is not text (contains NUL, or is not valid UTF-8).
    case notText
    /// Larger than `FileAccess.maxTextBytes`.
    case tooLarge
    /// A resource other than an image.
    case unsupportedResource
    case unreadable
    /// A warn path, so confirmation is needed (resources cannot be confirmed on the spot, so they are not loaded).
    case needsConfirmation
}

/// The file access granted to the Web core. All paths are absolute (docs/dev/file-access.md).
///
///  - Reads only `.md` and images (limited by extension), and text files for source buffers (limited by content and size)
///  - Symbolic links are resolved before judging
///  - The judgment (allow / warn) is `PathPolicy`. Paths the user typed or chose, already-judged external requests and restored sessions
///    are read without judging (`readMarkdown`). Resources (images) are always judged here on every load
public struct FileAccess: Sendable {
    public let policy: PathPolicy
    public let remembered: RememberedPaths
    /// Identity information of the version read (used by the editor integration to detect stale displays).
    public let fingerprints: FileFingerprints

    public init(policy: PathPolicy, remembered: RememberedPaths, fingerprints: FileFingerprints = FileFingerprints()) {
        self.policy = policy
        self.remembered = remembered
        self.fingerprints = fingerprints
    }

    public var home: String { policy.home }

    /// Turns an absolute path into its `realpath` form (existing ones only).
    public func canonical(_ path: String) throws -> String {
        guard path.hasPrefix("/"), !path.contains("\0"), !path.split(separator: "/").contains("..") else {
            throw AccessError.invalidPath
        }
        guard let real = PathUtil.canonicalPath(path) else { throw AccessError.notFound }
        return real
    }

    /// Judges (a nonexistent path is `notFound`).
    public func decide(_ path: String) throws -> PathPolicy.Decision {
        policy.decide(try canonical(path), remembered: remembered)
    }

    /// Reads Markdown. **Does not judge** (the user's intent, an already-judged external request, restoration).
    public func readMarkdown(_ path: String) throws -> String {
        guard path.hasSuffix(".md") else { throw AccessError.notMarkdown }
        let real = try canonical(path)
        guard real.hasSuffix(".md") else { throw AccessError.notMarkdown }  // The link target must be `.md` too
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: real)) else { throw AccessError.unreadable }
        fingerprints.record(path: real, data: data)
        return String(decoding: data, as: UTF8.self)
    }

    /// The largest text file shown as a source buffer. Larger files (a huge log, a data dump) are refused
    /// before they are read: the viewer shows a file whole, so the limit keeps memory and rendering bounded.
    public static let maxTextBytes = 1024 * 1024

    /// Reads a text file that is not Markdown, for a source buffer (the target of a link in a document;
    /// docs/dev/buffer-model.md §2.3). **Does not judge**, like `readMarkdown`: the Web core asks before following a link.
    ///
    /// What is a text file is decided by content, not by extension (`Makefile`, `Dockerfile`, …):
    /// a regular file of at most `maxTextBytes` that is valid UTF-8 and contains no NUL.
    /// The size is checked before reading, and the read itself is bounded, so a huge or growing file costs nothing.
    public func readText(_ path: String) throws -> String {
        let real = try canonical(path)
        // Only regular files: opening a FIFO or a device could block or never end
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: real) else {
            throw AccessError.unreadable
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else { throw AccessError.notText }
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        guard size <= Self.maxTextBytes else { throw AccessError.tooLarge }
        guard let handle = FileHandle(forReadingAtPath: real) else { throw AccessError.unreadable }
        defer { try? handle.close() }
        // One byte more than the limit, to notice a file that grew after the size check
        let data: Data
        do {
            data = try handle.read(upToCount: Self.maxTextBytes + 1) ?? Data()  // nil is the end of an empty file
        } catch {
            throw AccessError.unreadable
        }
        guard data.count <= Self.maxTextBytes else { throw AccessError.tooLarge }
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else { throw AccessError.notText }
        return text
    }

    /// An image referenced from a document. **Judges** (a warn path is not loaded).
    public func readResource(_ path: String) throws -> (data: Data, mime: String) {
        let ext = (path as NSString).pathExtension.lowercased()
        guard MimeType.imageExtensions.contains(ext) else { throw AccessError.unsupportedResource }
        let real = try canonical(path)
        guard policy.decide(real, remembered: remembered) == .allow else { throw AccessError.needsConfirmation }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: real), options: .mappedIfSafe) else {
            throw AccessError.unreadable
        }
        return (data, MimeType.forExtension(ext))
    }
}
