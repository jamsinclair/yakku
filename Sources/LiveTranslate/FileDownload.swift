import CryptoKit
import Foundation

/// Downloads one large file. It continues where it stopped, even after a restart, and only puts the file in place once
/// its contents are known to be right.
struct FileDownload: Sendable {
    let source: URL
    let destination: URL
    let bytes: Int64
    let sha256: String
    /// How long to wait after each dropped connection in a row that brought nothing new. Long enough in total for Wi-Fi
    /// to come back.
    var waits: [Duration] = [.seconds(2), .seconds(4), .seconds(8), .seconds(16), .seconds(32)]

    private var partFile: URL { destination.appendingPathExtension("part") }

    /// Without what an interrupted download already fetched.
    var bytesLeft: Int64 { bytes - ((try? size()) ?? 0) }

    /// `progress` gets the number of bytes so far.
    func run(progress: @escaping @Sendable (Int64) -> Void) async throws {
        let folder = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: partFile.path) { try Data().write(to: partFile) }
        let free = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        // Leaves some room, because a full disk causes trouble everywhere.
        let needed = try bytes - size() + 1_000_000_000
        if let free, free < needed { throw Failed.noSpace(needed) }

        var waited = 0
        while try size() < bytes {
            let before = try size()
            do {
                try await Transfer(source: source, file: partFile, progress: progress).run()
                guard try size() > before else { throw Failed.damaged }
                waited = 0
            } catch let error as URLError where error.code != .cancelled {
                // Connections do drop during a download this long. Give up only when trying again gets nowhere.
                if try size() > before { waited = 0 }
                guard waited < waits.count else { throw error }
                try await Task.sleep(for: waits[waited])
                waited += 1
            }
            try Task.checkCancellation()
        }
        guard try size() == bytes, try hash() == sha256 else {
            try FileManager.default.removeItem(at: partFile)
            throw Failed.damaged
        }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: partFile, to: destination)
    }

    private func size() throws -> Int64 {
        try (FileManager.default.attributesOfItem(atPath: partFile.path)[.size] as? NSNumber)?.int64Value ?? 0
    }

    private func hash() throws -> String {
        let handle = try FileHandle(forReadingFrom: partFile)
        defer { try? handle.close() }
        var hash = SHA256()
        while try autoreleasepool(invoking: {
            guard let data = try handle.read(upToCount: 8 << 20), !data.isEmpty else { return false }
            hash.update(data: data)
            return true
        }) { try Task.checkCancellation() }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    fileprivate enum Failed: LocalizedError {
        case damaged, noSpace(Int64), refused(Int)

        var errorDescription: String? {
            switch self {
            case .damaged: "The download was damaged. Try again."
            case let .noSpace(bytes): "Not enough free space. The download needs \(bytes.formatted(.byteCount(style: .file)))."
            case let .refused(status): "The server refused the download (error \(status))."
            }
        }
    }
}

/// One attempt, which adds to what the file already holds. The delegate methods all run on the session's serial queue.
private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let source: URL
    private let handle: FileHandle
    private let progress: @Sendable (Int64) -> Void
    private var received: Int64
    private var reported: Int64 = 0
    private var failure: (any Error)?
    private var continuation: CheckedContinuation<Void, any Error>?

    init(source: URL, file: URL, progress: @escaping @Sendable (Int64) -> Void) throws {
        self.source = source
        self.progress = progress
        handle = try FileHandle(forWritingTo: file)
        received = try Int64(handle.seekToEnd())
    }

    func run() async throws {
        var request = URLRequest(url: source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        if received > 0 { request.setValue("bytes=\(received)-", forHTTPHeaderField: "Range") }
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                continuation = $0
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(
        _: URLSession, dataTask _: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        do {
            switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
            case 206: break
            case 200: // The server starts over.
                try handle.truncate(atOffset: 0)
                received = 0
            case let status: throw FileDownload.Failed.refused(status)
            }
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            try handle.write(contentsOf: data)
            received += Int64(data.count)
            if received - reported > 5_000_000 {
                reported = received
                progress(received)
            }
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError error: (any Error)?) {
        try? handle.close()
        if let error = failure ?? error { continuation?.resume(throwing: error) } else { continuation?.resume() }
        continuation = nil
    }
}
