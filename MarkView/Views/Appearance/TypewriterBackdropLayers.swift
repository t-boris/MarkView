import AppKit
import QuartzCore

private enum TypeKind { case heading, sub, paragraph, bullet, code, fence, blank }

/// One row of a page; `flag` marks the last line of a paragraph and the opening fence of a code block.
private struct TypeRow {
    var kind: TypeKind
    var flag: Bool
    init(_ kind: TypeKind, flag: Bool = false) { self.kind = kind; self.flag = flag }
}

/// Where one page lies in the window.
private struct TypeSheet {
    var left, width, middle, pitch: CGFloat
    var lineCount: Int

    func y(_ row: Int) -> CGFloat { middle + (CGFloat(lineCount) / 2 - CGFloat(row) - 0.5) * pitch }

    /// Bars shaped like words, from `start` over about `length` points, never past the right edge of the page.
    func words(from start: CGFloat, length: CGFloat, random: inout BackdropRandom) -> [(from: CGFloat, to: CGFloat)] {
        var result: [(from: CGFloat, to: CGFloat)] = []
        var x = start
        let end = min(start + max(length, 14), left + width)
        while x < end - 10 {
            let word = min(random.range(14, 56), end - x)
            result.append((x, x + word))
            x += word + random.range(11, 15)
        }
        return result.isEmpty ? [(start, start + 14)] : result
    }
}

/// A piece of one line that is written in one go: a run of words in one colour (or one dot).
private struct TypePart {
    var words: [(from: CGFloat, to: CGFloat)]
    var y: CGFloat
    var width: CGFloat
    var color: NSColor
    var isDot = false
    var length: CGFloat { isDot ? 0.01 : words.reduce(0) { $0 + ($1.to - $1.from) } }

    /// The x of the caret once `drawn` points of the part are written (gaps between words are jumped).
    func caretX(after drawn: CGFloat) -> CGFloat {
        if isDot { return (words.first?.from ?? 0) + (drawn > 0 ? 8 : -6) }
        var left = drawn
        for word in words {
            let size = word.to - word.from
            if left <= size { return word.from + left + 3 }
            left -= size
        }
        return (words.last?.to ?? 0) + 3
    }
}

private struct TimedPart { var layer: CAShapeLayer; var part: TypePart; var start: Double; var duration: Double; var steps: Int }

/// The timing of one page cycle: typing, rest, fade, and where in the cycle the scene starts.
private struct TypeCycle {
    var typingEnd, hold, fade, length, offset: Double
}

/// Typewriter: a scene about writing. Motion stays in the render server (Core Animation); there is no display link and no SwiftUI frame
/// timer. It draws no document text: it writes bars shaped like words.
extension BackdropBuilder {
    // MARK: - Typewriter

    /// One or more pages of Markdown being written, in bars shaped like words: headings, paragraphs, bullets and a code block. A caret
    /// types them line by line, the page rests, fades and starts again.
    func typewriter() -> [CALayer] {
        var random = BackdropRandom(seed: seed)
        let pitch: CGFloat = 30
        let lineCount = max(6, min(Int((size.height - 90) / pitch), 11 + 2 * detail))
        // The action tiles take the middle 760 points of the welcome screen and hide what is behind them, so the pages are written in the
        // margins on both sides (one or two pages a side, as wide as the margin allows). A window with no margin gets one page behind the tiles.
        let side = (size.width - 760) / 2
        var pages: [(left: CGFloat, width: CGFloat)] = []
        if side >= 110 {
            let perSide = side >= 1000 ? 2 : 1
            let slot = side / CGFloat(perSide)
            let width = min(520, max(190, slot - 36))
            for index in 0..<perSide {
                let left = max(18, slot * (CGFloat(index) + 0.5) - width / 2)
                pages.append((left, width))
            }
            pages += pages.map { (size.width - $0.left - $0.width, $0.width) }
        } else {
            let width = min(520, size.width - 70)
            pages = [((size.width - width) / 2, width)]
        }
        var layers: [CALayer] = []
        for page in pages {
            let sheet = TypeSheet(left: page.left, width: page.width, middle: size.height / 2, pitch: pitch, lineCount: lineCount)
            layers += typewriterPage(sheet, random: &random)
        }
        return layers
    }

