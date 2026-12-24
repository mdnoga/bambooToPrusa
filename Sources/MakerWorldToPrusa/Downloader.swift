import BridgeCore
import Foundation

/// Downloads one file over HTTPS, checking every host it is sent to.
final class Downloader: NSObject, URLSessionDownloadDelegate {
    static let maxBytes: Int64 = 1 << 30
    private let approve: (URL) -> Bool
    private var approvedHosts: Set<String> = []
    private var continuation: CheckedContinuation<(Data, String?), Error>?
    private var failure: Error?
    private var result: (Data, String?)?

    init(approve: @escaping (URL) -> Bool) { self.approve = approve }

    private func allowed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        if BridgeLink.isTrusted(url) || approvedHosts.contains(host) { return true }
        guard approve(url) else { return false }
        approvedHosts.insert(host)
        return true
    }

    func fetch(_ url: URL) async throws -> (Data, String?) {
        guard allowed(url) else { throw CancellationError() }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { c in
            continuation = c
            session.downloadTask(with: url).resume()
        }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        if let url = newRequest.url, allowed(url) { completionHandler(newRequest); return }
        failure = newRequest.url?.scheme?.lowercased() == "https" ? CancellationError() : BridgeError("The download was sent to an address that isn't secure, so it was stopped.")
        completionHandler(nil)
        task.cancel()
    }

    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten n: Int64, totalBytesExpectedToWrite total: Int64) {
        if n > Self.maxBytes || total > Self.maxBytes { failure = BridgeError("This file is over 1 GB, so the download was stopped."); t.cancel() }
    }

    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo file: URL) {
        let status = (t.response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            failure = failure ?? BridgeError([401, 403, 410].contains(status) ? "MakerWorld's download link has expired. Go back to the page and click the button again." : "MakerWorld returned an error (\(status)). Try again in a moment.")
            return
        }
        do { result = (try Data(contentsOf: file), t.response?.suggestedFilename) } catch { failure = error }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let failure { continuation?.resume(throwing: failure) }
        else if let result { continuation?.resume(returning: result) }
        else { continuation?.resume(throwing: error ?? BridgeError("The download didn't finish.")) }
        continuation = nil
    }
}
