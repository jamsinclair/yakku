/// What to listen to: everything this Mac plays, or one app by its bundle ID. Saved as a string.
enum AudioSource: Hashable, RawRepresentable {
    case everything
    case app(String)

    static let everythingName = "All Audio"

    init(rawValue: String) { self = rawValue == "*" ? .everything : .app(rawValue) }
    var rawValue: String { if case let .app(id) = self { id } else { "*" } }
}