    private func typewriterPage(_ sheet: TypeSheet, random: inout BackdropRandom) -> [CALayer] {
        let (rows, codeRows) = typewriterRows(lineCount: sheet.lineCount, random: &random)
        var lines: [[TypePart]] = []
        for (index, row) in rows.enumerated() {
            lines.append(typewriterLine(row, at: index, on: sheet, random: &random))
        }
        let (timed, typingEnd) = typewriterTimeline(lines, random: &random)
        let hold = Double(random.range(4.5, 6.5)), fade = 1.6, rest = 0.9
        let length = typingEnd + hold + fade + rest
        // Drawn for both pictures, so that the still and the moving scene take the same numbers from the generator.
        let head = Double(random.range(0.15, 0.5))
        let offset = animated ? typingEnd * head : 0
        let cycle = TypeCycle(typingEnd: typingEnd, hold: hold, fade: fade, length: length, offset: offset)

        // The page: an optional code panel under the bars.
        let page = CALayer()
        if let range = codeRows {
            page.addSublayer(typewriterPanel(range, on: sheet, timed: timed, cycle: cycle))
        }
        let (caret, blinker) = typewriterCaret(height: sheet.pitch * 0.62)
        let startPoint = timed.first.map { CGPoint(x: $0.part.caretX(after: 0), y: $0.part.y) } ?? .zero
        let endPoint = timed.last.map { CGPoint(x: $0.part.caretX(after: $0.part.length), y: $0.part.y) } ?? .zero
        caret.position = animated ? startPoint : endPoint

        var caretMoves: [CAAnimation] = []
        for item in timed {
            page.addSublayer(item.layer)
            guard animated else { continue }
            caretMoves.append(typeKeys(of: item, cycle: cycle))
        }
        if animated {
            caret.add(cycled(caretMoves, cycle: cycle.length, offset: cycle.offset), forKey: "caret")
            blink(blinker)
            fadeOutPage([page, caret], cycle: cycle)
        }
        return [page, caret]
    }

    /// The rows of the page (which kind of line each one is) and the rows of its first code block.
    private func typewriterRows(lineCount: Int, random: inout BackdropRandom) -> (rows: [TypeRow], codeRows: ClosedRange<Int>?) {
        var rows: [TypeRow] = [TypeRow(.heading), TypeRow(.blank)]
        var codeRows: ClosedRange<Int>?
        var block = 0
        while rows.count < lineCount {
            let first = rows.count
            rows += typewriterBlock(block, random: &random)
            if block % 4 == 2, codeRows == nil { codeRows = first...(rows.count - 1) }
            rows.append(TypeRow(.blank))
            block += 1
        }
        rows = Array(rows.prefix(lineCount))
        if let range = codeRows { codeRows = range.lowerBound <= lineCount - 2 ? range.lowerBound...min(range.upperBound, lineCount - 1) : nil }
        return (rows, codeRows)
    }

    /// The blocks of a page come in a fixed order: a paragraph, a list under a subheading, a fenced code block, a paragraph.
    private func typewriterBlock(_ block: Int, random: inout BackdropRandom) -> [TypeRow] {
        switch block % 4 {
        case 1:
            let n = 3 + random.int(2)
            return [TypeRow(.sub)] + (0..<n).map { _ in TypeRow(.bullet) }
        case 2:
            let n = 3 + random.int(2)
            return [TypeRow(.fence, flag: true)] + (0..<n).map { _ in TypeRow(.code) } + [TypeRow(.fence)]
        default:
            let n = 2 + random.int(2)
            return (0..<n).map { TypeRow(.paragraph, flag: $0 == n - 1) }
        }
    }

    /// What is written on one row.
    private func typewriterLine(_ row: TypeRow, at index: Int, on sheet: TypeSheet, random: inout BackdropRandom) -> [TypePart] {
        let y = sheet.y(index)
        switch row.kind {
        case .heading: return headingLine(y: y, on: sheet, random: &random)
        case .sub: return subheadingLine(y: y, on: sheet, random: &random)
        case .paragraph: return paragraphLine(y: y, isLast: row.flag, on: sheet, random: &random)
        case .bullet: return bulletLine(y: y, on: sheet, random: &random)
        case .fence: return fenceLine(y: y, opens: row.flag, on: sheet, random: &random)
        case .code: return codeLine(y: y, on: sheet, random: &random)
        case .blank: return []
        }
    }

    private func headingLine(y: CGFloat, on sheet: TypeSheet, random: inout BackdropRandom) -> [TypePart] {
        let left = sheet.left, s = colors.strength
        let mark = TypePart(words: [(left, left + 13)], y: y, width: 10, color: colors.blue.withAlphaComponent(0.8 * s))
        let length = sheet.width * random.range(0.35, 0.6)
        let title = sheet.words(from: left + 28, length: length, random: &random)
        return [mark, TypePart(words: title, y: y, width: 10, color: colors.bright.withAlphaComponent(0.55 * s))]
    }

