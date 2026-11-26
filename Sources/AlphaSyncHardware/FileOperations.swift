import Foundation
import AlphaSyncCore

public struct RecoveryOptions: Sendable {
    public let enabled: Bool
    public let folder: URL
    public let retentionDays: Int
    public init(enabled: Bool, folder: URL, retentionDays: Int) {
        self.enabled = enabled
        self.folder = folder
        self.retentionDays = retentionDays
    }
}

public struct PreparedChange: Identifiable, Sendable {
    public struct Item: Sendable {
        public let file: NeoFile
        public let original: Data
        public let replacement: Data
    }
    public let id = UUID()
    public let connection: UUID
    public let applet: NeoApplet
    public let items: [Item]
    public let title: String
    public let action: String
    public let explanation: String
}

public struct ChangeResult: Sendable {
    public let snapshot: NeoSnapshot
    public let recoveryFolder: URL?
}

public struct BackupResult: Sendable {
    public let saved: Int
    public let expected: Int
    public let folders: [URL]
    public let stopped: Bool
    public let failures: [String]
    public var complete: Bool { !stopped && failures.isEmpty && saved == expected }
}

extension DeviceService {
    public func prepareReplacement(file: NeoFileID, from source: URL, expectedFile: NeoFile? = nil,
                                   dictionaryConsent: String? = nil,
                                   stop: StopRequest? = nil) async throws -> PreparedChange {
        try await perform { access in
            try access.checkCancellation(stop)
            let snapshot = try access.snapshot(for: file.connection)
            guard let applet = snapshot.applets.first(where: { $0.id == file.applet }),
                  let node = applet.files.first(where: { $0.id == file }) else { throw NeoError.disconnected }
            if let expectedFile, expectedFile != node { throw NeoError.changedFile }
            let engine = try access.engine(for: file.connection)
            let limits = try engine.fileLimits(applet: file.applet)
            try access.checkCancellation(stop)
            let replacement = try FileCodec.converted(TextFiles.read(source), applet: file.applet, limits: limits, dictionaryConsent: dictionaryConsent)
            let memory = try engine.availableMemory()
            try access.checkCancellation(stop)
            try limits.validate(replacement.count, allocation: node.allocation, available: memory.ram)
            let original = try engine.readFile(applet: file.applet, index: file.index, expectedFile: node) {
                try access.checkCancellation(stop)
            }
            try access.checkCancellation(stop)
            return PreparedChange(connection: file.connection, applet: applet,
                                  items: [.init(file: node, original: original, replacement: replacement)],
                                  title: "Replace ‘\(node.displayName)’ on your Neo?", action: "Replace",
                                  explanation: "This will replace the text in the file with text from ‘\(source.lastPathComponent)’.  You can’t undo this.")
        }
    }

    public func prepareClear(connection: UUID, appletID: UInt16, files selected: Set<NeoFileID>?,
                             stop: StopRequest? = nil) async throws -> PreparedChange {
        try await perform { access in
            try access.checkCancellation(stop)
            let originalFiles: Set<NeoFile>?
            if let selected {
                let snapshot = try access.snapshot(for: connection)
                let files = snapshot.applets.first { $0.id == appletID }?.files ?? []
                let targets = Set(files.filter { selected.contains($0.id) })
                guard Set(targets.map(\.id)) == selected else { throw NeoError.disconnected }
                originalFiles = targets
            } else { originalFiles = nil }
            let snapshot = try access.update(connection, checkingCancellation: { try access.checkCancellation(stop) })
            guard let applet = snapshot.applets.first(where: { $0.id == appletID }), applet.canWrite else {
                throw NeoError.device("This applet’s files cannot be cleared by AlphaSync.")
            }
            let files = applet.files.filter { selected?.contains($0.id) ?? true }
            if let originalFiles, originalFiles != Set(files) { throw NeoError.changedFile }
            guard !files.isEmpty else { throw NeoError.disconnected }
            let engine = try access.engine(for: connection)
            let limits = try engine.fileLimits(applet: appletID)
            let empty = try FileCodec.converted("", applet: appletID, limits: limits)
            let items = try files.map { file in
                PreparedChange.Item(file: file, original: try engine.readFile(applet: appletID, index: file.id.index, expectedFile: file) {
                    try access.checkCancellation(stop)
                }, replacement: empty)
            }
            try access.checkCancellation(stop)
            let all = selected == nil
            let title = all ? "Clear all files in ‘\(applet.name)’ on your Neo?" : (files.count == 1 ? "Clear ‘\(files[0].displayName)’ on your Neo?" : "Clear \(files.count.formatted()) selected files on your Neo?")
            return PreparedChange(connection: connection, applet: applet, items: items,
                                  title: title, action: all ? "Clear All Files" : (files.count == 1 ? "Clear File" : "Clear Selected Files"),
                                  explanation: files.count == 1 ? "This will erase all text in the file, leaving it empty.  You can’t undo this." : "This will erase all text in these files, leaving them empty.  You can’t undo this.")
        }
    }

