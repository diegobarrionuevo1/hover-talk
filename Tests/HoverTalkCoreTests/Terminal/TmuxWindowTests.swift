import CoreGraphics
import Testing
@testable import HoverTalkCore

/// A tmux window without splits (what `ctrl+b c` opens): no divider gives the status bar away.
@Suite("tmux window without splits")
struct TmuxWindowTests {
    /// The real status row of the Ghostty tmux fixture, over a single unsplit pane.
    private func screen() throws -> (lines: [String], frame: CGRect) {
        let status = try ScreenFixture.load("ghostty-tmux-vsplit-opencode").lines[0]
        func pad(_ s: String) -> String { s + String(repeating: " ", count: max(0, status.count - s.count)) }
        let lines = [status, pad("user@host ~/code> ls"), pad("README.md  Package.swift"), pad("user@host ~/code> ")]
        let grid = TerminalGrid(lines: lines)
        return (lines, CGRect(x: 0, y: 0, width: CGFloat(grid.columns) * 10, height: CGFloat(grid.rowCount) * 20))
    }

    @Test("With the status bar known, the unsplit screen is the status row and one program pane")
    func classifiesStatusRow() throws {
        let grid = TerminalGrid(lines: try screen().lines)

        #expect(PaneLayout.classify(grid, statusBar: .top).map(\.kind) == [.tmuxStatus, .program])
        #expect(PaneLayout.classify(grid, statusBar: .top).map(\.pane.rows) == [0...0, 1...3])
        #expect(PaneLayout.classify(grid, statusBar: .bottom).map(\.pane.rows) == [0...2, 3...3])
    }

    @Test("Without the hint, the screen is read as before")
    func noHintKeepsOldBehavior() throws {
        let grid = TerminalGrid(lines: try screen().lines)

        #expect(PaneLayout.classify(grid).map(\.kind) == [.program])
    }

    @Test("The first row under the status row is read without the status row")
    func statusRowNotMerged() throws {
        let (lines, frame) = try screen()
        let block = TerminalGridProvider.block(at: CGPoint(x: 5, y: 30), frame: frame, lines: lines, statusBar: .top)

        #expect(block?.text == "user@host ~/code> ls README.md Package.swift user@host ~/code>")
        #expect(block?.rows == 1...3)
    }

    @Test("Pointing at the status row reads nothing")
    func statusRowNotRead() throws {
        let (lines, frame) = try screen()

        #expect(TerminalGridProvider.block(at: CGPoint(x: 15, y: 10), frame: frame, lines: lines, statusBar: .top) == nil)
    }

    @Test("The cache asks for the tmux screen with the row count and applies its status bar")
    func cacheUsesProvider() throws {
        let (lines, frame) = try screen()
        let grid = TerminalGrid(lines: lines)
        var cache = ScreenBlockCache(tmuxScreen: { rows in
            rows == grid.rowCount ? TmuxScreen(columns: grid.columns, statusBar: .top) : nil
        })

        let parsed = cache.screen(value: lines.joined(separator: "\n"), frame: frame)

        #expect(parsed.panes.map(\.kind) == [.tmuxStatus, .program])
    }
}

@Suite("TmuxClients")
struct TmuxClientsTests {
    private func edge(_ output: String) -> StatusEdge? {
        TmuxClients.statusBar(in: output, columns: 209, rows: 43)
    }

    @Test("The client of the same size gives its status bar edge")
    func matchingClient() {
        #expect(edge("209 43 on top") == .top)
        #expect(edge("120 30 on top\n209 43 on bottom\n") == .bottom)
        #expect(edge("209 43 on top\n209 43 on top") == .top)
    }

    @Test("No client of that size, a status bar that is off or taller, or clients that disagree give no hint")
    func noHint() {
        #expect(edge("") == nil)
        #expect(edge("120 30 on top") == nil)
        #expect(edge("209 43 off top") == nil)
        #expect(edge("209 43 2 top") == nil)
        #expect(edge("209 43 on top\n209 43 on bottom") == nil)
        #expect(edge("209 43 on top\n209 43 off top") == nil)
    }
}

