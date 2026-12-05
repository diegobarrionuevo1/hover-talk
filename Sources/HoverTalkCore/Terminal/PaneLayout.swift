/// A rectangle of grid cells that one program draws into, such as a tmux pane.
public struct Pane: Equatable, Sendable {
    public let rows: ClosedRange<Int>
    public let columns: ClosedRange<Int>

    public init(rows: ClosedRange<Int>, columns: ClosedRange<Int>) {
        self.rows = rows
        self.columns = columns
    }

    public func contains(_ cell: CellPosition) -> Bool {
        rows.contains(cell.row) && columns.contains(cell.column)
    }
}

/// What a pane holds, as far as reading goes.
public enum PaneKind: Equatable, Sendable {
    /// A program's screen, read through a `TUIProfile`.
    case program
    /// A row that `PaneLayout` peeled off the first or last row of the screen across its full
    /// width, such as tmux's status bar. Never read.
    case tmuxStatus
}

/// The screen edge a terminal multiplexer's status bar is drawn on.
public enum StatusEdge: Hashable, Sendable {
    case top
    case bottom
}

/// A pane and what it holds.
public struct ClassifiedPane: Equatable, Sendable {
    public let pane: Pane
    public let kind: PaneKind

    public init(pane: Pane, kind: PaneKind) {
        self.pane = pane
        self.kind = kind
    }
}

/// Finds the panes of a terminal screen from the divider lines drawn between them (tmux's
/// default single-line borders).
public enum PaneLayout {
    /// `│` and its junctions. `┃` (U+2503) is deliberately absent: OpenCode draws it as a
    /// message gutter. Rounded corners (`╭╮╰╯`) are box borders, not dividers.
    static let verticalDividers: Set<Character> = ["\u{2502}", "\u{251C}", "\u{2524}", "\u{253C}", "\u{252C}", "\u{2534}"]
    /// `─` and its junctions.
    static let horizontalDividers: Set<Character> = ["\u{2500}", "\u{251C}", "\u{2524}", "\u{253C}", "\u{252C}", "\u{2534}"]

    /// The panes of `classify(_:)`, without their kinds.
    public static func detect(_ grid: TerminalGrid) -> [Pane] {
        classify(grid).map(\.pane)
    }

    /// Splits the whole grid recursively. Inside a rectangle, the first column with a vertical
    /// divider glyph on every row splits it; otherwise the first row with a horizontal divider
    /// glyph on every column does. Divider cells belong to no pane. A divider must span at
    /// least two cells. When neither exists, the top row and then the bottom row (such as a
    /// tmux status bar) are tried once as a pane of their own; that is kept only if the rest
    /// then splits. Panes are listed in split order: left before right, top before bottom.
    ///
    /// A peeled row is `.tmuxStatus` when it spans every column and is the grid's first or
    /// last row; every other pane is `.program`.
    ///
    /// With `statusBar`, that edge row is the `.tmuxStatus` pane whether or not the rest splits,
    /// since a window without splits has no divider to give the bar away; the rest is then
    /// split without peeling further rows. Only a caller that knows tmux draws a bar there
    /// (see `TmuxClients`) passes it.
    ///
    /// With `tolerance`, for a screen known to be tmux's, a divider may have a few rows or
    /// columns that are blank or another border glyph (up to a tenth, at least one, and the
    /// glyph or blank only: text is never a gap): Ghostty's text of a tmux screen can lose a
    /// divider cell on a row it joined with the next one.
    public static func classify(_ grid: TerminalGrid, statusBar: StatusEdge? = nil, tolerance: Bool = false) -> [ClassifiedPane] {
        guard grid.rowCount > 0, grid.columns > 0 else { return [] }
        let last = grid.rowCount - 1
        let columns = 0...(grid.columns - 1)
        guard let statusBar, grid.rowCount >= 2 else {
            return split(Pane(rows: 0...last, columns: columns), in: grid, allowPeel: true, tolerance: tolerance)
        }
        switch statusBar {
        case .top:
            return [ClassifiedPane(pane: Pane(rows: 0...0, columns: columns), kind: .tmuxStatus)]
                + split(Pane(rows: 1...last, columns: columns), in: grid, allowPeel: false, tolerance: tolerance)
        case .bottom:
            return split(Pane(rows: 0...(last - 1), columns: columns), in: grid, allowPeel: false, tolerance: tolerance)
                + [ClassifiedPane(pane: Pane(rows: last...last, columns: columns), kind: .tmuxStatus)]
        }
    }

