import AVFoundation
import AppKit
import CoreGraphics
import CoreText
import Foundation
import XCTest
@testable import MarkView

extension QAVideoChecks {
    func checkLongSubtitles() async throws {
        let subtitles: [(String, String)] = [("5000 Latin characters", longLatin), ("3000 Cyrillic characters", longCyrillic), ("a 700 character word", unbroken),
                                             ("Japanese with emoji", japanese), ("line breaks", lineBreaks), ("only white space", "  \n\t ")]
        // Every subtitle is shown for one second; a closing step makes the last of them last a second too.
        let steps = subtitles.enumerated().map { Step(picture: picture(640, 360, top: blue), time: Double($0.offset), subtitle: $0.element.1) }
            + [Step(picture: picture(640, 360, top: blue), time: Double(subtitles.count), subtitle: "The end")]
        let (_, video) = try await write("long.mp4", .init(size: CGSize(width: 640, height: 360)), steps: steps, keep: subtitles.indices.map { $0 * 10 + 5 })
        check("a video with long subtitles is written and playable", video.playable && video.times.count == subtitles.count * 10 + 1)
        for (index, (name, _)) in subtitles.enumerated() {
            guard let f = video.frames[index * 10 + 5] else { check("\(name): frame decoded", false); continue }
            check("\(name): the picture area is untouched", pictureMatches(f, long, blue) && count(f, long.pictureInside, where: isNearWhite) == 0)
            if name == "only white space" {
                check("\(name): the band stays dark", bandIsDark(f, long))
            } else {
                check("\(name): the text is drawn", count(f, long.band, where: isLight) > 100)
                check("\(name): the text fits in the band", textRows(f, long).map { $0.first >= 2 && $0.last <= long.band.height - 3 } ?? false)
            }
        }
    }

    func checkSubtitleLayout() async throws {
        let width: CGFloat = 1200, height: CGFloat = 54
        let word = "alpha beta gamma delta epsilon "
        func lineWidth(_ line: CTLine) -> CGFloat { CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) }

        let short = QASubtitleLayout.make(text: "Click Save", width: width, height: height)
        check("a short subtitle is one line, as written", short?.lines.count == 1 && short?.texts == ["Click Save"] && short?.wasTruncated == false)
        let baseSize = short?.fontSize ?? 0
        check("two lines fit the height at the base size", baseSize > 0 && CGFloat(QASubtitleLayout.maxLines) * (short?.lineHeight ?? 1000) <= height)
        check("nothing to show for blank text", QASubtitleLayout.make(text: "", width: width, height: height) == nil
              && QASubtitleLayout.make(text: " \n\t", width: width, height: height) == nil)
        check("white space is collapsed", QASubtitleLayout.normalized("a\n\n b\t c  ") == "a b c")

        let medium = QASubtitleLayout.make(text: String(repeating: word, count: 8), width: width, height: height)
        let mediumText = String(repeating: word, count: 8)
        check("a text that needs two lines wraps at a space and loses nothing", medium.map {
            $0.lines.count == 2 && !$0.wasTruncated && $0.texts.joined(separator: " ") == QASubtitleLayout.normalized(mediumText)
        } ?? false)
        checkSubtitleShrinking(width: width, height: height, word: word, baseSize: baseSize, lineWidth: lineWidth)
    }

    func checkSubtitleShrinking(width: CGFloat, height: CGFloat, word: String, baseSize: CGFloat, lineWidth: (CTLine) -> CGFloat) {
        var shrunk: QASubtitleLayout?
        for words in 8...60 {
            let layout = QASubtitleLayout.make(text: String(repeating: word, count: words), width: width, height: height)
            if let layout, layout.fontSize < baseSize, !layout.wasTruncated { shrunk = layout; break }
        }
        check("a text that does not fit in two lines at the base size is shrunk before it is cut", shrunk != nil && (shrunk?.lines.count ?? 0) <= 2)

        for (name, text) in [("Latin", longLatin), ("Cyrillic", longCyrillic), ("one long word", unbroken), ("Japanese", japanese)] {
            let layout = QASubtitleLayout.make(text: text, width: width, height: height)
            check("\(name): at most two lines", (layout?.lines.count ?? 3) <= 2 && (layout?.texts.count ?? 3) <= 2)
            check("\(name): cut with an ellipsis at the end", layout?.wasTruncated == true && layout?.texts.last?.hasSuffix(QASubtitleLayout.ellipsis) == true)
            check("\(name): every line fits the width", layout.map { $0.lines.allSatisfy { lineWidth($0) <= width + 0.5 } } ?? false)
            check("\(name): the text is smaller than the base size", (layout?.fontSize ?? 100) < baseSize)
        }
        let cyrillic = QASubtitleLayout.make(text: "Нажмите «Войти» и проверьте результат", width: width, height: height)
        check("Cyrillic text is kept as written", cyrillic?.texts == ["Нажмите «Войти» и проверьте результат"])
        let narrow = QASubtitleLayout.make(text: "Open the page and click the Sign in button", width: 300, height: height)
        check("a narrow box wraps to two lines without cutting what fits", narrow.map { $0.lines.count == 2 && !$0.wasTruncated && ($0.texts.joined(separator: " ") == "Open the page and click the Sign in button") } ?? false)
        let broken = QASubtitleLayout.make(text: lineBreaks, width: width, height: height)
        check("line breaks in a subtitle become spaces", broken?.texts == ["Line one Line two Line three Line four"])
    }
}
