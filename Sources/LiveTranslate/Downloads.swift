import Foundation
import Observation

/// The downloads that are running, each with its own progress and error. They outlive the window they were started from.
@MainActor
@Observable
final class Downloads {
    typealias Fetch = @Sendable (ModelDownload, @escaping @Sendable (Double) -> Void) async throws -> Void

    static let shared = Downloads(fetch: { try await $0.fetch(progress: $1) }, onFinish: { await Readiness.shared.refresh() })

    /// From 0 to 1, only for those that are running.
    private(set) var progress: [ModelDownload: Double] = [:]
    private(set) var errors: [ModelDownload: String] = [:]
    @ObservationIgnored private var tasks: [ModelDownload: Task<Void, Never>] = [:]
    private let fetch: Fetch
    /// Runs before the progress goes away, so that nothing briefly shows as missing again.
    private let onFinish: @MainActor () async -> Void

    init(fetch: @escaping Fetch, onFinish: @escaping @MainActor () async -> Void = {}) {
        self.fetch = fetch
        self.onFinish = onFinish
    }

    /// How far those that are running have come together, by size. Nil when none is.
    func progress(of downloads: [ModelDownload]) -> Double? {
        let running = downloads.filter { progress[$0] != nil }
        if running.isEmpty { return nil }
        let sizes = running.map { Double($0.bytes ?? 200_000_000) }
        let done = zip(running, sizes).map { (progress[$0] ?? 0) * $1 }
        return done.reduce(0, +) / max(sizes.reduce(0, +), 1)
    }

    func start(_ downloads: [ModelDownload]) {
        for download in downloads where progress[download] == nil {
            progress[download] = 0
            errors[download] = nil
            tasks[download] = Task {
                do {
                    try await fetch(download) { fraction in
                        Task { @MainActor in self.advance(download, to: fraction) }
                    }
                } catch {
                    if !Task.isCancelled { errors[download] = error.localizedDescription }
                }
                await onFinish()
                progress[download] = nil
                tasks[download] = nil
            }
        }
    }

    func cancel(_ downloads: [ModelDownload]) {
        for download in downloads { tasks[download]?.cancel() }
    }

    /// Updates can arrive out of order, or after the end.
    private func advance(_ download: ModelDownload, to fraction: Double) {
        if let progress = progress[download], fraction > progress { self.progress[download] = fraction }
    }
}
