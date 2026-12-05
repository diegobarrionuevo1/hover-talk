/// Finds out, from tmux itself, whether a terminal screen has a tmux status bar and on which
/// edge. The text of a window without splits has no divider that gives the bar away, so
/// `PaneLayout` cannot tell the bar from the program's first row.
/// What tmux says about the screen being read.
public struct TmuxScreen: Equatable, Sendable {
    /// The width of the screen in cells.
    public let columns: Int
    /// `nil` when the status bar is off, has more than one row, or the clients disagree.
    public let statusBar: StatusEdge?

    public init(columns: Int, statusBar: StatusEdge?) {
        self.columns = columns
        self.statusBar = statusBar
    }
}

public enum TmuxClients {
    /// The format to pass to `tmux list-clients -F`, which `statusBar(in:columns:rows:)` reads.
    public static let listFormat = "#{client_width} #{client_height} #{status} #{status-position}"

    /// The attached client whose height is `rows`, the screen's number of rows: its width, the
    /// screen's true width, and its status bar. `nil` when no client has that height, when the
    /// matching clients differ in width, or when the width is implausible (under 10). The
    /// caller decides whether to trust it (see `ScreenBlockCache`).
    public static func screen(in listClientsOutput: String, rows: Int) -> TmuxScreen? {
        var widths = Set<Int>()
        var edges = Set<StatusEdge?>()
        for line in listClientsOutput.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: " ")
            guard fields.count == 4, let width = Int(fields[0]), Int(fields[1]) == rows else { continue }
            widths.insert(width)
            edges.insert(fields[2] == "on" ? StatusEdge(position: fields[3]) : nil)
        }
        guard widths.count == 1, let width = widths.first, width >= 10 else { return nil }
        return TmuxScreen(columns: width, statusBar: edges.count == 1 ? edges.first ?? nil : nil)
    }

    /// The status bar edge of the attached tmux client whose size is exactly `columns` × `rows`
    /// (the screen size, status row included). `nil` when no client has that size, when its
    /// status bar is off or has more than one row, or when matching clients disagree: the
    /// caller then reads the screen without a hint, as it always did.
    public static func statusBar(in listClientsOutput: String, columns: Int, rows: Int) -> StatusEdge? {
        var edges = Set<StatusEdge?>()
        for line in listClientsOutput.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: " ")
            guard fields.count == 4, Int(fields[0]) == columns, Int(fields[1]) == rows else { continue }
            edges.insert(fields[2] == "on" ? StatusEdge(position: fields[3]) : nil)
        }
        guard edges.count == 1, let edge = edges.first else { return nil }
        return edge
    }
}

private extension StatusEdge {
    init?(position: Substring) {
        switch position {
        case "top": self = .top
        case "bottom": self = .bottom
        default: return nil
        }
    }
}
