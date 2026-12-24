import AppKit
import XCTest
@testable import MarkView


extension EditorHostTests {
    @MainActor func testImageAttachmentsOnIsolatedPasteboard() throws {
        let small = checkImageNormalisation()

        // Pasteboard: an image, an image file, and text only.
        let board = NSPasteboard(name: NSPasteboard.Name("markview.attachments.test.\(UUID().uuidString)"))
        defer { board.clearContents(); board.releaseGlobally() }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("image-attachments-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let file = tmp.appendingPathComponent("shot.png")
        let text = tmp.appendingPathComponent("note.txt")
        try checkPasteboardReading(board, small: small, file: file, text: text)
        try checkAttachmentSaving(small: small, into: tmp)
        checkListCountLimit(small: small)
        checkListSizeLimit(small: small)
        checkPasteboardIntoList(board, small: small)
        checkPasteAtCaret()
        checkPasteWithoutTextView(board)
        checkDroppedItems(file: file, text: text)
    }
}

private func makeImage(_ width: Int, _ height: Int) -> NSImage {
    let image = NSImage(size: NSSize(width: width, height: height))
    image.lockFocus()
    NSColor.systemBlue.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    image.unlockFocus()
    return image
}

/// An image of random pixels: its PNG is about as large as the raw pixels, so a big one is over the size limit.
private func noise(_ side: Int) -> NSImage {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    var generator = SystemRandomNumberGenerator()
    for offset in 0..<(rep.bytesPerRow * side) { rep.bitmapData![offset] = UInt8.random(in: 0...255, using: &generator) }
    let image = NSImage(size: NSSize(width: side, height: side))
    image.addRepresentation(rep)
    return image
}

private func size(of png: Data) -> (Int, Int)? {
    guard let rep = NSBitmapImageRep(data: png) else { return nil }
    return (rep.pixelsWide, rep.pixelsHigh)
}

private func isPNG(_ data: Data) -> Bool { data.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]) }

private func isEightHex(_ name: String) -> Bool {
    let stem = name.dropLast(4)
    return name.hasSuffix(".png") && stem.count == 8 && stem.allSatisfy { "0123456789abcdef".contains($0) }
}

private final class Listener: NSObject, NSTextViewDelegate {
    var changes = 0
    func textDidChange(_ notification: Notification) { changes += 1 }
}

private final class Delivered: @unchecked Sendable {
    private let lock = NSLock()
    private var pngs: [Data] = []
    private var mainThread = true
    func add(_ data: Data) { lock.withLock { pngs.append(data); mainThread = mainThread && Thread.isMainThread } }
    var all: [Data] { lock.withLock { pngs } }
    var deliveredOnMain: Bool { lock.withLock { mainThread } }
}

private extension EditorHostTests {
    /// Normalisation: PNG out, small images keep their size, large ones shrink to the longer side.
    @MainActor func checkImageNormalisation() -> Data? {
        let small = ImageAttachments.pngData(from: makeImage(200, 100))
        expectTrue(small.map(isPNG) == true, "converts to PNG")
        expectTrue(small.flatMap(size) ?? (0, 0) == (200, 100), "small image keeps its size")
        let big = ImageAttachments.pngData(from: makeImage(4000, 1000))
        expectTrue(big.flatMap(size) ?? (0, 0) == (1600, 400), "large image shrinks to 1600 on the long side")
        expectTrue(ImageAttachments.pngData(from: NSImage(size: .zero)) == nil, "empty image gives nothing")
        expectTrue(ImageAttachments.maxCount == 6 && ImageAttachments.maxBytes == 8 * 1_048_576 && ImageAttachments.maxSide == 1600, "the limits")
        return small
    }

    @MainActor func checkPasteboardReading(_ board: NSPasteboard, small: Data?, file: URL, text: URL) throws {
        board.clearContents()
        board.writeObjects([makeImage(120, 80)])
        expectTrue(ImageAttachments.images(on: board).count == 1, "reads an image from the pasteboard")
        try small!.write(to: file)
        board.clearContents()
        board.writeObjects([file as NSURL])
        let fromFile = ImageAttachments.images(on: board)
        expectTrue(fromFile.count == 1 && fromFile.first.flatMap(size) ?? (0, 0) == (200, 100), "reads an image file copied in Finder")

        try "hello".write(to: text, atomically: true, encoding: .utf8)
        board.clearContents()
        board.writeObjects([text as NSURL])
        expectTrue(ImageAttachments.images(on: board).isEmpty, "a copied text file is not an image")
        board.clearContents()
        board.setString("just text", forType: .string)
        expectTrue(ImageAttachments.images(on: board).isEmpty, "plain text gives no image, so the paste goes on as text")
        expectTrue(ImageAttachments.image(at: file) != nil, "an image file can be chosen")
        expectTrue(ImageAttachments.image(at: text) == nil, "a text file cannot")
    }

