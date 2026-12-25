import XCTest
@testable import MarkViewCore

final class SourceClassesTests: XCTestCase {
    func testPartsOfAClassAreOneObjectWithStateMethodsAndRelations() throws {
        let classes = SourceCodeIndex.analyze(texts: [
            "a/Store.swift": "protocol Saving {}\nfinal class Store: NSObject {\n    var log: Log\n    func save() {}\n}",
            "b/Store+Disk.swift": "extension Store: Saving {\n    var size: Int {\n        save()\n        return 0\n    }\n    func flush() {}\n}",
            "c/Log.swift": "struct Log {}",
        ]).classes()
        let store = try XCTUnwrap(classes.first { $0.name == "Store" })
        XCTAssertEqual(store.paths, ["a/Store.swift", "b/Store+Disk.swift"])
        XCTAssertEqual(store.methods.map(\.name), ["save", "flush"])
        XCTAssertEqual(store.state.map(\.name), ["log", "size"])
        XCTAssertEqual(store.inherits.map { $0.hasSuffix("#Saving") }, [true])
        XCTAssertEqual(store.holds.map { $0.hasSuffix("#Log") }, [true])
        XCTAssertEqual(store.external, ["NSObject"])
    }

    func testSupertypesAreReadInEveryLanguageFamily() {
        let index = SourceCodeIndex.analyze(texts: [
            "a.py": "class Order(Base, metaclass=Meta):\n    def run(self):\n        pass",
            "b.java": "public class Cart extends Basket<String> implements Priced, Saved {\n}",
            "c.ts": "export class Page extends View {\n}",
            "d.rs": "struct Job;\nimpl Runner for Job {\n}",
            "e.cpp": "class Pipe : public Stream {\n};",
        ])
        let bases = Dictionary(index.classes().map { ($0.name, $0.external + $0.inherits) }, uniquingKeysWith: +)
        XCTAssertEqual(bases["Order"], ["Base"])
        XCTAssertEqual(bases["Cart"], ["Basket", "Priced", "Saved"])
        XCTAssertEqual(bases["Page"], ["View"])
        XCTAssertEqual(bases["Job"], ["Runner"])
        XCTAssertEqual(bases["Pipe"], ["Stream"])
    }
}
