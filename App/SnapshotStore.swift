import Foundation

/// `recovery` holds one current file per open model, `versions` the history the user sees in Files.
final class SnapshotStore {
    static let keptVersions = 10
    static let keptAfterClosing = 3
    let versions: URL
    let recovery: URL
    let versionInterval: TimeInterval

    init(versions: URL, recovery: URL, versionInterval: TimeInterval = 5 * 60) throws {
        self.versions = versions
        self.recovery = recovery
        self.versionInterval = versionInterval
        for folder in [versions, recovery] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    /// Returns true when a new version was written as well.
    func save(uuid: UUID, name: String, data: Data) throws -> Bool {
        let folder = recovery.appendingPathComponent(uuid.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent("model.bbmodel"), options: .atomic)
        try Data(name.utf8).write(to: folder.appendingPathComponent("name.txt"), options: .atomic)
        if let newest = existingVersions(of: uuid).last, let date = modified(newest),
           abs(date.timeIntervalSinceNow) < versionInterval { return false }
        return try writeVersion(uuid: uuid, name: name, data: data)
    }

    func openModels() throws -> [(uuid: UUID, data: Data)] {
        try FileManager.default.contentsOfDirectory(at: recovery, includingPropertiesForKeys: nil)
            .compactMap { folder in
                guard let uuid = UUID(uuidString: folder.lastPathComponent),
                      let data = try? Data(contentsOf: folder.appendingPathComponent("model.bbmodel")) else { return nil }
                return (uuid, data, modified(folder.appendingPathComponent("model.bbmodel")) ?? .distantPast)
            }
            .sorted { (a: (UUID, Data, Date), b: (UUID, Data, Date)) in a.2 < b.2 }
            .map { ($0.0, $0.1) }
    }

    /// Keeps the last state as a version, then stops reopening the model.
    func release(uuid: UUID, keeping count: Int = keptVersions) throws {
        let folder = recovery.appendingPathComponent(uuid.uuidString)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        let data = try Data(contentsOf: folder.appendingPathComponent("model.bbmodel"))
        let name = (try? String(contentsOf: folder.appendingPathComponent("name.txt"), encoding: .utf8)) ?? ""
        _ = try writeVersion(uuid: uuid, name: name, data: data)
        try FileManager.default.removeItem(at: folder)
        removeOldVersions(of: uuid, keeping: count)
    }

    private func writeVersion(uuid: UUID, name: String, data: Data) throws -> Bool {
        if let newest = existingVersions(of: uuid).last, (try? Data(contentsOf: newest)) == data { return false }

        let safeName = String(name.map { $0.isLetter || $0.isNumber || "-_ ".contains($0) ? $0 : "_" }.prefix(60))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss.SSS"
        let file = "\(safeName.isEmpty ? "Unbenannt" : safeName) \(formatter.string(from: Date())) \(tag(uuid)).bbmodel"
        // The user can delete this folder in Files at any time
        try FileManager.default.createDirectory(at: versions, withIntermediateDirectories: true)
        try data.write(to: versions.appendingPathComponent(file), options: .atomic)
        removeOldVersions(of: uuid, keeping: Self.keptVersions)
        return true
    }

    private func removeOldVersions(of uuid: UUID, keeping count: Int) {
        for old in existingVersions(of: uuid).dropLast(count) { try? FileManager.default.removeItem(at: old) }
    }

    private func tag(_ uuid: UUID) -> String { String(uuid.uuidString.prefix(8)) }

    private func existingVersions(of uuid: UUID) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: versions, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasSuffix(" \(tag(uuid)).bbmodel") }
            .sorted { (modified($0) ?? .distantPast) < (modified($1) ?? .distantPast) }
    }

    private func modified(_ url: URL) -> Date? {
        try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
    }
}
