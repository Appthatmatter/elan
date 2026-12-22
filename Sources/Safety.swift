import Foundation

/// Automatic copy of everything to a folder YOU choose (iCloud Drive, Files…). It survives deleting the app,
/// losing the phone or an AltStore reinstall, which the backups inside the app don't.
enum BackupFolder {
    private static let bookmarkKey = "backupFolderBookmark"
    private static let lastKey = "backupFolderLast"
    private static let errorKey = "backupFolderError"
    static let fileName = "Elan-backup.json"

    static var isSet: Bool { UserDefaults.standard.data(forKey: bookmarkKey) != nil }
    static var lastBackup: Date? { UserDefaults.standard.object(forKey: lastKey) as? Date }
    static var failed: Bool { UserDefaults.standard.bool(forKey: errorKey) }
    static var isDue: Bool { isSet && (lastBackup.map { Date().timeIntervalSince($0) > 6 * 3600 } ?? true) }

    static func remember(_ folder: URL) -> Bool {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        guard let mark = try? folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else { return false }
        UserDefaults.standard.set(mark, forKey: bookmarkKey)
        UserDefaults.standard.removeObject(forKey: lastKey)
        return true
    }

    static func forget() {
        [bookmarkKey, lastKey, errorKey].forEach { UserDefaults.standard.removeObject(forKey: $0) }
    }

    /// Writes the latest copy, plus one file per month so an old state can still be recovered.
    @discardableResult
    static func write(_ payload: Data) -> Bool {
        guard let mark = UserDefaults.standard.data(forKey: bookmarkKey) else { return false }
        var stale = false
        guard let folder = try? URL(resolvingBookmarkData: mark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            UserDefaults.standard.set(true, forKey: errorKey)
            return false
        }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        if stale, let fresh = try? folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: bookmarkKey)
        }
        let c = Calendar.current.dateComponents([.year, .month], from: Date())
        let monthly = String(format: "Elan-backup-%04d-%02d.json", c.year ?? 0, c.month ?? 0)
        var ok = true
        for name in [fileName, monthly] {
            var coordError: NSError?
            NSFileCoordinator().coordinate(writingItemAt: folder.appendingPathComponent(name), options: .forReplacing,
                                           error: &coordError) { url in
                do { try payload.write(to: url, options: .atomic) } catch { ok = false }
            }
            if coordError != nil { ok = false }
        }
        UserDefaults.standard.set(!ok, forKey: errorKey)
        if ok { UserDefaults.standard.set(Date(), forKey: lastKey) }
        return ok
    }
}

/// Apps signed with a free Apple ID stop opening after 7 days unless AltStore renews them.
enum Signing {
    /// End date written in the app's provisioning profile. nil in the simulator, or when the date has passed although
    /// the app is running (AltStore can renew without touching this file, so the date is then meaningless).
    static let expiry: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let raw = try? Data(contentsOf: url), let d = expiry(in: raw), d > Date() else { return nil }
        return d
    }()

    static func expiry(in profile: Data) -> Date? {
        guard let a = profile.range(of: Data("<?xml".utf8)),
              let b = profile.range(of: Data("</plist>".utf8), in: a.lowerBound..<profile.endIndex) else { return nil }
        let plist = profile.subdata(in: a.lowerBound..<b.upperBound)
        let obj = (try? PropertyListSerialization.propertyList(from: plist, options: [], format: nil)) as? [String: Any]
        return obj?["ExpirationDate"] as? Date
    }
}
