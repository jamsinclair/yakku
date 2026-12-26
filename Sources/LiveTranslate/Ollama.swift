import Foundation

/// Models the user has in Ollama, for more choice than the app offers itself.
enum Ollama {
    private static let server = URL(string: "http://localhost:11434/api")!

    /// The models it has downloaded, or nil when it is not running.
    static func installedModels() async -> [String]? {
        struct Reply: Decodable {
            struct Model: Decodable { let name: String }
            let models: [Model]
        }
        let request = URLRequest(url: server.appending(path: "tags"), timeoutInterval: 3)
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return nil }
        return try? JSONDecoder().decode(Reply.self, from: data).models.map(\.name).sorted()
    }

    /// Only PLaMo's languages are known. Any other model gets the benefit of the doubt.
    static func supports(_ source: Locale.Language?, into target: Locale.Language, with model: String) -> Bool {
        !PLaMo.matches(model) || PLaMo.supports(source, into: target)
    }

    /// Calls `partial` with the growing translation, and returns the whole one.
    static func translate(
        _ original: String, with model: String, from language: Locale.Language, into target: Locale.Language,
        context: [Translator.Pair], style: Translator.Style, limit: Int, partial: @MainActor (String) -> Void
    ) async throws -> String {
        let isPLaMo = PLaMo.matches(model)
        let instructions = isPLaMo
            ? try PLaMo.settings(from: language, into: target)
            : style.instructions(from: language.englishName, into: target.englishName)
        // PLaMo cannot be told that a sentence may continue on the next line.
        let prepare = { (text: String) in isPLaMo ? text.joiningLines(in: language) : text }
        var messages = [Message(role: "system", content: instructions)]
        for pair in context {
            messages.append(Message(role: "user", content: prepare(pair.original)))
            messages.append(Message(role: "assistant", content: pair.translation))
        }
        messages.append(Message(role: "user", content: prepare(original)))

        var request = URLRequest(url: server.appending(path: "chat"), timeoutInterval: 60)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(Request(
            model: model, messages: messages, options: .init(num_predict: limit, stop: isPLaMo ? PLaMo.stopMarkers : nil)
        ))
        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200: break
            case 404: throw Failed.missing(model)
            default: throw Failed.stopped
            }
            var translation = ""
            for try await line in bytes.lines {
                translation += try JSONDecoder().decode(Reply.self, from: Data(line.utf8)).message.content
                await partial(translation)
            }
            try Task.checkCancellation()
            return translation.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch let error as URLError where error.code != .cancelled {
            throw error.code == .cannotConnectToHost ? Failed.closed : Failed.stopped
        } catch is DecodingError {
            throw Failed.stopped // It reports errors in the middle of a reply in another format.
        }
    }

    private enum Failed: LocalizedError {
        case closed, stopped, missing(String)

        var errorDescription: String? {
            switch self {
            case .closed: "Ollama isn’t running."
            case .stopped: "Ollama couldn’t translate this."
            case let .missing(model): "Ollama doesn’t have \(model)."
            }
        }
    }

    private struct Message: Codable {
        let role: String
        let content: String
    }

    private struct Request: Encodable {
        let model: String
        let messages: [Message]
        var stream = true
        var think = false
        var keep_alive = "30m"
        let options: Options

        struct Options: Encodable {
            var temperature = 0.0
            var num_ctx = 4096
            let num_predict: Int
            let stop: [String]?
        }
    }

    private struct Reply: Decodable { let message: Message }
}
