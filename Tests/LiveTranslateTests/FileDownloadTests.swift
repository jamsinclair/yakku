import CryptoKit
import Foundation
import Network
import Synchronization
import Testing
@testable import LiveTranslate

struct FileDownloadTests {
    private let contents = Data((0..<4_000).map { UInt8($0 % 251) })
    private let short = [Duration](repeating: .milliseconds(10), count: 5)

    private func download(from server: FlakyServer, waits: [Duration]) -> FileDownload {
        let folder = FileManager.default.temporaryDirectory.appending(path: "FileDownloadTests-\(UUID().uuidString)")
        let hash = SHA256.hash(data: contents).map { String(format: "%02x", $0) }.joined()
        return FileDownload(
            source: server.address, destination: folder.appending(path: "model"), bytes: Int64(contents.count), sha256: hash, waits: waits
        )
    }

    private func remove(_ download: FileDownload) {
        try? FileManager.default.removeItem(at: download.destination.deletingLastPathComponent())
    }

    @Test func waitsLongerEachTimeByDefault() {
        let download = FileDownload(source: URL(filePath: "/"), destination: URL(filePath: "/"), bytes: 0, sha256: "")
        #expect(download.waits == [2, 4, 8, 16, 32].map { .seconds($0) })
    }

    @Test func triesAgainUntilTheConnectionWorks() async throws {
        let server = try await FlakyServer(contents) { [contents] in $0 < 3 ? 0 : contents.count }
        defer { server.stop() }
        let download = download(from: server, waits: short)
        defer { remove(download) }

        let start = ContinuousClock.now
        try await download.run { _ in }

        #expect(ContinuousClock.now - start >= .milliseconds(30))
        #expect(try Data(contentsOf: download.destination) == contents)
        #expect(server.ranges == [nil, nil, nil, nil])
    }

    /// Only two waits, so this works only if new bytes start the count again.
    @Test func resumesAndStartsCountingAgainAfterNewBytes() async throws {
        let server = try await FlakyServer(contents) { [contents] attempt in
            switch attempt {
            case 0, 2, 4: 1_000
            case 1, 3, 5: 0
            default: contents.count
            }
        }
        defer { server.stop() }
        let download = download(from: server, waits: Array(short.prefix(2)))
        defer { remove(download) }

        try await download.run { _ in }

        #expect(try Data(contentsOf: download.destination) == contents)
        #expect(server.ranges == [nil, 1_000, 1_000, 2_000, 2_000, 3_000, 3_000])
    }

    @Test func givesUpAfterTheLastWait() async throws {
        let server = try await FlakyServer(contents) { _ in 0 }
        defer { server.stop() }
        let download = download(from: server, waits: short)
        defer { remove(download) }

        await #expect(throws: URLError.self) { try await download.run { _ in } }
        #expect(server.ranges.count == 6)
    }

    /// The attempt that brought bytes is followed by the first wait, so it and five empty ones make six.
    @Test func givesUpWhenNothingMoreArrives() async throws {
        let server = try await FlakyServer(contents) { $0 == 0 ? 1_000 : 0 }
        defer { server.stop() }
        let download = download(from: server, waits: short)
        defer { remove(download) }

        await #expect(throws: URLError.self) { try await download.run { _ in } }
        #expect(server.ranges == [nil, 1_000, 1_000, 1_000, 1_000, 1_000])
        #expect(download.bytesLeft == 3_000)
    }

    @Test func cancellingEndsAWait() async throws {
        let server = try await FlakyServer(contents) { _ in 0 }
        defer { server.stop() }
        let download = download(from: server, waits: [.seconds(60)])
        defer { remove(download) }

        let task = Task { try await download.run { _ in } }
        while server.ranges.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(500)) // Time for the failure to arrive and the wait to begin.
        let start = ContinuousClock.now
        task.cancel()

        // A cancelled transfer would throw a URLError, so this also shows that it was waiting.
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(server.ranges.count == 1)
    }
}

/// A web server on this Mac that breaks connections when told to.
private final class FlakyServer: Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "FlakyServer")
    private let contents: Data
    private let answer: @Sendable (Int) -> Int
    private let seen = Mutex<[Int?]>([])

    /// For each request so far, where it asked to start from.
    var ranges: [Int?] { seen.withLock { $0 } }

    var address: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)/model")! }

    /// `answer` says how much of the body to send before closing, for each request counted from 0. Every reply has
    /// headers, because URLSession asks again by itself when it gets none, which would upset the counts.
    init(_ contents: Data, answer: @escaping @Sendable (Int) -> Int) async throws {
        self.contents = contents
        self.answer = answer
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: queue)
            read(connection, soFar: Data())
        }
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, any Error>) in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready: ready.resume()
                case let .failed(error): ready.resume(throwing: error)
                default: return
                }
                listener.stateUpdateHandler = nil
            }
            listener.start(queue: queue)
        }
    }

    func stop() { listener.cancel() }

    private func read(_ connection: NWConnection, soFar: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            let request = soFar + (data ?? Data())
            if request.range(of: Data("\r\n\r\n".utf8)) != nil {
                reply(to: String(decoding: request, as: UTF8.self), on: connection)
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                read(connection, soFar: request)
            }
        }
    }

    private func reply(to request: String, on connection: NWConnection) {
        let from = request.firstMatch(of: /Range: bytes=(\d+)-/).flatMap { Int($0.1) }
        let attempt = seen.withLock { seen in
            seen.append(from)
            return seen.count - 1
        }
        let start = from ?? 0
        var head = from == nil ? "HTTP/1.1 200 OK\r\n" : "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes \(start)-\(contents.count - 1)/\(contents.count)\r\n"
        head += "Content-Type: application/octet-stream\r\nContent-Length: \(contents.count - start)\r\nConnection: close\r\n\r\n"
        let body = contents.dropFirst(start).prefix(answer(attempt))
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { [queue] _ in
            // Closing at once can lose what was just sent.
            queue.asyncAfter(deadline: .now() + .milliseconds(50)) { connection.cancel() }
        })
    }
}