    private func subheadingLine(y: CGFloat, on sheet: TypeSheet, random: inout BackdropRandom) -> [TypePart] {
        let left = sheet.left, s = colors.strength
        let mark = TypePart(words: [(left, left + 24)], y: y, width: 7, color: colors.blue.withAlphaComponent(0.6 * s))
        let length = sheet.width * random.range(0.28, 0.45)
        let title = sheet.words(from: left + 36, length: length, random: &random)
        return [mark, TypePart(words: title, y: y, width: 8, color: colors.bright.withAlphaComponent(0.45 * s))]
    }

    /// The last line of a paragraph is a short one.
    private func paragraphLine(y: CGFloat, isLast: Bool, on sheet: TypeSheet, random: inout BackdropRandom) -> [TypePart] {
        let length = isLast ? sheet.width * random.range(0.25, 0.65) : sheet.width * random.range(0.9, 1)
        let text = sheet.words(from: sheet.left, length: length, random: &random)
        return [TypePart(words: text, y: y, width: 6.5, color: colors.dim.withAlphaComponent(0.5 * colors.strength))]
    }

    private func bulletLine(y: CGFloat, on sheet: TypeSheet, random: inout BackdropRandom) -> [TypePart] {
        let left = sheet.left, s = colors.strength
        let dot = TypePart(words: [(left + 10, left + 10)], y: y, width: 8, color: colors.cyan.withAlphaComponent(0.8 * s), isDot: true)
        let length = sheet.width * random.range(0.35, 0.8) - 28
        let text = sheet.words(from: left + 28, length: length, random: &random)
        return [dot, TypePart(words: text, y: y, width: 6.5, color: colors.dim.withAlphaComponent(0.5 * s))]
    }

    /// The fence of a code block; the opening one names a language.
    private func fenceLine(y: CGFloat, opens: Bool, on sheet: TypeSheet, random: inout BackdropRandom) -> [TypePart] {
        let left = sheet.left, s = colors.strength
        var parts = [TypePart(words: [(left, left + 26)], y: y, width: 6, color: colors.orange.withAlphaComponent(0.55 * s))]
        if opens { parts.append(TypePart(words: [(left + 38, left + 38 + random.range(30, 46))], y: y, width: 6, color: colors.purple.withAlphaComponent(0.6 * s))) }
        return parts
    }

    private func codeLine(y: CGFloat, on sheet: TypeSheet, random: inout BackdropRandom) -> [TypePart] {
        var x = sheet.left + 14 + CGFloat(random.int(3)) * min(20, sheet.width / 12)
        var parts: [TypePart] = []
        let palette: [(NSColor, ClosedRange<CGFloat>)] = [(colors.purple, 24...40), (colors.cyan, 40...110), (random.chance(0.5) ? colors.green : colors.dim, 30...90)]
        for (color, range) in palette.prefix(2 + random.int(2)) {
            if x > sheet.left + sheet.width - 36 { break }
            let length = random.range(range.lowerBound, range.upperBound)
            let text = sheet.words(from: x, length: length, random: &random)
            let part = TypePart(words: text, y: y, width: 6, color: color.withAlphaComponent(0.6 * colors.strength))
            parts.append(part)
            x = (part.words.last?.to ?? x) + 12
        }
        return parts
    }

    /// The timeline of one cycle: every part has a start, a duration and a number of key presses.
    private func typewriterTimeline(_ lines: [[TypePart]], random: inout BackdropRandom) -> (timed: [TimedPart], typingEnd: Double) {
        var timed: [TimedPart] = []
        var time = Double(random.range(0.3, 0.7))
        let speed = Double(random.range(190, 260))
        for line in lines {
            if line.isEmpty { time += 0.5; continue }
            for part in line {
                let path = CGMutablePath()
                for word in part.words { path.move(to: CGPoint(x: word.from, y: part.y)); path.addLine(to: CGPoint(x: max(word.to, word.from + 0.01), y: part.y)) }
                let layer = shape(path, stroke: part.color, width: part.width)
                let duration = max(0.1, Double(part.length) / speed)
                timed.append(TimedPart(layer: layer, part: part, start: time, duration: duration, steps: part.isDot ? 1 : max(1, Int((part.length / 7.5).rounded()))))
                time += duration + 0.04
            }
            time += Double(random.range(0.1, 0.28))
        }
        return (timed, time)
    }