    private static func split(_ rect: Pane, in grid: TerminalGrid, allowPeel: Bool, tolerance: Bool) -> [ClassifiedPane] {
        let (top, bottom) = (rect.rows.lowerBound, rect.rows.upperBound)
        let (left, right) = (rect.columns.lowerBound, rect.columns.upperBound)

        if rect.rows.count >= 2, let column = rect.columns.first(where: { column in
            isDivider(cells: rect.rows.map { grid.character(row: $0, column: column) ?? " " }, glyphs: verticalDividers, tolerance: tolerance)
        }) {
            return split(rows: top, bottom, columns: left, column - 1, in: grid, tolerance: tolerance)
                + split(rows: top, bottom, columns: column + 1, right, in: grid, tolerance: tolerance)
        }
        if rect.columns.count >= 2, let row = rect.rows.first(where: { row in
            isDivider(cells: rect.columns.map { grid.character(row: row, column: $0) ?? " " }, glyphs: horizontalDividers, tolerance: tolerance)
        }) {
            return split(rows: top, row - 1, columns: left, right, in: grid, tolerance: tolerance)
                + split(rows: row + 1, bottom, columns: left, right, in: grid, tolerance: tolerance)
        }
        // A one-row rest never yields more than one pane, so peeling needs at least three rows.
        if allowPeel, rect.rows.count >= 3 {
            let belowTop = split(Pane(rows: (top + 1)...bottom, columns: rect.columns), in: grid, allowPeel: false, tolerance: tolerance)
            if belowTop.count > 1 { return [peeled(row: top, of: rect, in: grid)] + belowTop }

            let aboveBottom = split(Pane(rows: top...(bottom - 1), columns: rect.columns), in: grid, allowPeel: false, tolerance: tolerance)
            if aboveBottom.count > 1 { return aboveBottom + [peeled(row: bottom, of: rect, in: grid)] }
        }
        return [ClassifiedPane(pane: rect, kind: .program)]
    }

    private static func peeled(row: Int, of rect: Pane, in grid: TerminalGrid) -> ClassifiedPane {
        let isScreenEdge = (row == 0 || row == grid.rowCount - 1) && rect.columns == 0...(grid.columns - 1)
        return ClassifiedPane(pane: Pane(rows: row...row, columns: rect.columns), kind: isScreenEdge ? .tmuxStatus : .program)
    }

    /// Splits the rectangle between the given bounds, or returns nothing when it is empty
    /// (a divider on the edge of its parent).
    private static func split(rows top: Int, _ bottom: Int, columns left: Int, _ right: Int, in grid: TerminalGrid, tolerance: Bool) -> [ClassifiedPane] {
        guard top <= bottom, left <= right else { return [] }
        return split(Pane(rows: top...bottom, columns: left...right), in: grid, allowPeel: true, tolerance: tolerance)
    }

    /// Whether the cells along a row or column are a divider: every one a divider glyph, or with
    /// `tolerance` all but a tenth of them (at least one), the others blank or any border glyph.
    private static func isDivider(cells: [Character], glyphs: Set<Character>, tolerance: Bool) -> Bool {
        let missing = cells.filter { !glyphs.contains($0) }
        if missing.isEmpty { return true }
        guard tolerance, missing.count <= max(1, cells.count / 10), missing.count < cells.count else { return false }
        return missing.allSatisfy { $0.isWhitespace || verticalDividers.contains($0) || horizontalDividers.contains($0) }
    }
}