private final class AskedRows: @unchecked Sendable {
    private(set) var rows: [Int] = []
    func add(_ row: Int) { rows.append(row) }
}

/// Ghostty's text for a tmux screen is not always padded to the screen width: rows tmux painted
/// with spaces are, rows it erased end at their last character, and a row that fills the last
/// column can arrive joined with the next one. The widest row is then no width at all.
@Suite("Screen width from tmux")
struct TmuxScreenWidthTests {
    @Test("A client with the screen's height gives its width and status bar, whatever the rows' widths")
    func clientHeightMatches() {
        #expect(TmuxClients.screen(in: "209 43 on top", rows: 43) == TmuxScreen(columns: 209, statusBar: .top))
        #expect(TmuxClients.screen(in: "120 30 on top\n209 43 on bottom\n", rows: 43) == TmuxScreen(columns: 209, statusBar: .bottom))
        #expect(TmuxClients.screen(in: "209 43 off top", rows: 43) == TmuxScreen(columns: 209, statusBar: nil))
        #expect(TmuxClients.screen(in: "209 43 on top\n209 43 on top", rows: 43)?.columns == 209)
    }

    @Test("No client of that height, or clients of that height with different widths, give nothing")
    func ambiguous() {
        #expect(TmuxClients.screen(in: "", rows: 43) == nil)
        #expect(TmuxClients.screen(in: "120 30 on top", rows: 43) == nil)
        #expect(TmuxClients.screen(in: "209 43 on top\n150 43 on top", rows: 43) == nil)
        #expect(TmuxClients.screen(in: "5 43 on top", rows: 43) == nil)
    }

    @Test("Clients of one width that disagree on the status bar still give the width")
    func statusDisagrees() {
        #expect(TmuxClients.screen(in: "209 43 on top\n209 43 off top", rows: 43) == TmuxScreen(columns: 209, statusBar: nil))
    }

    @Test("A grid of a given width cuts longer rows and pads shorter ones")
    func fixedWidthGrid() {
        let grid = TerminalGrid(lines: ["abcdefgh", "ab", "a界c"], columns: 4)

        #expect(grid.columns == 4)
        #expect(grid.text(row: 0, in: 0...3) == "abcd")
        #expect(grid.text(row: 1, in: 0...3) == "ab  ")
        #expect(grid.text(row: 2, in: 0...3) == "a界c")
        #expect(TerminalGrid(lines: ["a界", "bb"], columns: 2).text(row: 0, in: 0...1) == "a ")
    }

    @Test("The rows are padded only when most of them share the width")
    func paddedWidth() {
        let padded = [String(repeating: "a", count: 20), String(repeating: "b", count: 20), "short"]
        let ragged = ["abc", "abcdef", "ab", "abcd", String(repeating: "z", count: 90)]

        #expect(AXScreenRows.paddedWidth(of: padded) == 20)
        #expect(AXScreenRows.paddedWidth(of: ragged) == nil)
    }

    private static func ragged(rows: Int = 4) -> [String] {
        // Row 0 is the tmux status row, a full 30 cells; the others end early, and one is joined
        // with the next row (45 cells).
        ["status bar of the whole screen 1", "left │ right", "left again", String(repeating: "x", count: 45)].prefix(rows).map { $0 }
    }

    @Test("The cache takes the width and the status bar from tmux when the rows are not padded")
    func cacheUsesTmuxWidth() throws {
        let asked = AskedRows()
        var cache = ScreenBlockCache(tmuxScreen: { rows in
            asked.add(rows)
            return TmuxScreen(columns: 32, statusBar: .top)
        })
        let value = Self.ragged().joined(separator: "\n")

        let parsed = cache.screen(value: value, frame: CGRect(x: 0, y: 0, width: 320, height: 80))

        #expect(parsed.grid.columns == 32)
        #expect(parsed.panes.first?.kind == .tmuxStatus)
        #expect(asked.rows == [4])
    }