    public func apply(_ change: PreparedChange, recovery: RecoveryOptions, stop: StopRequest? = nil) async throws -> ChangeResult {
        try await perform { access in
            var completed = 0
            var folder: URL?
            do {
                try access.checkCancellation(stop)
                let engine = try access.engine(for: change.connection)
                let latest = try access.update(change.connection, checkingCancellation: { try access.checkCancellation(stop) })
                guard let applet = latest.applets.first(where: { $0.id == change.applet.id }), applet.canWrite else { throw NeoError.disconnected }
                guard change.items.allSatisfy({ item in applet.files.contains(item.file) }) else {
                    throw NeoError.device("A file’s details changed after the warning opened.  Review the current files and try again.")
                }
                // Recheck every original before saving recovery or beginning a multi-file clear.
                for item in change.items {
                    guard try engine.readFile(applet: applet.id, index: item.file.id.index, expectedFile: item.file, checkingCancellation: {
                        try access.checkCancellation(stop)
                    }) == item.original else {
                        throw NeoError.device("A file changed after the warning opened.  Review the current files and try again.")
                    }
                }
                folder = recovery.enabled ? try Self.saveRecovery(change, options: recovery,
                    checkingCancellation: { try access.checkCancellation(stop) }) : nil
                // Cancellation is honoured up to the first device write. The committed change then finishes and verifies.
                try access.checkCancellation(stop)
                for item in change.items {
                    try engine.writeFile(item.replacement, applet: applet.id, index: item.file.id.index,
                                         expectedOriginal: item.original, expectedFile: item.file,
                                         checkingCancellationBeforeWrite: {
                        if completed == 0 { try access.checkCancellation(stop) }
                    })
                    completed += 1
                }
                return ChangeResult(snapshot: try access.update(change.connection), recoveryFolder: folder)
            } catch {
                throw OperationFailure(error, action: .change, completedFiles: completed, recoveryFolder: folder)
            }
        }
    }

    public func create(connection: UUID, appletID: UInt16, from source: URL, dictionaryConsent: String? = nil,
                       stop: StopRequest? = nil) async throws -> NeoSnapshot {
        try await perform { access in
            var completed = 0
            do {
                try access.checkCancellation(stop)
                let name = source.deletingPathExtension().lastPathComponent
                _ = try NeoFileAttributes(name: name)
                let engine = try access.engine(for: connection)
                let limits = try engine.fileLimits(applet: appletID)
                let converted = try FileCodec.converted(TextFiles.read(source), applet: appletID, limits: limits, dictionaryConsent: dictionaryConsent)
                try access.checkCancellation(stop)
                _ = try engine.createFile(converted, name: name, applet: appletID,
                                          checkingCancellationBeforeWrite: { try access.checkCancellation(stop) })
                completed = 1
                return try access.update(connection)
            } catch let warning as DictionaryImportWarning {
                throw warning
            } catch {
                throw OperationFailure(error, action: .add, completedFiles: completed)
            }
        }
    }

