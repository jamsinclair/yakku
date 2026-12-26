import Foundation
import llama
import Synchronization

/// Runs a model inside the app, whichever one it is. It works on its own queue, because every step blocks until the GPU is done.
actor LlamaRunner {
    static let shared = LlamaRunner()

    private let queue = DispatchSerialQueue(label: "tokyo.jamie.Yakku.llama", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private var loaded: (model: LocalModel, session: LlamaSession)?
    private var unloading: Task<Void, Never>?

    /// Calls `partial` with the growing translation, and returns the whole one. Stops soon after its task is cancelled.
    nonisolated func translate(
        _ original: String, with model: LocalModel, from language: Locale.Language, into target: Locale.Language,
        context: [Translator.Pair], style: Translator.Style, limit: Int, partial: @MainActor (String) -> Void
    ) async throws -> String {
        let (texts, continuation) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(1))
        // Waiting for `partial` inside the actor would let another translation in, halfway through this one.
        async let translation = generate(
            original, with: model, from: language, into: target, context: context, style: style, limit: limit, into: continuation
        )
        for await text in texts { await partial(text) }
        return try await translation
    }

    /// Frees the memory. The model loads again when it is next needed.
    func unload() {
        unloading?.cancel()
        loaded = nil
    }

    /// llama.cpp crashes if a model is still loaded when the process exits, so this makes sure that none is.
    private static let unloadsAtExit: Void = {
        atexit {
            LlamaSession.isExiting.store(true, ordering: .relaxed)
            shared.queue.sync { shared.assumeIsolated { $0.unload() } }
        }
    }()

    private func generate(
        _ original: String, with model: LocalModel, from language: Locale.Language, into target: Locale.Language,
        context: [Translator.Pair], style: Translator.Style, limit: Int, into texts: AsyncStream<String>.Continuation
    ) throws -> String {
        defer { texts.finish() }
        try Task.checkCancellation()
        var context = context[...]
        // Written before the model is loaded, which would be for nothing if it does not know the language.
        var pieces = try model.prompt(for: original, from: language, into: target, context: Array(context), style: style)
        let session = try session(for: model)
        defer { unloadWhenIdle() }
        var prompt = session.tokens(of: pieces)
        while prompt.count + limit > LlamaSession.contextSize && context.popFirst() != nil {
            pieces = try model.prompt(for: original, from: language, into: target, context: Array(context), style: style)
            prompt = session.tokens(of: pieces)
        }
        return try session.generate(after: prompt, in: style == .live ? .live : .polished, limit: limit) { texts.yield($0) }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func session(for model: LocalModel) throws -> LlamaSession {
        if let loaded, loaded.model == model { return loaded.session }
        loaded = nil // Frees the old model first.
        guard model.isInstalled else { throw NotDownloaded(model: model) }
        let session = try LlamaSession(model)
        Self.unloadsAtExit
        loaded = (model, session)
        return session
    }

    private func unloadWhenIdle() {
        unloading?.cancel()
        unloading = Task {
            try? await Task.sleep(for: .seconds(30 * 60))
            if !Task.isCancelled { unload() }
        }
    }

    private struct NotDownloaded: LocalizedError {
        let model: LocalModel
        var errorDescription: String? { "\(model.name) hasn’t been downloaded." }
    }
}

/// One model in memory. Not thread safe.
private final class LlamaSession {
    static let contextSize = 4_096
    /// Stops a translation that is running, so that quitting does not have to wait for it.
    static let isExiting = Atomic(false)

    /// Prompts that start in different ways are kept apart, or each would push out the other.
    enum Memory: llama_seq_id, CaseIterable { case live, polished }

    private let model: OpaquePointer
    private let vocabulary: OpaquePointer
    private let context: OpaquePointer
    private let batch: OpaquePointer
    private let sampler: UnsafeMutablePointer<llama_sampler>
    private let name: String
    private let batchSize: Int
    /// Tokens that end a translation, besides those that the model file says do.
    private let stops: Set<llama_token>
    private var helper: LlamaHelper?
    /// What the context holds. The next prompt often starts the same way, and that part need not be read again.
    private var remembered: [Memory: [llama_token]] = [:]

    init(_ local: LocalModel) throws {
        llama_log_set({ _, _, _ in }, nil)
        guard let model = llama_model_load_from_file(local.file.path, llama_model_default_params()) else {
            throw LlamaError.cannotLoad(local.name)
        }
        var parameters = llama_context_default_params()
        parameters.n_ctx = UInt32(Self.contextSize)
        parameters.n_batch = UInt32(local.batchSize)
        parameters.n_ubatch = UInt32(local.batchSize)
        parameters.n_seq_max = UInt32(Memory.allCases.count)
        parameters.kv_unified = true // They share the space, which is plenty for both.
        // Lets a remembered prompt be shortened to the part that is the same.
        parameters.swa_full = true
        guard let context = llama_init_from_model(model, parameters) else {
            llama_model_free(model)
            throw LlamaError.cannotLoad(local.name)
        }
        self.model = model
        self.context = context
        name = local.name
        batchSize = local.batchSize
        let vocabulary = llama_model_get_vocab(model)!
        self.vocabulary = vocabulary
        stops = Set(local.stopMarkers.flatMap { Self.tokens(of: $0, isMarkup: true, in: vocabulary) })
        batch = llama_batch_ext_init(context)
        sampler = llama_sampler_init_greedy()
        helper = local.helper.flatMap { LlamaHelper(file: $0.destination, for: context, parameters: parameters) }
    }

    deinit {
        helper = nil // It uses this context.
        llama_sampler_free(sampler)
        llama_batch_ext_free(batch)
        llama_free(context)
        llama_model_free(model)
    }

    func tokens(of pieces: [PromptPiece]) -> [llama_token] {
        pieces.flatMap { Self.tokens(of: $0.text, isMarkup: $0.isMarkup, in: vocabulary) }
    }

    private static func tokens(of text: String, isMarkup: Bool, in vocabulary: OpaquePointer) -> [llama_token] {
        let length = Int32(text.utf8.count)
        // There is never more than one token for each byte.
        return [llama_token](unsafeUninitializedCapacity: Int(length) + 1) { buffer, count in
            count = Int(max(llama_tokenize(vocabulary, text, length, buffer.baseAddress, length + 1, false, isMarkup), 0))
        }
    }

    func generate(after prompt: [llama_token], in memory: Memory, limit: Int, partial: (String) -> Void) throws -> String {
        guard prompt.count + limit <= Self.contextSize else { throw LlamaError.tooLong(name) }
        for other in Memory.allCases where other != memory {
            if prompt.count + limit + remembered[other, default: []].count > Self.contextSize { forget(other) }
        }
        // The last token always has to be read again, to find out what comes next.
        var known = zip(prompt.dropLast(), remembered[memory, default: []]).prefix { $0 == $1 }.count
        if llama_memory_seq_rm(llama_get_memory(context), memory.rawValue, llama_pos(known), -1) {
            remembered[memory] = Array(prompt[..<known])
        } else {
            forget(memory)
            known = 0
        }
        while known < prompt.count {
            try checkCancellation()
            let end = min(known + batchSize, prompt.count)
            try read(prompt[known..<end], into: memory)
            known = end
        }

        var bytes: [UInt8] = []
        var count = 0
        var next = llama_sampler_sample(sampler, context, -1)
        helper?.follow(context, at: -1)
        while count < limit, !isEnd(next) {
            bytes += text(of: next)
            count += 1
            // A character can be split over several tokens.
            if let text = String(validating: bytes, as: UTF8.self) { partial(text) }
            if count == limit { break }
            try checkCancellation()

            let guesses = helper?.guess(after: next, at: remembered[memory, default: []].count, in: memory.rawValue, limit: limit - count) ?? []
            try read([next] + guesses, into: memory, checking: true)
            // Each guess is right if it is what the model itself would have said there.
            var right = 0
            next = llama_sampler_sample(sampler, context, 0)
            while right < guesses.count, next == guesses[right], !isEnd(next) {
                bytes += text(of: next)
                count += 1
                right += 1
                next = llama_sampler_sample(sampler, context, Int32(right))
            }
            helper?.follow(context, at: Int32(right))
            if right < guesses.count { try forgetLast(guesses.count - right, of: memory) }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func isEnd(_ token: llama_token) -> Bool { llama_vocab_is_eog(vocabulary, token) || stops.contains(token) }

    private func checkCancellation() throws {
        if Self.isExiting.load(ordering: .relaxed) { throw CancellationError() }
        try Task.checkCancellation()
    }

    /// Afterwards the model can say what follows the last token, or with `checking` what follows each of them.
    private func read(_ tokens: ArraySlice<llama_token>, into memory: Memory, checking: Bool = false) throws {
        let start = remembered[memory, default: []].count
        llama_batch_ext_clear(batch)
        for (offset, token) in tokens.enumerated() {
            let index = llama_batch_ext_add_token(batch, memory.rawValue, token)
            var position = llama_pos(start + offset)
            llama_batch_ext_set_pos(batch, index, &position)
            if checking || offset == tokens.count - 1 { llama_batch_ext_set_output_logits(batch, index, true) }
        }
        guard llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0 else {
            Memory.allCases.forEach(forget)
            throw LlamaError.failed(name)
        }
        remembered[memory, default: []] += tokens
    }

    private func forgetLast(_ count: Int, of memory: Memory) throws {
        remembered[memory]?.removeLast(count)
        guard llama_memory_seq_rm(llama_get_memory(context), memory.rawValue, llama_pos(remembered[memory, default: []].count), -1) else {
            forget(memory)
            throw LlamaError.failed(name)
        }
    }

    private func forget(_ memory: Memory) {
        llama_memory_seq_rm(llama_get_memory(context), memory.rawValue, -1, -1) // Never fails for all of it.
        remembered[memory] = nil
    }

    private func text(of token: llama_token) -> [UInt8] {
        var buffer = [CChar](repeating: 0, count: 256)
        let count = llama_token_to_piece(vocabulary, token, &buffer, Int32(buffer.count), 0, false)
        return buffer.prefix(Int(max(count, 0))).map(UInt8.init(bitPattern:))
    }
}

/// Guesses what the model will say next (multi-token prediction). It reads the model's own memory of the conversation, so it has
/// nothing to read itself. This follows `common_speculative_impl_draft_mtp` in llama.cpp, for models that share memory.
private final class LlamaHelper {
    /// More are wrong too often to be worth checking.
    private static let guessCount = 3

    private let model: OpaquePointer
    private let context: OpaquePointer
    private let batch: OpaquePointer
    private let sampler: UnsafeMutablePointer<llama_sampler>
    /// The model's state of mind after the last word that is certain.
    private var state: [Float]

    /// Nil when it cannot be used, for example because it was never downloaded.
    init?(file: URL, for main: OpaquePointer, parameters: llama_context_params) {
        guard FileManager.default.fileExists(atPath: file.path),
              let model = llama_model_load_from_file(file.path, llama_model_default_params()) else { return nil }
        var parameters = parameters
        parameters.ctx_type = LLAMA_CONTEXT_TYPE_MTP
        parameters.ctx_other = main
        parameters.n_batch = 32
        parameters.n_ubatch = 32
        let width = llama_model_n_embd_nextn(model)
        guard width > 0, width == llama_model_n_embd_nextn(llama_get_model(main)),
              let context = llama_init_from_model(model, parameters) else {
            llama_model_free(model)
            return nil
        }
        self.model = model
        self.context = context
        batch = llama_batch_ext_init(context)
        sampler = llama_sampler_init_greedy()
        state = [Float](repeating: 0, count: Int(width))
        llama_set_embeddings_nextn(main, true, true)
        llama_set_embeddings_nextn(context, true, true)
    }

    deinit {
        llama_sampler_free(sampler)
        llama_batch_ext_free(batch)
        llama_free(context)
        llama_model_free(model)
    }

    /// Continues from what `source` made of the token at `index` in its last batch.
    func follow(_ source: OpaquePointer, at index: Int32) {
        guard let row = llama_get_embeddings_nextn_ith(source, index) else { return }
        state = Array(UnsafeBufferPointer(start: row, count: state.count))
    }

    func guess(after token: llama_token, at position: Int, in sequence: llama_seq_id, limit: Int) -> [llama_token] {
        var guesses: [llama_token] = []
        var last = token
        while guesses.count < min(Self.guessCount, limit) {
            llama_batch_ext_clear(batch)
            let index = llama_batch_ext_add_token(batch, sequence, last)
            // Gemma's helper expects the same position for every guess.
            var position = llama_pos(position)
            llama_batch_ext_set_pos(batch, index, &position)
            llama_batch_ext_set_output_logits(batch, index, true)
            let isDone = state.withUnsafeBufferPointer {
                llama_batch_ext_set_embd_state(batch, index, llama_embd(data: $0.baseAddress, n_rows: 1, n_embd: $0.count))
                    && llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0
            }
            guard isDone else { break }
            last = llama_sampler_sample(sampler, context, index)
            guesses.append(last)
            follow(context, at: index)
        }
        return guesses
    }
}

private enum LlamaError: LocalizedError {
    case cannotLoad(String), tooLong(String), failed(String)

    var errorDescription: String? {
        switch self {
        case let .cannotLoad(name): "\(name) couldn’t be loaded. There may not be enough free memory."
        case let .tooLong(name): "This passage is too long for \(name)."
        case let .failed(name): "\(name) stopped working on a translation."
        }
    }
}
