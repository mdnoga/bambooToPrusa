import Foundation

public struct BridgeError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Parses the link behind MakerWorld's "Open in Bambu Studio" button.
public enum BridgeLink {
    static let schemes = ["bambustudioopen://", "bambustudio://"]
    static let trustedDomains = ["makerworld.com", "bblmw.com"]

    public static func parse(_ link: String) throws -> URL {
        guard let scheme = schemes.first(where: { link.lowercased().hasPrefix($0) }) else {
            throw BridgeError("This isn't an Open in Bambu Studio link.")
        }
        var rest = String(link.dropFirst(scheme.count))
        for prefix in ["open/?file=", "open?file="] where rest.lowercased().hasPrefix(prefix) {
            rest = String(rest.dropFirst(prefix.count))
        }
        // Only decode when the whole address was encoded: a plain address may
        // hold a signature whose own %XX sequences must survive.
        if !rest.contains("://"), let decoded = rest.removingPercentEncoding { rest = decoded }
        // macOS can swallow the colon of a nested, unencoded "https://".
        if rest.hasPrefix("https//") { rest = "https://" + rest.dropFirst(7) }
        guard let url = URL(string: rest), let host = url.host, !host.isEmpty else {
            throw BridgeError("The link from MakerWorld didn't contain a download address.")
        }
        guard url.scheme?.lowercased() == "https" else {
            throw BridgeError("The download address isn't secure (HTTPS), so it was not opened.")
        }
        return url
    }

    public static func isTrusted(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return trustedDomains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// A safe file name, without extension.
    public static func safeName(_ raw: String) -> String {
        var name = raw
        if name.lowercased().hasSuffix(".3mf") { name = String(name.dropLast(4)) }
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        name = name.components(separatedBy: bad).joined(separator: " ")
        name = name.split(separator: " ").joined(separator: " ")
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return name.isEmpty ? "MakerWorld model" : String(name.prefix(100))
    }
}
