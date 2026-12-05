import CoreGraphics

/// Keeps the last parsed terminal screen, so moving the pointer over a screen that has not
/// changed does not parse it again. The key is the text area's AX value and frame: a change
/// to either parses again.
public struct ScreenBlockCache: Sendable {
    private struct Key: Equatable, Sendable {
        let value: String
        let frame: CGRect
    }

    public let registry: TUIProfileRegistry
    /// What tmux says about a screen of `rows` rows, asked once per parse and only when the
    /// rows are not padded to the screen width; `nil` when unknown (see `TmuxClients`).
    public let tmuxScreen: @Sendable (_ rows: Int) -> TmuxScreen?
    /// How many times a screen was parsed; for tests and diagnostics.
    public private(set) var parseCount = 0
    private var key: Key?
    private var parsed: ParsedScreen?

    public init(
        registry: TUIProfileRegistry = .standard,
        tmuxScreen: @escaping @Sendable (_ rows: Int) -> TmuxScreen? = { _ in nil }
    ) {
        self.registry = registry
        self.tmuxScreen = tmuxScreen
    }

    /// The parsed screen for a terminal text area's `AXValue`, split into rows by
    /// `AXScreenRows.split(_:)`, and its frame in AX coordinates.
    public mutating func screen(value: String, frame: CGRect) -> ParsedScreen {
        let key = Key(value: value, frame: frame)
        if key == self.key, let parsed { return parsed }
        let lines = AXScreenRows.split(value)
        // Padded rows give the width themselves, so tmux only adds its status bar, and only for
        // a client of exactly that size. Otherwise the widest row says nothing (rows end at
        // their last character, one may be joined with the next), so tmux's width is used, if
        // at most a few rows are longer than it: more means another window.
        var tmux: (columns: Int?, statusBar: StatusEdge?)?
        if let found = tmuxScreen(lines.count) {
            if let padded = AXScreenRows.paddedWidth(of: lines) {
                if found.columns == padded { tmux = (nil, found.statusBar) }
            } else {
                let tooLong = lines.filter { TerminalGrid(lines: [$0]).columns > found.columns }.count
                if tooLong <= max(2, lines.count / 10) { tmux = (found.columns, found.statusBar) }
            }
        }
        let screen = ParsedScreen(
            lines: lines, frame: frame, registry: registry,
            statusBar: tmux?.statusBar, columns: tmux?.columns
        )
        self.key = key
        parsed = screen
        parseCount += 1
        return screen
    }

    /// The block under `point` (AX coordinates) on that screen.
    public mutating func block(at point: CGPoint, value: String, frame: CGRect) -> TerminalTextBlock? {
        screen(value: value, frame: frame).block(at: point)
    }
}
