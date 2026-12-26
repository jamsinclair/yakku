import Foundation

enum GemmaPrompt {
    /// Follows the chat template in Google's own model files. llama.cpp cannot apply it for us.
    static func pieces(instructions: String, context: [Translator.Pair], message: String, skipsThinking: Bool) -> [PromptPiece] {
        var pieces = [PromptPiece(text: "<bos>", isMarkup: true)]
        func add(_ role: String, _ content: String) {
            pieces.append(PromptPiece(text: "<|turn>\(role)\n", isMarkup: true))
            pieces.append(PromptPiece(text: content.trimmingCharacters(in: .whitespacesAndNewlines), isMarkup: false))
            pieces.append(PromptPiece(text: "<turn|>\n", isMarkup: true))
        }
        add("system", instructions)
        for pair in context {
            add("user", pair.original)
            add("model", pair.translation)
        }
        add("user", message)
        // An empty thought keeps the larger model from thinking first. The smaller one does without.
        pieces.append(PromptPiece(text: "<|turn>model\n" + (skipsThinking ? "<|channel>thought\n<channel|>" : ""), isMarkup: true))
        return pieces
    }
}
