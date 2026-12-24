import Foundation

public enum OutputFile {
    static let key = "saveFolder"

    public static var defaultFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/MakerWorld for Prusa", isDirectory: true)
    }

    /// Where converted models are saved. Changed from the app's window.
    public static func folder(in defaults: UserDefaults = .standard) -> URL {
        defaults.string(forKey: key).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultFolder
    }

    public static func setFolder(_ url: URL, in defaults: UserDefaults = .standard) {
        if url.standardizedFileURL.path == defaultFolder.standardizedFileURL.path { defaults.removeObject(forKey: key) }
        else { defaults.set(url.path, forKey: key) }
    }

    /// Saves to the chosen folder. If that is missing or can't be written, uses the fallback and
    /// says so. A missing chosen folder is never created: it may be on an unplugged drive.
    public static func save(_ data: Data, name: String, chosen: URL, fallback: URL = defaultFolder) throws -> (url: URL, note: String?) {
        if chosen.standardizedFileURL.path == fallback.standardizedFileURL.path { return (try save(data, name: name, in: fallback), nil) }
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: chosen.path, isDirectory: &isFolder), isFolder.boolValue,
           let url = try? save(data, name: name, in: chosen) { return (url, nil) }
        return (try save(data, name: name, in: fallback),
                "Your save folder \"\(chosen.lastPathComponent)\" isn't available, so this model was saved in \"\(fallback.lastPathComponent)\" in Downloads.")
    }

    /// Writes without ever replacing an existing file.
    static func save(_ data: Data, name: String, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for n in 1...999 {
            let url = folder.appendingPathComponent(n == 1 ? "\(name).3mf" : "\(name) \(n).3mf")
            do { try data.write(to: url, options: .withoutOverwriting); return url }
            catch CocoaError.fileWriteFileExists { continue }
        }
        throw BridgeError("Too many copies of \"\(name)\" are already saved in \(folder.path).")
    }
}
