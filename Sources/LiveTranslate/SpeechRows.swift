import SwiftUI

/// The choice of speech model and languages, and what they still need.
struct SpeechRows: View {
    /// Setup ticks off what is ready. Settings only shows what is missing.
    var isSetup = false
    /// Marked in the menu.
    var recommended: SpeechModel?

    var body: some View {
        SpeechModelPicker(recommended: recommended)
        SupportedLanguagesRow()
        SpokenLanguagePicker(showsNote: !isSetup)
        SpeakerLabelsToggle()
        ReadinessRow(part: .speech, showsReady: isSetup)
    }
}
