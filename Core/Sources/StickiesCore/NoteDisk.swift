import Foundation
import os

/// Runs `DiskOp`s one at a time, in order, off the main thread.
public actor NoteDisk {
    public struct Failure: Error, Sendable, CustomStringConvertible {
        public let op: DiskOp
        public let message: String
        public var description: String { message }
    }

    public let root: URL
    private let trash: @Sendable (URL) throws -> URL?
    /// Where trashed notes went this launch, so undo can put the same file back.
    private var trashedNotes: [String: URL] = [:]
    private let log = Logger(subsystem: "com.amalmehta.OrganizedStickies", category: "disk")

    /// `trash` defaults to the Finder Trash and returns where the item went;
    /// tests pass something local.
    public init(root: URL, trash: (@Sendable (URL) throws -> URL?)? = nil) {
        self.root = root
        self.trash = trash ?? { url in
            var result: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &result)
            return result as URL?
        }
    }

    /// Returns the ops that failed; the rest still ran.
    @discardableResult
    public func run(_ ops: [DiskOp]) -> [Failure] {
        var failures: [Failure] = []
        for op in ops {
            do { try perform(op) } catch {
                log.error("disk op failed: \(String(describing: op), privacy: .public) — \(error.localizedDescription, privacy: .public)")
                failures.append(Failure(op: op, message: error.localizedDescription))
            }
        }
        return failures
    }

    private func url(_ folder: String, _ file: String? = nil) -> URL {
        let dir = root.appendingPathComponent(folder, isDirectory: true)
        return file.map { dir.appendingPathComponent($0) } ?? dir
    }

    private func perform(_ op: DiskOp) throws {
        let fm = FileManager.default
        switch op {
        case let .write(folder, file, text, modified):
            try fm.createDirectory(at: url(folder), withIntermediateDirectories: true)
            let target = url(folder, file)
            try Data(text.utf8).write(to: target, options: .atomic)
            if let modified { try fm.setAttributes([.modificationDate: modified], ofItemAtPath: target.path) }
        case let .writeImage(file, data):
            try data.write(to: imageURL(file), options: .atomic)
        case let .copyImage(file, source):
            let target = try imageURL(file)
            if !fm.fileExists(atPath: target.path) { try fm.copyItem(at: source, to: target) }
        case let .trashImages(files):
            for file in files {
                let u = try imageURL(file)
                if fm.fileExists(atPath: u.path) { _ = try trash(u) }
            }
        case let .rename(folder, from, to):
            guard from != to else { return }
            try moveItem(url(folder, from), url(folder, to))
        case let .move(from, to, file, newFile):
            try fm.createDirectory(at: url(to), withIntermediateDirectories: true)
            try moveItem(url(from, file), url(to, newFile))
        case let .trashNote(folder, file):
            let u = url(folder, file)
            if fm.fileExists(atPath: u.path) { trashedNotes["\(folder)/\(file)"] = try trash(u) }
        case let .restoreNote(trashedFolder, trashedFile, folder, file, text, modified):
            try fm.createDirectory(at: url(folder), withIntermediateDirectories: true)
            let target = url(folder, file)
            if let from = trashedNotes.removeValue(forKey: "\(trashedFolder)/\(trashedFile)"), fm.fileExists(atPath: from.path) {
                try moveItem(from, target)
            } else {
                // The Trash was emptied, or it went there before this launch.
                try Data(text.utf8).write(to: target, options: .atomic)
                try fm.setAttributes([.modificationDate: modified], ofItemAtPath: target.path)
            }
        case let .makeFolder(name):
            try fm.createDirectory(at: url(name), withIntermediateDirectories: true)
        case let .renameFolder(from, to):
            try moveItem(url(from), url(to))
        case let .trashFolder(name):
            let u = url(name)
            if fm.fileExists(atPath: u.path) { _ = try trash(u) }
        case let .saveIndex(index):
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(index).write(to: root.appendingPathComponent(LibraryIndex.fileName), options: .atomic)
        }
    }

    /// Every picture file in `.images`, with its size in bytes. Reads the disk,
    /// so call it off the main thread.
    public nonisolated static func imageFiles(root: URL) -> [(name: String, bytes: Int)] {
        let dir = root.appendingPathComponent(NoteImages.folderName, isDirectory: true)
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])) ?? []
        return urls.compactMap { u in
            let values = try? u.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values?.isRegularFile == true, NoteImages.isSafeFileName(u.lastPathComponent) else { return nil }
            return (u.lastPathComponent, values?.fileSize ?? 0)
        }
    }

    /// The hidden `.images` folder, made on first use. File names are checked
    /// so a picture can only ever land inside it.
    private func imageURL(_ file: String) throws -> URL {
        guard NoteImages.isSafeFileName(file) else { throw CocoaError(.fileWriteInvalidFileName) }
        let dir = root.appendingPathComponent(NoteImages.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(file)
    }

    /// Move that tolerates case-only renames ("plan.md" → "Plan.md") on
    /// case-insensitive volumes.
    private func moveItem(_ a: URL, _ b: URL) throws {
        let fm = FileManager.default
        if a.path.lowercased() == b.path.lowercased() && a.path != b.path {
            let tmp = a.deletingLastPathComponent().appendingPathComponent(".rename-\(UUID().uuidString)")
            try fm.moveItem(at: a, to: tmp)
            try fm.moveItem(at: tmp, to: b)
        } else {
            try fm.moveItem(at: a, to: b)
        }
    }
}