    /// The panel behind the code block; it appears just before the block is typed.
    private func typewriterPanel(_ range: ClosedRange<Int>, on sheet: TypeSheet, timed: [TimedPart], cycle: TypeCycle) -> CALayer {
        let s = colors.strength, pitch = sheet.pitch
        let rect = CGRect(x: sheet.left - 14, y: sheet.y(range.upperBound) - pitch * 0.45, width: sheet.width + 28,
                          height: CGFloat(range.count) * pitch - pitch * 0.1)
        let panel = shape(CGPath(roundedRect: rect, cornerWidth: 7, cornerHeight: 7, transform: nil), stroke: colors.dim.withAlphaComponent(0.2 * s),
                          fill: colors.dim.withAlphaComponent(0.07 * s), width: 1)
        if animated, let first = timed.first(where: { abs($0.part.y - sheet.y(range.lowerBound)) < 1 }) {
            panel.opacity = 0
            let appear = CABasicAnimation(keyPath: "opacity")
            appear.fromValue = 0; appear.toValue = 1; appear.duration = 0.4; appear.beginTime = max(0, first.start - 0.3); appear.fillMode = .forwards
            panel.add(cycled([appear], cycle: cycle.length, offset: cycle.offset), forKey: "panel")
        }
        return panel
    }

    /// The caret: a bar that follows the key presses. It is a root layer of its own (a blinking child inside), so that it can move.
    private func typewriterCaret(height: CGFloat) -> (caret: CALayer, blinker: CALayer) {
        let caret = CALayer()
        caret.bounds = CGRect(x: 0, y: 0, width: 2.6, height: height)
        let blinker = CALayer()
        blinker.bounds = caret.bounds
        blinker.position = CGPoint(x: 1.3, y: height / 2)
        blinker.backgroundColor = colors.bright.withAlphaComponent(0.85 * colors.strength).cgColor
        blinker.cornerRadius = 1.3
        caret.addSublayer(blinker)
        return (caret, blinker)
    }

    /// Animates one part being written and returns the caret's way along it.
    private func typeKeys(of item: TimedPart, cycle: TypeCycle) -> CAKeyframeAnimation {
        item.layer.strokeEnd = 0
        let type = CAKeyframeAnimation(keyPath: "strokeEnd")
        type.values = (0...item.steps).map { Double($0) / Double(item.steps) }
        type.calculationMode = .discrete
        type.duration = item.duration
        type.beginTime = item.start
        type.fillMode = .forwards
        item.layer.add(cycled([type], cycle: cycle.length, offset: cycle.offset), forKey: "type")
        let move = CAKeyframeAnimation(keyPath: "position")
        move.values = (0...item.steps).map { step in
            NSValue(point: NSPoint(x: item.part.caretX(after: item.part.length * CGFloat(step) / CGFloat(item.steps)), y: item.part.y))
        }
        move.calculationMode = .discrete
        move.duration = item.duration
        move.beginTime = item.start
        move.fillMode = .forwards
        return move
    }

    private func blink(_ blinker: CALayer) {
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = [1.0, 0.1]
        blink.calculationMode = .discrete
        blink.duration = 1.1
        blink.repeatCount = .infinity
        blink.isRemovedOnCompletion = false
        blinker.add(blink, forKey: "blink")
    }

    /// The written page rests, then fades before the next cycle.
    private func fadeOutPage(_ targets: [CALayer], cycle: TypeCycle) {
        for target in targets {
            let fadeOut = CAKeyframeAnimation(keyPath: "opacity")
            fadeOut.values = [1, 1, 0, 0]
            fadeOut.keyTimes = [0, NSNumber(value: (cycle.typingEnd + cycle.hold) / cycle.length),
                                NSNumber(value: (cycle.typingEnd + cycle.hold + cycle.fade) / cycle.length), 1]
            fadeOut.duration = cycle.length
            fadeOut.timeOffset = cycle.offset
            fadeOut.repeatCount = .infinity
            fadeOut.isRemovedOnCompletion = false
            target.add(fadeOut, forKey: "page")
        }
    }

    /// The animations of one page cycle, run as one group so that all of them repeat together and the page starts again clean.
    private func cycled(_ animations: [CAAnimation], cycle: Double, offset: Double) -> CAAnimationGroup {
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = cycle
        group.timeOffset = offset
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        return group
    }
}

// MARK: - Registrations (AR-34)

final class TypewriterBackdrop: BackdropDrawing {
    static let descriptor = BackdropDescriptor.scene("typewriter", title: "Typewriter", symbol: "text.cursor", order: 110)
    static func layers(_ builder: BackdropBuilder) -> [CALayer] { builder.typewriter() }
}