    @Test("Padded rows are never overridden, and a width that most rows exceed is refused")
    func cacheKeepsPaddedAndRefusesWrongWidth() {
        var cache = ScreenBlockCache(tmuxScreen: { _ in TmuxScreen(columns: 10, statusBar: nil) })
        let padded = ["aaaaaaaaaaaaaaaaaaaa", "bbbbbbbbbbbbbbbbbbbb", "cccccccccccccccccccc"]
        let frame = CGRect(x: 0, y: 0, width: 200, height: 60)

        #expect(cache.screen(value: padded.joined(separator: "\n"), frame: frame).grid.columns == 20)
        // Ragged rows, but wider than tmux's 10 columns on most of them: a different window.
        let ragged = ["aaaaaaaaaaaaa", "bbbbbbbbbbbbbbb", "cccccccccccc"]
        #expect(cache.screen(value: ragged.joined(separator: "\n"), frame: frame).grid.columns == 15)
        // Padded rows and a client of the same size: only the status bar is taken.
        var sized = ScreenBlockCache(tmuxScreen: { _ in TmuxScreen(columns: 20, statusBar: .top) })
        let withBar = sized.screen(value: padded.joined(separator: "\n"), frame: frame)
        #expect(withBar.grid.columns == 20)
        #expect(withBar.panes.first?.kind == .tmuxStatus)
    }
}

/// `ghostty-tmux-four-panes-unpadded.json`: Gentle Shell and bash in four tmux panes (two stacked
/// on each side, with their horizontal borders on different rows), captured when Ghostty did not
/// pad the rows: they end at their last character and two rows are joined with the next one, so
/// the widest row is 284 cells on a 209-column screen.
@Suite("Unpadded tmux screen")
struct UnpaddedTmuxScreenTests {
    private static let name = "ghostty-tmux-four-panes-unpadded"

    private func parsed(useTmux: Bool) throws -> (ParsedScreen, FixtureScreen) {
        let fixture = try ScreenFixture.load(Self.name)
        let frame = try #require(fixture.frame)
        var cache = ScreenBlockCache(tmuxScreen: { rows in useTmux ? TmuxClients.screen(in: "209 43 on top", rows: rows) : nil })
        let screen = cache.screen(value: fixture.lines.joined(separator: "\n"), frame: frame)
        return (screen, try FixtureScreen(Self.name))
    }

    @Test("Without tmux's width, the widest row decides: wider than the real screen")
    func withoutTmuxTheGridIsTooWide() throws {
        let (screen, _) = try parsed(useTmux: false)

        #expect(screen.grid.columns > 209)
    }

    @Test("With tmux's width, the grid is the real 209 columns and the four panes are found")
    func fourPanes() throws {
        let (screen, _) = try parsed(useTmux: true)

        #expect(screen.grid.columns == 209)
        #expect(screen.panes.map(\.kind) == [.tmuxStatus, .program, .program, .program, .program])
        #expect(screen.panes.dropFirst().map(\.pane.columns) == [0...110, 0...110, 112...208, 112...208])
    }

    @Test("A block read in the top-left pane stays inside it, and its outline is as wide as its text")
    func outlineStaysInThePane() throws {
        let (screen, fixture) = try parsed(useTmux: true)
        let frame = fixture.frame
        let cellWidth = frame.width / 209

        // The first row of text of the top-left pane that holds a paragraph.
        let block = try #require((5...27).lazy.compactMap { row in
            screen.block(at: CGPoint(x: frame.minX + 3 * cellWidth, y: frame.minY + (CGFloat(row) + 0.5) * frame.height / 43))
        }.first)

        #expect(block.columns.upperBound <= 110)
        #expect(block.rect.maxX <= frame.minX + 111 * cellWidth + 1)
    }
}
