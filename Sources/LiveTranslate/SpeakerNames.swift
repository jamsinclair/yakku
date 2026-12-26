import SwiftUI

/// The voice whose name is edited first.
struct SpeakerToName: Identifiable {
    let id: Speaker
}

/// Names the people in the captions. It is attached to the toolbar, because the captions move while people talk.
struct SpeakerNames: View {
    let listener: Listener
    let first: Speaker
    /// What is being typed, until it is saved.
    @State private var drafts: [Speaker: String] = [:]
    @FocusState private var focused: Speaker?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ViewThatFits(in: .vertical) {
            rows
            ScrollView { rows }
        }
        .frame(width: 280)
        .frame(maxHeight: 420)
        .onAppear { focused = first }
        .onChange(of: focused) { old, _ in if let old { save(old) } }
        .onSubmit { dismiss() }
        .onExitCommand {
            drafts = [:]
            dismiss()
        }
        .onDisappear { drafts.keys.forEach(save) }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(listener.speakers, id: \.self) { speaker in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    SpeakerDot(speaker: listener.session.person(speaker))
                    VStack(alignment: .leading, spacing: 3) {
                        TextField(speaker.name, text: text(of: speaker), prompt: Text(verbatim: speaker.name))
                            .textFieldStyle(.roundedBorder)
                            .focused($focused, equals: speaker)
                        // To tell who it is.
                        Text(verbatim: latestWords(of: speaker))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
            }
        }
        .padding(16)
    }

    private func text(of speaker: Speaker) -> Binding<String> {
        Binding {
            let name = listener.session.name(of: speaker)
            return drafts[speaker] ?? (name == speaker.name ? "" : name)
        } set: {
            drafts[speaker] = $0
        }
    }

    private func save(_ speaker: Speaker) {
        guard let draft = drafts.removeValue(forKey: speaker) else { return }
        listener.rename(speaker, to: draft)
    }

    private func latestWords(of speaker: Speaker) -> String {
        guard let passage = listener.captions.last(where: { $0.speaker == speaker }) else { return "" }
        return passage.translation.isEmpty ? passage.joinedOriginal : passage.translation
    }
}

struct SpeakerDot: View {
    let speaker: Speaker?

    private static let colors: [Color] = [.blue, .orange, .purple, .green, .pink, .teal, .brown]

    private var color: Color {
        if case let .number(number) = speaker { Self.colors[(number - 1) % Self.colors.count] } else { .gray }
    }

    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7).accessibilityHidden(true)
    }
}
