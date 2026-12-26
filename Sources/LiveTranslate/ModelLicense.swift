import AppKit
import SwiftUI

/// The license of a model that has to be accepted before it is downloaded.
struct ModelLicense: Equatable, Sendable {
    let name: String
    /// What it means for most people, in a sentence or two.
    let summary: String
    /// In the app's Licenses folder, without its extension.
    let file: String
    let page: URL
    let japanesePage: URL
    let registration: URL
    /// The license asks for these words in the app.
    let credit: String

    static let plamo = ModelLicense(
        name: "PLaMo Community License",
        summary: """
        Free for personal and academic use. Work use needs registration with Preferred Networks, or a paid license above \
        1 billion yen in yearly revenue.
        """,
        file: "PLaMo",
        page: URL(string: "https://plamo.preferredai.jp/info/plamo-community-license-en")!,
        japanesePage: URL(string: "https://plamo.preferredai.jp/info/plamo-community-license-ja")!,
        registration: URL(string: "https://forms.gle/mTL8tBLrMYXKNZD56")!,
        credit: "Built with PLaMo"
    )

    /// Nil when it cannot be read, such as outside the app that build-app.sh makes.
    var text: String? {
        Bundle.main.url(forResource: file, withExtension: "txt", subdirectory: "Licenses")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    /// For the About window, below what the app is for.
    func credits(after tagline: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let style: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph,
        ]
        let credits = NSMutableAttributedString(string: "\(tagline)\n\n\(credit)\n", attributes: style)
        credits.append(NSAttributedString(string: name, attributes: style.merging([.link: page]) { $1 }))
        return credits
    }
}

/// Downloads that wait for their license to be accepted.
struct LicenseRequest: Identifiable {
    let license: ModelLicense
    let downloads: [ModelDownload]
    var id: String { license.name }
}

/// Asks every time, so the answer is not stored.
struct LicenseSheet: View {
    let license: ModelLicense
    let accept: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let text = license.text
        VStack(alignment: .leading, spacing: 12) {
            Text(license.name).font(.headline)
            Text(license.summary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(text ?? "The license couldn’t be read, so this can’t be downloaded. Try installing Yakku again.")
                    .font(.callout)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(.background.secondary, in: .rect(cornerRadius: 6))
            HStack(spacing: 12) {
                Link("Japanese version", destination: license.japanesePage)
                Link("Register for work use", destination: license.registration)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                // Not the default button, so that Return alone does not accept it.
                Button("Accept and Download") {
                    accept()
                    dismiss()
                }
                .disabled(text == nil)
            }
        }
        .padding(20)
        .frame(width: 560, height: 460)
    }
}
