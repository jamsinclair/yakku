import Foundation

extension String {
    /// Shortens runs like "いやいやいやいやいや" to "いやいや". Speech models can get caught repeating a sound such as
    /// laughter, and the translator would then spend seconds on it. Repeated digits stay, so 1000000 is safe.
    func collapsingRepeats() -> String {
        guard let regex = try? Regex(#"(.{1,12}?)\1{3,}"#, as: (Substring, Substring).self) else { return self }
        return replacing(regex) { match in
            let unit = match.output.1
            let isNumber = unit.allSatisfy { $0.isNumber || ",.，．".contains($0) }
            return isNumber ? String(match.output.0) : String(unit + unit)
        }
    }
}