    public func rename(_ file: NeoFileID, to name: String, expectedFile: NeoFile? = nil,
                       stop: StopRequest? = nil) async throws -> NeoSnapshot {
        try await perform { access in
            var completed = 0
            do {
                try access.checkCancellation(stop)
                let snapshot = try access.snapshot(for: file.connection)
                guard let applet = snapshot.applets.first(where: { $0.id == file.applet }),
                      let node = applet.files.first(where: { $0.id == file }) else { throw NeoError.disconnected }
                if let expectedFile, expectedFile != node { throw NeoError.changedFile }
                guard applet.canWrite else { throw NeoError.device("This applet’s files cannot be renamed by AlphaSync.") }
                _ = try NeoFileAttributes(name: name)
                try access.engine(for: file.connection).rename(applet: file.applet, index: file.index, to: name, expectedFile: node,
                                                               checkingCancellationBeforeWrite: { try access.checkCancellation(stop) })
                completed = 1
                return try access.update(file.connection)
            } catch {
                throw OperationFailure(error, action: .rename, completedFiles: completed)
            }
        }
    }

    public func export(_ files: [NeoFileID], to destination: URL, stop: StopRequest? = nil) async throws -> [URL] {
        try await export(files.map { ($0, nil) }, to: destination, stop: stop)
    }

    public func exportCapturedFiles(_ files: [NeoFile], to destination: URL, stop: StopRequest? = nil) async throws -> [URL] {
        try await export(files.map { ($0.id, $0) }, to: destination, stop: stop)
    }

    private func export(_ files: [(NeoFileID, NeoFile?)], to destination: URL, stop: StopRequest?) async throws -> [URL] {
        try await perform { access in
            var outputs: [URL] = []
            do {
                for (id, expectedFile) in files {
                    try access.checkCancellation(stop)
                    let snapshot = try access.snapshot(for: id.connection)
                    guard let applet = snapshot.applets.first(where: { $0.id == id.applet }),
                          let file = applet.files.first(where: { $0.id == id }) else { throw NeoError.disconnected }
                    if let expectedFile, file != expectedFile { throw NeoError.changedFile }
                    let raw = try access.engine(for: id.connection).readFile(applet: id.applet, index: id.index, expectedFile: file) {
                        try access.checkCancellation(stop)
                    }
                    try access.checkCancellation(stop)
                    let data = try TextFiles.utf8(FileCodec.text(raw, applet: applet))
                    try access.checkCancellation(stop)
                    let output = try AtomicFileStore.write(data, name: file.displayName,
                                                          extension: FileCodec.fileExtension(applet: id.applet), to: destination)
                    outputs.append(output)
                }
                return outputs
            } catch {
                throw ExportFailure(error, savedFiles: outputs, expectedFiles: files.count, destination: destination)
            }
        }
    }

    private static func saveRecovery(_ change: PreparedChange, options: RecoveryOptions,
                                     checkingCancellation: () throws -> Void) throws -> URL {
        try checkingCancellation()
        let root = options.folder.appendingPathComponent("Recovery Copies", isDirectory: true)
        let now = Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let pending = try AtomicFileStore.createFolder(in: root, name: formatter.string(from: now) + " " + String(UUID().uuidString.prefix(8)), incomplete: true)
        var records: [[String: Any]] = []
        for item in change.items {
            try checkingCancellation()
            let text = try FileCodec.text(item.original, applet: change.applet)
            let readable = try AtomicFileStore.write(TextFiles.utf8(text), name: item.file.displayName,
                                                    extension: FileCodec.fileExtension(applet: change.applet.id), to: pending)
            let raw = try AtomicFileStore.write(item.original, name: item.file.displayName, extension: "neo", to: pending)
            records.append(["name": item.file.displayName, "applet": Int(change.applet.id), "index": Int(item.file.id.index),
                            "text": readable.lastPathComponent, "raw": raw.lastPathComponent])
        }
        let record: [String: Any] = ["kind": "AlphaSyncRecoveryCopy", "formatVersion": 2, "createdAt": now, "files": records]
        try checkingCancellation()
        let metadata = try PropertyListSerialization.data(fromPropertyList: record, format: .xml, options: 0)
        try AtomicFileStore.write(metadata, name: ".recovery-information", extension: "plist", to: pending)
        let complete = try AtomicFileStore.completeFolder(pending)
        do { try AtomicFileStore.expireRecoveryCopies(in: root, olderThan: options.retentionDays, now: now,
                                                     checkingCancellation: checkingCancellation) }
        catch is CancellationError { throw CancellationError() }
        catch {
            let reason = NeoError.device("Older recovery copies could not be moved to Trash.  \(error.localizedDescription)")
            throw OperationFailure(reason, action: .change, recoveryFolder: complete)
        }
        return complete
    }
}