    /// File naming: <8 hex digits>.png in the folder given, made when missing; every file is new.
    @MainActor func checkAttachmentSaving(small: Data?, into tmp: URL) throws {
        let folder = tmp.appendingPathComponent("a/b/attachments")
        let first = try ImageAttachments.save(small!, into: folder)
        let second = try ImageAttachments.save(small!, into: folder)
        expectTrue(first.deletingLastPathComponent().path == folder.path && isEightHex(first.lastPathComponent), "saved as <8 hex digits>.png in the folder",
              first.path)
        let firstBytes = try Data(contentsOf: first), secondBytes = try Data(contentsOf: second)
        expectTrue(first != second && firstBytes == small! && secondBytes == small!, "every save is a new file with the PNG bytes")
        expectTrue(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).count == 2, "nothing else is written")
    }

    /// The list: images are added up to the count, a refusal is named.
    @MainActor func checkListCountLimit(small: Data?) {
        var list = ImageAttachmentList()
        expectTrue(list.isEmpty && list.notice == nil, "a new list is empty")
        list.add([small!, small!, small!])
        expectTrue(list.items.count == 3 && list.notice == nil, "images within the limits are added without a notice")
        list.add([small!, small!, small!, small!, small!])
        expectTrue(list.items.count == 6, "no more than six images are kept", "\(list.items.count)")
        expectTrue(list.notice == "A request takes at most 6 images; 2 not added.", "the refusal by count is named", list.notice ?? "nil")
        list.add([small!])
        expectTrue(list.items.count == 6 && list.notice == "A request takes at most 6 images; 1 not added.", "a seventh image is refused with a notice", list.notice ?? "nil")
        let removed = list.items[0].id
        list.remove(removed)
        expectTrue(list.items.count == 5 && !list.items.contains { $0.id == removed } && list.notice == nil, "an image can be removed, which clears the notice")
        list.add([small!])
        expectTrue(list.items.count == 6 && list.notice == nil, "a removed place can be taken again")
        list.removeAll()
        expectTrue(list.isEmpty && list.notice == nil, "removeAll empties the list")
    }

    /// Size: a PNG over 8 MB after the 1600 px downscale is refused, with a notice; a smaller one is not.
    @MainActor func checkListSizeLimit(small: Data?) {
        var list = ImageAttachmentList()
        let heavy = ImageAttachments.pngData(from: noise(2400))
        expectTrue((heavy.flatMap(size) ?? (0, 0)) == (1600, 1600) && (heavy?.count ?? 0) > ImageAttachments.maxBytes, "a noisy screenshot is over 8 MB after the downscale",
              "\(heavy?.count ?? 0)")
        list.add([heavy!])
        expectTrue(list.isEmpty && list.notice == "An image is over 8 MB and not added.", "an image over 8 MB is refused with a notice", list.notice ?? "nil")
        list.add([heavy!, Data(count: ImageAttachments.maxBytes + 1), small!])
        expectTrue(list.items.count == 1 && list.notice == "2 images are over 8 MB and not added.",
              "the images that fit are kept next to the refused ones", list.notice ?? "nil")
        list.add([Data("not an image".utf8)])
        expectTrue(list.items.count == 1 && list.notice == "An image could not be read.", "data that is no image is named, not dropped silently", list.notice ?? "nil")
        list.add([heavy!, small!, Data("x".utf8)])
        expectTrue(list.items.count == 2 && list.notice == "An image is over 8 MB and not added. An image could not be read.", "several refusals share one line",
              list.notice ?? "nil")
    }

    /// The pasteboard into the list: true when there were images (also when all were refused), false for text.
    @MainActor func checkPasteboardIntoList(_ board: NSPasteboard, small: Data?) {
        var list = ImageAttachmentList()
        board.clearContents()
        board.writeObjects([makeImage(90, 60)])
        expectTrue(list.addFromPasteboard(board) && list.items.count == 1, "an image on the clipboard is taken")
        board.clearContents()
        board.setString("just text", forType: .string)
        expectTrue(!list.addFromPasteboard(board) && list.items.count == 1 && list.notice == nil, "text on the clipboard is not taken")
        for _ in 0..<5 { list.add([small!]) }
        board.clearContents()
        board.writeObjects([makeImage(90, 60)])
        expectTrue(list.items.count == 6 && list.addFromPasteboard(board) && list.items.count == 6 && list.notice != nil,
              "a full list still takes the paste as an image: it is refused with a notice, not pasted as text")
    }

    /// A paste of text goes in at the caret, in place of the selection, and the text view's delegate hears of it.
    @MainActor func checkPasteAtCaret() {
        let listener = Listener()
        func textView(_ string: String) -> NSTextView {
            let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
            view.isEditable = true
            view.delegate = listener
            view.string = string
            return view
        }
        let middle = textView("Hello world")
        middle.setSelectedRange(NSRange(location: 5, length: 0))
        MainActor.assumeIsolated { ImageAttachments.insertAtCaret(", dear", in: middle) }
        expectTrue(middle.string == "Hello, dear world", "text is inserted at the caret, not at the end", middle.string)
        expectTrue(middle.selectedRange() == NSRange(location: 11, length: 0), "the caret ends after the inserted text", "\(middle.selectedRange())")
        expectTrue(listener.changes == 1, "the text view's delegate is told, so a binding follows", "\(listener.changes)")
        let replaced = textView("Hello world")
        replaced.setSelectedRange(NSRange(location: 6, length: 5))
        MainActor.assumeIsolated { ImageAttachments.insertAtCaret("there", in: replaced) }
        expectTrue(replaced.string == "Hello there", "the selection is replaced", replaced.string)
        let start = textView("world")
        start.setSelectedRange(NSRange(location: 0, length: 0))
        MainActor.assumeIsolated { ImageAttachments.insertAtCaret("Hello ", in: start) }
        expectTrue(start.string == "Hello world", "a paste at the start goes before the text", start.string)
    }

    /// Without a focused text view the text is appended to the draft; an empty clipboard pastes nothing.
    @MainActor func checkPasteWithoutTextView(_ board: NSPasteboard) {
        var appended: [String] = []
        board.clearContents()
        board.setString("tail", forType: .string)
        MainActor.assumeIsolated { ImageAttachments.pasteText(from: board) { appended.append($0) } }
        expectTrue(appended == ["tail"], "with no text view in focus the text is appended", "\(appended)")
        board.clearContents()
        MainActor.assumeIsolated { ImageAttachments.pasteText(from: board) { appended.append($0) } }
        expectTrue(appended == ["tail"], "an empty clipboard pastes nothing", "\(appended)")
    }

    @MainActor func drop(_ providers: [NSItemProvider], expecting count: Int) -> (accepted: Bool, images: [Data], mainThread: Bool) {
        let delivered = Delivered()
        let accepted = MainActor.assumeIsolated { ImageAttachments.load(from: providers) { delivered.add($0) } }
        let deadline = Date().addingTimeInterval(count == 0 ? 1 : 5)
        while Date() < deadline, delivered.all.count < count { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        return (accepted, delivered.all, delivered.deliveredOnMain)
    }

    /// Dropped items: a file of the Finder, a picture dragged from an app, other files, and text.
    @MainActor func checkDroppedItems(file: URL, text: URL) {
        let droppedFile = drop([NSItemProvider(object: file as NSURL)], expecting: 1)
        expectTrue(droppedFile.accepted && droppedFile.images.count == 1 && droppedFile.images.first.flatMap(size) ?? (0, 0) == (200, 100), "a dropped image file is read")
        let droppedPicture = drop([NSItemProvider(object: makeImage(64, 48))], expecting: 1)
        expectTrue(droppedPicture.accepted && droppedPicture.images.count == 1 && droppedPicture.images.first.flatMap(size) ?? (0, 0) == (64, 48), "a dropped picture is read")
        let mixedProvider = NSItemProvider(object: text as NSURL)
        let fallbackImage = makeImage(40, 30)
        mixedProvider.registerObject(ofClass: NSImage.self, visibility: .all) { completion in
            completion(fallbackImage, nil)
            return nil
        }
        let fallbackPicture = drop([mixedProvider], expecting: 1)
        expectTrue(fallbackPicture.accepted && fallbackPicture.images.first.flatMap(size) ?? (0, 0) == (40, 30), "a non-image file falls back to the dropped picture")
        expectTrue(droppedFile.mainThread && droppedPicture.mainThread && fallbackPicture.mainThread, "dropped images are delivered on the main thread")
        let droppedText = drop([NSItemProvider(object: text as NSURL)], expecting: 0)
        expectTrue(droppedText.images.isEmpty, "a dropped text file gives no image")
        expectTrue(!MainActor.assumeIsolated { ImageAttachments.load(from: [NSItemProvider(object: "just words" as NSString)]) { _ in } }, "dropped text is refused")
    }
}
