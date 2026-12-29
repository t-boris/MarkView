import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView

/// The Living view in the shipping page: the page asks, the app builds the map of the scanned project, the page draws it.
@MainActor
final class LivingPageHostTests: XCTestCase {
    func testThePageAsksForTheMapAndDrawsTheClassesOfTheProject() async throws {
        let stand = try await DevelopmentPageStand(files: [
            "Sources/Invoice.swift": "struct Invoice {\n    let tax: Tax\n    func total() -> Double { tax.rate() }\n}\n",
            "Other/Tax.swift": "struct Tax {\n    func rate() -> Double { 0.2 }\n}\n",
        ])
        defer { stand.close() }
        try await stand.show()
        _ = try await stand.run("document.querySelector('[data-arch-view=\"living\"]').click(); await new Promise(r => setTimeout(r, 1500)); return 'ok';")
        let asked = stand.page.bridge.messages.compactMap { $0["payload"] as? [String: Any] }.compactMap { $0["action"] as? String }
        XCTAssertTrue(asked.contains("livingBuild"), "\(asked)")
        XCTAssertEqual(XRayCommand.parse("livingBuild", payload: [:]), .livingBuild)

        // The view takes the tab for itself.
        let layout = try await stand.facts("""
            const shown = el => !!el && el.getClientRects().length > 0;
            return JSON.stringify({
                others: Array.from(document.querySelector('.arch-main').children).filter(shown).map(el => el.id),
                legend: shown(document.getElementById('arch-legend')) });
            """)
        XCTAssertEqual(layout["others"] as? [String], ["arch-living"], "\(layout)")
        XCTAssertEqual(layout["legend"] as? Bool, false)

        stand.store.living.build(root: stand.root, scope: "")
        try await xrayWait(2000) { stand.store.living.payload != nil }
        let payload = try XCTUnwrap(stand.store.living.payload)
        let seen = try await stand.facts("""
            window.setLivingMap(rootPath, JSON.parse(payload));
            await new Promise(r => setTimeout(r, 500));
            const view = document.getElementById('arch-living');
            const names = () => Array.from(view.querySelectorAll('.living-label b')).map(n => n.textContent);
            const whole = names();
            const notice = view.querySelector('.living-message');
            view.querySelector('.living-label.living-action').click();
            const panel = view.querySelector('.living-panel').textContent;
            view.querySelector('.living-label.living-action').dispatchEvent(new MouseEvent('dblclick', { bubbles: true }));
            await new Promise(r => setTimeout(r, 300));
            return JSON.stringify({ panel, shown: !view.hidden, notice: notice.hidden ? '' : notice.textContent, whole,
                                    inside: names(), path: view.querySelector('.living-crumbs').textContent });
            """, ["payload": payload, "rootPath": stand.store.rootPath ?? ""])
        XCTAssertEqual(seen["shown"] as? Bool, true, "\(seen)")
        XCTAssertEqual(seen["notice"] as? String, "", "\(seen)")
        XCTAssertTrue((seen["panel"] as? String ?? "").contains("2 functions"), "a selected body is described: \(seen)")
        XCTAssertEqual(seen["whole"] as? [String], ["Around Tax"], "one unnamed system, told by its most used type: \(seen)")
        XCTAssertTrue((seen["path"] as? String ?? "").hasPrefix("Whole program"), "\(seen)")
        XCTAssertGreaterThan((seen["inside"] as? [String] ?? []).count, 0, "diving shows what is inside: \(seen)")
    }

    /// A project says which of its own types is its way to a model: the page asks from the type's details, the file in
    /// the project's root gets the entry, and the next map marks the blocks that use the type. Taking it back unmarks them.
    func testATypeIsDeclaredAsTheProjectsWayToAModelFromItsDetailsAndTakenBack() async throws {
        let stand = try await DevelopmentPageStand(files: [
            "Sources/ModelGate.swift": "struct ModelGate {\n    let prompt: String\n    func run() -> String {\n        Wire.send(prompt)\n    }\n}\n",
            "Sources/Wire.swift": "enum Wire {\n    static func send(_ text: String) -> String {\n        text\n    }\n}\n",
            "Sources/Reviewer.swift": "struct Reviewer {\n    func review(_ change: String) -> String {\n        ModelGate(prompt: change).run()\n    }\n    func title(_ change: String) -> String {\n        change.uppercased()\n    }\n}\n",
        ])
        defer { stand.close() }
        try await stand.show()
        let file = stand.root.appendingPathComponent(ContactPoints.fileName)
        let living = stand.store.living
        func contactRequest() -> XRayCommand? {
            let asked = stand.page.bridge.messages.compactMap { $0["payload"] as? [String: Any] }.last { $0["action"] as? String == "livingContact" }
            return asked.flatMap { XRayCommand.parse("livingContact", payload: $0) }
        }
        /// The app's answer to the page's last request, then the page with the new map.
        func carryOut(_ change: LivingContactChange, script: String) async throws -> [String: Any] {
            let before = living.payload
            living.change(contact: change, root: stand.root)
            try await xrayWait(4000) { living.payload != before || living.tool != nil }
            return try await stand.facts("""
                if (tool) window.setLivingTool(rootPath, JSON.parse(tool)); else window.setLivingMap(rootPath, JSON.parse(payload));
                await new Promise(r => setTimeout(r, 500));
                const view = document.getElementById('arch-living');
                \(script)
                """, ["payload": try XCTUnwrap(living.payload), "tool": living.tool ?? "", "rootPath": stand.store.rootPath ?? ""])
        }
        let pickType = """
            const pick = async name => {
                for (let depth = 0; depth < 4; depth++) {
                    const organs = Array.from(view.querySelectorAll('.living-organ'));
                    const wanted = organs.find(n => n.querySelector('b').textContent === name);
                    if (wanted) { wanted.dispatchEvent(new MouseEvent('click', { bubbles: true })); break; }
                    organs[0].dispatchEvent(new MouseEvent('dblclick', { bubbles: true }));
                    await new Promise(r => setTimeout(r, 400));
                }
                await new Promise(r => setTimeout(r, 300));
            };
            // The declaration of a type is folded in its details until it is asked for or has something to say.
            const fold = () => Array.from(view.querySelectorAll('.living-panel details')).find(d => d.querySelector('summary').textContent.startsWith('How the project reaches'));
            const buttons = () => Array.from(view.querySelectorAll('.living-panel button')).map(b => b.textContent);
            const press = name => Array.from(view.querySelectorAll('.living-panel button')).find(b => b.textContent === name).click();
            const lists = () => Array.from(view.querySelectorAll('.living-panel details > summary')).map(s => s.textContent);
            """

        living.build(root: stand.root, scope: "")
        try await xrayWait(2000) { living.payload != nil }
        let first = try await stand.facts("""
            document.querySelector('[data-arch-view="living"]').click();
            await new Promise(r => setTimeout(r, 1500));
            window.setLivingMap(rootPath, JSON.parse(payload));
            await new Promise(r => setTimeout(r, 500));
            const view = document.getElementById('arch-living');
            \(pickType)
            const whole = lists();
            await pick('ModelGate');
            const folded = !fold().open;
            fold().querySelector('summary').click();
            await new Promise(r => setTimeout(r, 100));
            const offered = buttons();
            press('It reaches AI');
            return JSON.stringify({ whole, offered, folded, opened: fold().open, panel: view.querySelector('.living-panel b').textContent });
            """, ["payload": try XCTUnwrap(living.payload), "rootPath": stand.store.rootPath ?? ""])
        XCTAssertEqual(first["panel"] as? String, "ModelGate", "\(first)")
        XCTAssertFalse((first["whole"] as? [String] ?? []).contains { $0.hasPrefix("AI") || $0.hasPrefix("Declared") }, "nothing reaches a model yet: \(first)")
        XCTAssertTrue((first["offered"] as? [String] ?? []).contains("It reaches a database"), "\(first)")
        XCTAssertEqual(first["folded"] as? Bool, true, "\(first)")
        XCTAssertEqual(first["opened"] as? Bool, true, "\(first)")
        let declare = try XCTUnwrap(contactRequest(), "\(first)")
        XCTAssertEqual(declare, .livingContact(.declare(.init(name: "ModelGate", file: "Sources/ModelGate.swift", reaches: .ai))))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        guard case .livingContact(let change) = declare else { return }
        let declared = try await carryOut(change, script: """
            \(pickType)
            const whole = lists();
            // The list of the blocks that reach a model is the panel's own section; an output of the same name stands inside Outputs.
            const ai = Array.from(view.querySelectorAll('.living-panel > details')).find(d => d.querySelector('summary').textContent.startsWith('AI'));
            const all = ai ? Array.from(ai.querySelectorAll('.living-hit')) : [];
            // The project's declaration heads the list, with the button that takes it back; the blocks follow.
            const rows = all.filter(n => n.querySelector('button')).map(n => n.textContent);
            const users = all.filter(n => !n.querySelector('button')).map(n => n.textContent);
            const first = all.length ? all[0].textContent : '';
            await pick('ModelGate');
            const offered = buttons();
            const said = view.querySelector('.living-panel').textContent;
            const open = fold().open;
            press('Remove the declaration');
            return JSON.stringify({ whole, rows, users, first, offered, said, open });
            """)
        let users = declared["users"] as? [String] ?? []
        XCTAssertTrue((declared["whole"] as? [String] ?? []).contains("AI: models and MCP (2)"), "ModelGate.run and Reviewer.review: \(declared)")
        XCTAssertTrue(users.contains { $0.hasPrefix("ModelGate.run") }, "the declared type's own function: \(declared)")
        XCTAssertEqual(declared["rows"] as? [String], ["ModelGate · declared by the project2 blocks · Sources/ModelGate.swift:1Remove"], "\(declared)")
        XCTAssertEqual(declared["first"] as? String, (declared["rows"] as? [String])?.first, "the declaration heads the list: \(declared)")
        XCTAssertTrue(users.contains { $0.hasPrefix("Reviewer.review") && $0.contains("ModelGate · declared by the project") }, "\(declared)")
        XCTAssertFalse(users.contains { $0.hasPrefix("Reviewer.title") || $0.hasPrefix("Wire.") }, "\(declared)")
        XCTAssertFalse((declared["offered"] as? [String] ?? []).contains("It reaches AI"), "\(declared)")
        XCTAssertEqual(declared["open"] as? Bool, true, "a declared type shows its declaration: \(declared)")
        XCTAssertTrue((declared["said"] as? String ?? "").contains("ModelGate is declared as the project's way to AI: 2 blocks are marked by it."), "\(declared)")
        // The file is the project's: the entry is in its root, read back as written.
        XCTAssertEqual(try ContactPointsStore.load(stand.root).entries, [.init(name: "ModelGate", file: "Sources/ModelGate.swift", reaches: .ai)])

        let remove = try XCTUnwrap(contactRequest())
        XCTAssertEqual(remove, .livingContact(.remove(name: "ModelGate", file: "Sources/ModelGate.swift")))
        guard case .livingContact(let back) = remove else { return }
        let removed = try await carryOut(back, script: "\(pickType) return JSON.stringify({ whole: lists() });")
        XCTAssertFalse((removed["whole"] as? [String] ?? []).contains { $0.hasPrefix("AI") || $0.hasPrefix("Declared") }, "\(removed)")
        XCTAssertEqual(try ContactPointsStore.load(stand.root).entries, [])

        // A name the code does not hold is refused with the reason, and the file gets no entry that marks nothing.
        let refused = try await carryOut(.declare(.init(name: "ModelGateway", file: "", reaches: .ai)), script: "return JSON.stringify({});")
        XCTAssertEqual(refused.count, 0)
        XCTAssertTrue((living.tool ?? "").contains("No type or function named ModelGateway is declared in the project."), "\(living.tool ?? "")")
        XCTAssertEqual(try ContactPointsStore.load(stand.root).entries, [])
        // A declaration written by hand for a type the code does not hold marks nothing; its list is open and says why.
        try Data("{ \"entries\": [ { \"name\": \"OldGate\", \"reaches\": \"database\" } ] }".utf8).write(to: file)
        let earlier = living.payload
        living.build(root: stand.root, scope: "")
        try await xrayWait(4000) { living.payload != earlier }
        let stale = try await stand.facts("""
            window.setLivingMap(rootPath, JSON.parse(payload));
            await new Promise(r => setTimeout(r, 500));
            const view = document.getElementById('arch-living');
            const list = Array.from(view.querySelectorAll('.living-panel > details')).find(d => d.querySelector('summary').textContent.startsWith('Databases'));
            return JSON.stringify({ open: !!list && list.open, summary: list ? list.querySelector('summary').textContent : '',
                                    rows: list ? Array.from(list.querySelectorAll('.living-row')).map(n => n.textContent) : [] });
            """, ["payload": try XCTUnwrap(living.payload), "rootPath": stand.store.rootPath ?? ""])
        XCTAssertEqual(stale["open"] as? Bool, true, "\(stale)")
        XCTAssertEqual(stale["summary"] as? String, "Databases (0)", "\(stale)")
        XCTAssertEqual(stale["rows"] as? [String], ["OldGate · declared by the projectNo type or function named OldGate is declared in the project.Remove"], "\(stale)")
        // A file written by hand that cannot be read is said, not replaced.
        let broken = Data("{ \"entries\": [ { \"name\": 7 } ] }".utf8)
        try broken.write(to: file)
        XCTAssertThrowsError(try ContactPointsStore.apply(.remove(name: "ModelGate", file: ""), root: stand.root))
        XCTAssertEqual(try Data(contentsOf: file), broken)
        // The map is still drawn, without the declarations, and the page says why.
        let before = living.payload
        living.build(root: stand.root, scope: "")
        try await xrayWait(4000) { living.payload != before }
        let unread = try await stand.facts("""
            window.setLivingMap(rootPath, JSON.parse(payload));
            await new Promise(r => setTimeout(r, 500));
            const view = document.getElementById('arch-living');
            const said = Array.from(view.querySelectorAll('.living-panel > p')).map(n => n.textContent);
            return JSON.stringify({ organs: view.querySelectorAll('.living-organ').length, said });
            """, ["payload": try XCTUnwrap(living.payload), "rootPath": stand.store.rootPath ?? ""])
        XCTAssertGreaterThan(unread["organs"] as? Int ?? 0, 0, "\(unread)")
        XCTAssertTrue((unread["said"] as? [String] ?? []).contains { $0.hasPrefix("xray-contact-points.json was not read, so nothing it declares is marked:") }, "\(unread)")
    }

    /// The scan keeps the entry points it read while the code is the same. A declaration changes what they reach
    /// without changing the code, so the next scan reads them again.
    func testAScanAfterADeclarationReadsWhatTheEntryPointsReachAgain() async throws {
        let stand = try await DevelopmentPageStand(files: [
            "server.js": "import { askModel } from \"./gate\";\nfunction reply(req) { return askModel(req.body); }\napp.post('/reply', reply);\n",
            "gate.js": "export function askModel(body) { return relay(body); }\n",
        ])
        defer { stand.close() }
        func reached() throws -> [String] {
            try XCTUnwrap(stand.store.entryScenarios?.first { $0.title.contains("/reply") }, "\(stand.store.entryScenarios ?? [])").touches.map(\.resource)
        }
        XCTAssertEqual(try reached(), [])
        try await stand.rescan()
        let kept = stand.store.scenarioSource
        XCTAssertEqual(try reached(), [])

        try ContactPointsStore.apply(.declare(.init(name: "askModel", file: "gate.js", reaches: .ai)), root: stand.root)
        try await stand.rescan()
        XCTAssertEqual(try reached(), ["AI"])
        XCTAssertEqual(stand.store.scenarioSource?.generation, kept?.generation, "the code is the same; the declaration is what changed")

        try ContactPointsStore.apply(.remove(name: "askModel", file: "gate.js"), root: stand.root)
        try await stand.rescan()
        XCTAssertEqual(try reached(), [])
    }

    /// BUG-187: a module of 203 classes was one picture of 203 dots. A module of more classes than one picture shows
    /// opens as the groups its own calls make; a group opens as its classes, and the path above the picture leads back.
    func testAModuleOfMoreClassesThanAPictureShowsOpensGroupByGroup() async throws {
        // Three circles of 15 classes, each calling the next three of its circle, and five classes nothing calls.
        var files = ["shop/a.swift": "", "shop/b.swift": "", "shop/c.swift": ""]
        for number in 0..<45 {
            let calls = [3, 6, 9].map { (number + $0) % 45 }.map { "        T\($0).run\($0)()\n" }.joined()
            files["shop/" + ["a", "b", "c"][number / 15] + ".swift", default: ""] += "enum T\(number) {\n    static func run\(number)() {\n\(calls)    }\n}\n"
        }
        for number in 0..<5 { files["shop/a.swift", default: ""] += "enum Lone\(number) {\n    static func alone\(number)() {}\n}\n" }
        let stand = try await DevelopmentPageStand(files: files)
        defer { stand.close() }
        let stored: [String: Any] = [
            "applications": [["name": "shop", "kind": "service", "tech": "Swift", "summary": "", "folders": ["shop"], "declarations": [String]()]],
            "libraries": [[String: Any]](), "services": [[String: Any]](), "excluded": [[String: Any]](), "ends": [String: Any](),
            "links": [[String: Any]](), "unaccounted": [String](), "unproven": 0,
        ]
        let system = try JSONDecoder().decode(SystemMap.self, from: JSONSerialization.data(withJSONObject: stored))
        try SchemaVersionedStore<SystemMapRecord>().save(SystemMapRecord(signature: "test", map: system, complete: true), to: SystemMapRecord.url(stand.root))
        try await stand.show()
        stand.store.living.build(root: stand.root, scope: "")
        try await xrayWait(2000) { stand.store.living.payload != nil }
        let seen = try await stand.facts("""
            document.querySelector('[data-arch-view="living"]').click();
            await new Promise(r => setTimeout(r, 1500));
            window.setLivingMap(rootPath, JSON.parse(payload));
            await new Promise(r => setTimeout(r, 500));
            const view = document.getElementById('arch-living');
            const bodies = () => Array.from(view.querySelectorAll('.living-organ')).map(n => n.querySelector('b').textContent);
            const path = () => Array.from(view.querySelectorAll('.living-crumbs button')).filter(b => !b.classList.contains('living-chosen')).map(b => b.textContent);
            const open = async name => {
                Array.from(view.querySelectorAll('.living-organ')).find(n => n.querySelector('b').textContent === name)
                    .dispatchEvent(new MouseEvent('dblclick', { bubbles: true }));
                await new Promise(r => setTimeout(r, 400));
            };
            const back = async name => {
                Array.from(view.querySelectorAll('.living-crumbs button')).find(b => b.textContent === name).click();
                await new Promise(r => setTimeout(r, 400));
            };
            const seen = {};
            await open('shop');
            seen.module = { bodies: bodies(), path: path() };
            const group = seen.module.bodies.find(name => name.startsWith('Around T'));
            await open(group);
            seen.group = { name: group, bodies: bodies(), path: path(), panel: view.querySelector('.living-panel b').textContent };
            await open(seen.group.bodies[0]);
            seen.inClass = { path: path() };
            await back(group);
            seen.returned = { bodies: bodies().length, path: path() };
            await back(seen.module.path[2]);
            seen.top = { bodies: bodies(), path: path() };
            await open('Not linked inside this part');
            seen.loose = { bodies: bodies().sort(), path: path() };
            return JSON.stringify(seen);
            """, ["payload": try XCTUnwrap(stand.store.living.payload), "rootPath": stand.store.rootPath ?? ""])
        func part(_ name: String) throws -> [String: Any] { try XCTUnwrap(seen[name] as? [String: Any], "\(seen)") }
        // The only application has one part, so opening it shows that part: four bodies in place of fifty.
        let module = try part("module")
        let groups = try XCTUnwrap(module["bodies"] as? [String])
        XCTAssertEqual(groups.count, 4, "\(seen)")
        XCTAssertEqual(groups.filter { $0.hasPrefix("Around T") }.count, 3, "\(seen)")
        XCTAssertTrue(groups.contains("Not linked inside this part"), "\(seen)")
        let modulePath = try XCTUnwrap(module["path"] as? [String])
        XCTAssertEqual(modulePath.count, 3, "whole program, application, part: \(seen)")
        // A group opens as its own classes, all of one circle, and is the last step of the path.
        let group = try part("group")
        let classes = try XCTUnwrap(group["bodies"] as? [String])
        XCTAssertEqual(classes.count, 15, "\(seen)")
        XCTAssertEqual(Set(classes.map { (Int($0.dropFirst()) ?? -1) % 3 }).count, 1, "\(seen)")
        XCTAssertEqual(group["path"] as? [String], modulePath + [group["name"] as? String ?? ""], "\(seen)")
        XCTAssertEqual(group["panel"] as? String, group["name"] as? String, "the panel is about the group: \(seen)")
        // A class stands inside its group, and the group's step leads back to the fifteen.
        XCTAssertEqual(try part("inClass")["path"] as? [String], modulePath + [group["name"] as? String ?? "", classes[0]], "\(seen)")
        XCTAssertEqual(try part("returned")["bodies"] as? Int, 15, "\(seen)")
        XCTAssertEqual(try part("returned")["path"] as? [String], modulePath + [group["name"] as? String ?? ""], "\(seen)")
        // The step of the part shows the groups again; what nothing calls is together.
        XCTAssertEqual(try part("top")["bodies"] as? [String], groups, "\(seen)")
        XCTAssertEqual(try part("top")["path"] as? [String], modulePath, "\(seen)")
        XCTAssertEqual(try part("loose")["bodies"] as? [String], (0..<5).map { "Lone\($0)" }, "\(seen)")
    }

    /// BUG-187: a level of two hundred classes was six columns of dots with forty names on top of each other. The
    /// picture is as wide as its room, a name is drawn only where it has room, and the pointer names the rest.
    func testALevelOfTwoHundredClassesFillsItsRoomAndNoNameCoversAnother() async throws {
        // Two hundred classes that call nothing: the calls give no reason to divide them, so they are one level.
        var source = ""
        for number in 0..<200 {
            // The first is the heaviest: its name comes first.
            let functions = (0..<(number == 0 ? 9 : 1)).map { "    static func run\(number)x\($0)() {}\n" }.joined()
            source += "enum Lone\(number) {\n\(functions)}\n"
        }
        let stand = try await DevelopmentPageStand(files: ["shop/a.swift": source])
        defer { stand.close() }
        let stored: [String: Any] = [
            "applications": [["name": "shop", "kind": "service", "tech": "Swift", "summary": "", "folders": ["shop"], "declarations": [String]()]],
            "libraries": [[String: Any]](), "services": [[String: Any]](), "excluded": [[String: Any]](), "ends": [String: Any](),
            "links": [[String: Any]](), "unaccounted": [String](), "unproven": 0,
        ]
        let system = try JSONDecoder().decode(SystemMap.self, from: JSONSerialization.data(withJSONObject: stored))
        try SchemaVersionedStore<SystemMapRecord>().save(SystemMapRecord(signature: "test", map: system, complete: true), to: SystemMapRecord.url(stand.root))
        // Frames are only drawn for a window the system counts as on screen: transparent, click-through, never key.
        stand.page.web.window?.alphaValue = 0
        stand.page.web.window?.ignoresMouseEvents = true
        stand.page.web.window?.orderFrontRegardless()
        try await stand.show()
        stand.store.living.build(root: stand.root, scope: "")
        try await xrayWait(2000) { stand.store.living.payload != nil }
        let seen = try await stand.facts("""
            document.querySelector('[data-arch-view="living"]').click();
            await new Promise(r => setTimeout(r, 1500));
            window.setLivingMap(rootPath, JSON.parse(payload));
            const wait = () => new Promise(r => setTimeout(r, 700));
            await wait();
            const view = document.getElementById('arch-living'), kit = window.MVArchitecture.living.kit;
            Array.from(view.querySelectorAll('.living-organ')).find(n => n.querySelector('b').textContent === 'shop')
                .dispatchEvent(new MouseEvent('dblclick', { bubbles: true }));
            await wait();
            const names = () => kit.view().labels.filter(label => label.node.classList.contains('living-organ'));
            const drawn = () => names().filter(label => label.node.style.display !== 'none');
            const box = label => label.node.getBoundingClientRect();
            const middle = label => { const at = box(label); return [at.left + at.width / 2, at.top + at.height / 2]; };
            const title = label => label.node.querySelector('b').textContent;
            const level = () => {
                const shown = drawn(), boxes = shown.map(box);
                let covered = 0;
                boxes.forEach((a, i) => boxes.slice(i + 1).forEach(b => {
                    if (a.left < b.right - 1 && b.left < a.right - 1 && a.top < b.bottom - 1 && b.top < a.bottom - 1) covered++;
                }));
                // How large a body is on the screen, from two names that stand far apart in the picture.
                const far = shown.slice().sort((a, b) => a.at.x - b.at.x), first = far[0], last = far[far.length - 1];
                const scale = Math.abs(middle(last)[0] - middle(first)[0]) / Math.abs(last.at.x - first.at.x);
                const bodies = kit.view().bodies, canvas = view.querySelector('.living-canvas').getBoundingClientRect();
                return { bodies: bodies.length, names: names().length, drawn: shown.length, covered, titles: shown.map(title),
                    columns: new Set(bodies.map(body => Math.round(body.at.x))).size,
                    smallest: 2 * Math.min(...bodies.map(body => body.radius)) * scale,
                    inside: boxes.every(at => at.right > canvas.left && at.left < canvas.right && at.bottom > canvas.top && at.top < canvas.bottom) };
            };
            const seen = { whole: level() };
            // A part is chosen: the names are its own and those of what it is linked with, here nothing.
            const other = drawn().find(label => title(label) !== 'Lone0'), at = middle(other);
            const functions = kit.view().bodies.find(body => body.name === title(other)).bricks.length;
            drawn().find(label => title(label) === 'Lone0').node.querySelector('b').click();
            await wait();
            seen.chosen = { titles: drawn().map(title) };
            // The pointer names a body that has no name of its own now.
            view.querySelector('.living-canvas canvas').dispatchEvent(new PointerEvent('pointermove', { bubbles: true, clientX: at[0], clientY: at[1] }));
            const tip = view.querySelector('.living-tip');
            seen.pointed = { shown: tip.style.display, text: tip.textContent, body: title(other) + functions + ' functions' };
            return JSON.stringify(seen);
            """, ["payload": try XCTUnwrap(stand.store.living.payload), "rootPath": stand.store.rootPath ?? ""])
        let whole = try XCTUnwrap(seen["whole"] as? [String: Any], "\(seen)")
        XCTAssertEqual(whole["bodies"] as? Int, 200, "\(seen)")
        XCTAssertEqual(whole["names"] as? Int, 200, "every body may be named: \(whole)")
        // No name covers another, and the picture is not left without names.
        XCTAssertEqual(whole["covered"] as? Int, 0, "\(whole)")
        XCTAssertGreaterThanOrEqual(whole["drawn"] as? Int ?? 0, 30, "\(whole)")
        XCTAssertEqual(whole["inside"] as? Bool, true, "\(whole)")
        let titles = try XCTUnwrap(whole["titles"] as? [String])
        XCTAssertEqual(titles.first, "Lone0", "the heaviest is named first: \(titles)")
        // The picture is as wide as its room: more columns than the six there were, and bodies one can point at.
        XCTAssertGreaterThan(whole["columns"] as? Int ?? 0, 10, "\(whole)")
        // Between both side panels of a window 1200 points wide; the six columns drew it 3.5 points across.
        XCTAssertGreaterThanOrEqual(whole["smallest"] as? Double ?? 0, 6.5, "the smallest body, in points on the screen: \(whole)")
        XCTAssertEqual((try XCTUnwrap(seen["chosen"] as? [String: Any]))["titles"] as? [String], ["Lone0"], "\(seen)")
        let pointed = try XCTUnwrap(seen["pointed"] as? [String: Any], "\(seen)")
        XCTAssertEqual(pointed["shown"] as? String, "block", "\(seen)")
        XCTAssertEqual(pointed["text"] as? String, pointed["body"] as? String, "\(seen)")
    }

    /// The Living tab shows the program three ways. Each button shows its own picture: the form and the deployment in
    /// space, the applications on a flat board. The floors of "Layers" are gone (Boris, 2026-12-27).
    func testTheLivingTabOffersTheFormTheDeploymentAndTheApplications() async throws {
        let stand = try await DevelopmentPageStand(files: [
            "Sources/Invoice.swift": "struct Invoice {\n    let tax: Tax\n    func total() -> Double { tax.rate() }\n}\n",
            "Other/Tax.swift": "struct Tax {\n    func rate() -> Double { 0.2 }\n}\n",
        ])
        defer { stand.close() }
        try await stand.show()
        stand.store.living.build(root: stand.root, scope: "")
        try await xrayWait(2000) { stand.store.living.payload != nil }
        let seen = try await stand.facts("""
            document.querySelector('[data-arch-view="living"]').click();
            await new Promise(r => setTimeout(r, 1500));
            window.setLivingMap(rootPath, JSON.parse(payload));
            await new Promise(r => setTimeout(r, 500));
            const view = document.getElementById('arch-living');
            const shown = el => !!el && el.getClientRects().length > 0;
            const buttons = Array.from(view.querySelectorAll('.living-modes button'));
            const pictures = {};
            for (const button of buttons) {
                button.click();
                await new Promise(r => setTimeout(r, 400));
                pictures[button.textContent] = { on: button.classList.contains('on'), space: shown(view.querySelector('.living-canvas')),
                    board: shown(view.querySelector('.living-board')), hint: view.querySelector('.living-head p').textContent.slice(0, 24) };
            }
            return JSON.stringify({ names: buttons.map(b => b.textContent), pictures });
            """, ["payload": try XCTUnwrap(stand.store.living.payload), "rootPath": stand.store.rootPath ?? ""])
        XCTAssertEqual(seen["names"] as? [String], ["Living form", "Deployment", "Applications"], "\(seen)")
        let pictures = try XCTUnwrap(seen["pictures"] as? [String: [String: Any]], "\(seen)")
        XCTAssertEqual(pictures["Living form"]?["space"] as? Bool, true, "\(seen)")
        XCTAssertEqual(pictures["Living form"]?["board"] as? Bool, false, "\(seen)")
        XCTAssertEqual(pictures["Deployment"]?["space"] as? Bool, true, "the deployment stands in space: \(seen)")
        XCTAssertEqual(pictures["Deployment"]?["board"] as? Bool, false, "\(seen)")
        XCTAssertEqual(pictures["Applications"]?["board"] as? Bool, true, "the applications are a board: \(seen)")
        XCTAssertEqual(pictures["Applications"]?["space"] as? Bool, false, "\(seen)")
        XCTAssertEqual(pictures["Deployment"]?["hint"] as? String, "Where the program is bui", "each mode has its own hint: \(seen)")
        XCTAssertEqual(pictures["Applications"]?["hint"] as? String, "What the repository is m", "\(seen)")
    }

    /// The Deployment mode is a scene of places (Boris, 2026-12-27: "show in 3D how deployment really happens, from where
    /// to where, on which places"; "let me go inside an application; show the databases, that ours is local, whom we talk
    /// to; where the user's browser is, the part of the application that calls the server must be seen"). The map the
    /// assistant answers and the applications of the system map go the app's way into the page.
    func testTheDeploymentIsASceneOfPlacesAndAnApplicationOpensToItsParts() async throws {
        let stand = try await DevelopmentPageStand(files: [
            "apps/site/package.json": "{ \"name\": \"site\" }\n",
            // The page reads a file and the worker writes one: only writing keeps something on a place.
            "apps/site/src/api.ts": "export async function loadOrders() {\n    return fetch('/api/orders');\n}\n"
                + "export function readSettings() {\n    return fs.readFileSync('settings.json');\n}\n",
            "apps/site/src/pages.ts": "import { loadOrders } from './api';\nexport function showOrders() {\n    return loadOrders();\n}\n",
            "services/api/main.go": "package main\n\nfunc main() {\n\tserve()\n}\n\nfunc serve() {}\n",
            "services/worker/main.go": "package main\n\nfunc main() {\n\tresize()\n}\n\nfunc resize() {}\n\n"
                + "func keep() {\n\tos.WriteFile(\"out.png\", nil, 0o600)\n}\n",
            ".github/workflows/deploy.yml": "name: Deploy\non: push\njobs:\n  deploy:\n    steps:\n      - run: docker build .\n",
        ])
        defer { stand.close() }
        // The applications and what each does at its boundary, as the stored map of a project holds them.
        func cited(_ path: String, _ line: Int) -> [String: Any] { ["path": path, "line": line, "quote": ""] }
        func end(_ action: String, _ medium: String, _ target: String, _ path: String, _ line: Int) -> [String: Any] {
            ["action": action, "medium": medium, "address": "", "target": target, "evidence": cited(path, line)]
        }
        func service(_ name: String, _ kind: String) -> [String: Any] { ["name": name, "kind": kind, "summary": "", "declarations": [String]()] }
        let stored: [String: Any] = [
            "applications": [
                ["name": "site", "kind": "web", "tech": "TypeScript", "summary": "The pages of the shop.", "folders": ["apps/site"],
                 "declarations": ["apps/site/package.json"], "evidence": cited("apps/site/package.json", 1)],
                ["name": "api", "kind": "service", "tech": "Go", "summary": "Orders.", "folders": ["services/api"],
                 "declarations": ["services/api/main.go"], "evidence": cited("services/api/main.go", 3)],
                // No deployment file names this one: the service starts it as a process.
                ["name": "worker", "kind": "service", "tech": "Go", "summary": "Resizes pictures.", "folders": ["services/worker"],
                 "declarations": ["services/worker/main.go"], "evidence": cited("services/worker/main.go", 3)],
            ],
            "libraries": [[String: Any]](), "excluded": [[String: Any]](), "links": [[String: Any]](), "unaccounted": [String](), "unproven": 0,
            "services": [service("PostgreSQL", "database"), service("SQLite", "database"), service("Stripe", "external"), service("ffmpeg", "external"),
                         // A store with a name of its own, and the product that provides it (BUG-181).
                         service("Sessions", "cache").merging(["product": "Redis", "host": "Upstash",
                                                               "hostEvidence": cited("services/api/main.go", 7)]) { $1 },
                         // A service of the same provider that is no store stands on its place as well.
                         service("Rate limits", "external").merging(["host": "Upstash", "hostEvidence": cited("services/worker/main.go", 7)]) { $1 }],
            "ends": ["site": [end("calls", "http", "api", "apps/site/src/api.ts", 2), end("calls", "http", "Stripe", "apps/site/src/api.ts", 2)],
                     "api": [end("serves", "http", "", "services/api/main.go", 7), end("writes", "database", "PostgreSQL", "services/api/main.go", 7),
                             end("uses", "database", "SQLite", "services/api/main.go", 7), end("spawns", "process", "worker", "services/api/main.go", 4),
                             end("reads", "database", "Sessions", "services/api/main.go", 7)],
                     "worker": [end("calls", "process", "ffmpeg", "services/worker/main.go", 7),
                                end("calls", "http", "Rate limits", "services/worker/main.go", 7)]],
        ]
        var system = try JSONDecoder().decode(SystemMap.self, from: JSONSerialization.data(withJSONObject: stored))
        system.link()
        try SchemaVersionedStore<SystemMapRecord>().save(SystemMapRecord(signature: "test", map: system, complete: true), to: SystemMapRecord.url(stand.root))

        // What the assistant answers: every running thing names its place, the job where it runs, and what is there
        // only for development or tests says so (BUG-180).
        func node(_ id: String, _ kind: String, _ name: String, _ tech: String, parent: String = "", runsOn: String = "", path: String = "",
                  stage: String = "") -> [String: Any] {
            ["id": id, "name": name, "kind": kind, "tech": tech, "summary": "", "parent": parent, "runsOn": runsOn, "stage": stage, "runs": [String](),
             "path": path, "line": path.isEmpty ? 0 : 1, "steps": kind == "job" ? [["name": "docker build", "summary": "", "path": path, "line": 6]] : []]
        }
        let answer: [String: Any] = ["nodes": [
            node("deploy", "job", "Deploy", "push to main", runsOn: "gha", path: ".github/workflows/deploy.yml"),
            node("gha", "infra", "GitHub Actions", "CI"), node("image", "artifact", "api image", "Docker image"),
            node("registry", "external", "Registry", "container registry"), node("cluster", "infra", "Cluster", "ECS"),
            node("api", "service", "api", "Go", parent: "cluster", path: "services/api/main.go"),
            node("db", "datastore", "orders", "PostgreSQL", parent: "cluster"),
            node("workers", "infra", "Workers", "wrangler"), node("relay", "service", "relay", "Worker", parent: "workers"),
            node("browser", "device", "Customer's browser", "any device"),
            node("site", "client", "site", "TypeScript", parent: "browser", path: "apps/site/package.json"),
            // The database the workflow starts for its tests, and the stack of local development.
            node("ci-db", "datastore", "test database", "PostgreSQL", parent: "gha", stage: "test"),
            node("compose", "infra", "Docker Compose", "compose.yaml", stage: "development"),
            node("mail", "service", "mail", "Mailpit", parent: "compose"),
            // A service of the platform that holds nothing of the program and only calls it.
            node("clock", "infra", "Scheduler", "cron", parent: "cluster"),
        ], "edges": [["source": "clock", "target": "api", "label": "HTTPS"],
                     ["source": "deploy", "target": "image", "label": "makes"], ["source": "image", "target": "registry", "label": "published to"],
                     ["source": "image", "target": "api", "label": "deployed to"], ["source": "site", "target": "api", "label": "HTTPS"]]]
        let modules = try XCTUnwrap(stand.store.snapshot?.view("modules"))
        let ids = ArchitectureStore.deploymentIDs(answer, allowed: [])
        XCTAssertEqual(ids.count, 15, "\(ids)")
        let drawn = ArchitectureStore.deploymentView(.init(object: answer, ids: ids, modules: modules, root: stand.root))
        XCTAssertEqual(drawn.edges.first { $0.label == "runs on" }.map { "\($0.source) \($0.target)" }, "p:deploy p:gha", "where a job runs is a link")
        XCTAssertNil(drawn.nodes.first { $0.id == "p:deploy" }?.parent.flatMap { $0 == "p:" ? nil : $0 }, "a job stands in nothing")
        XCTAssertEqual(drawn.nodes.first { $0.id == "p:compose" }?.tags, ["development"], "the stage of a place is kept with it")
        XCTAssertNil(drawn.nodes.first { $0.id == "p:cluster" }?.tags)
        stand.store.snapshot?.views.append(drawn)
        stand.store.systemRecord = SystemMapRecord(signature: "test", map: system, complete: true)
        try await stand.show()
        stand.store.living.build(root: stand.root, scope: "")
        try await xrayWait(2000) { stand.store.living.payload != nil }

        // The Deployment tab of the X-Ray, opened before the Living map ever was: it asks for the code map by itself, and
        // what only the code map says (the files an application writes) is drawn when it arrives (BUG-182).
        let early = try await stand.facts("""
            document.querySelector('[data-arch-view="deployment"]').click();
            await new Promise(r => setTimeout(r, 700));
            const cy = window.MVArchitecture.cy;
            const on = name => cy.nodes().filter(n => n.data('label').split('\\n')[0] === name).children().map(c => c.data('label').split('\\n')[0]).sort();
            const before = on('Cluster');
            window.setLivingMap(rootPath, JSON.parse(payload));
            await new Promise(r => setTimeout(r, 500));
            return JSON.stringify({ before, after: on('Cluster'), form: document.getElementById('arch-living').hidden });
            """, ["payload": try XCTUnwrap(stand.store.living.payload), "rootPath": stand.store.rootPath ?? ""])
        let asked = stand.page.bridge.messages.compactMap { $0["payload"] as? [String: Any] }.compactMap { $0["action"] as? String }
        XCTAssertTrue(asked.contains("livingBuild"), "the tab asks for the code map: \(asked)")
        XCTAssertEqual(early["before"] as? [String], ["SQLite", "Scheduler", "api", "ffmpeg", "orders", "worker"], "\(early)")
        XCTAssertEqual(early["after"] as? [String], ["Files on disk", "SQLite", "Scheduler", "api", "ffmpeg", "orders", "worker"],
                       "the tab is drawn again when the code map arrives: \(early)")
        XCTAssertEqual(early["form"] as? Bool, true, "the Living form stays hidden")

        let seen = try await stand.facts("""
            try {
            document.querySelector('[data-arch-view="living"]').click();
            await new Promise(r => setTimeout(r, 1500));
            window.setLivingMap(rootPath, JSON.parse(payload));
            await new Promise(r => setTimeout(r, 400));
            const view = document.getElementById('arch-living');
            Array.from(view.querySelectorAll('.living-modes button')).find(b => b.textContent === 'Deployment').click();
            await new Promise(r => setTimeout(r, 700));
            const canvas = view.querySelector('.living-canvas canvas');
            const text = cls => view.querySelector(cls).textContent;
            const tags = cls => Array.from(view.querySelectorAll('.living-sign' + cls)).map(n => Array.from(n.children).map(c => c.textContent).join(' | ') || n.textContent);
            // The names in the panel choose the things of the picture, as a click on the thing does.
            const row = async name => {
                const found = Array.from(view.querySelectorAll('.living-panel .living-hit, .living-panel button')).find(n => n.firstChild.textContent === name);
                if (found) found.click();
                await new Promise(r => setTimeout(r, name.startsWith('Look inside') ? 600 : 150));
                return Boolean(found);
            };
            const whole = { sites: tags('.site'), items: tags('.item').sort(), zones: tags('.zone'), verdict: text('.living-verdict'), panel: text('.living-panel'),
                            search: view.querySelector('.living-search').getClientRects().length };
            const place = { hit: await row('Cluster'), panel: text('.living-panel') };
            const api = { hit: await row('api'), panel: text('.living-panel'), dim: tags('.dim').length };
            const relay = { hit: await row('← All places') && await row('Workers') && await row('relay'), panel: text('.living-panel') };
            const store = { hit: await row('← All places') && await row('Cluster') && await row('SQLite'), panel: text('.living-panel') };
            const started = { hit: await row('← All places') && await row('Cluster') && await row('worker'), panel: text('.living-panel') };
            const helper = { hit: await row('← All places') && await row('GitHub Actions') && await row('test database'), panel: text('.living-panel') };
            const lab = { hit: await row('← All places') && await row('Docker Compose'), panel: text('.living-panel') };
            const tool = { hit: await row('← All places') && await row('Cluster') && await row('ffmpeg'), panel: text('.living-panel') };
            const device = { hit: await row('← All places') && await row("Customer's browser"), panel: text('.living-panel') };
            const inside = { hit: await row('site') && await row('Look inside →'), crumbs: text('.living-crumbs'), verdict: text('.living-verdict'), parts: tags('.part'),
                             near: tags('.near').sort(), zones: tags('.zone'), wires: tags('.wire').sort(), panel: text('.living-panel') };
            const part = { hit: await row(inside.parts.length ? inside.parts[0].split(' | ')[0] : ''), panel: text('.living-panel') };
            const back = view.querySelector('.living-crumbs button');
            if (back) back.click();
            await new Promise(r => setTimeout(r, 500));
            const returned = { sites: tags('.site').length, crumbs: text('.living-crumbs') };
            // The service the page calls: the part the call arrives in, and the stores on its place.
            const called = { hit: await row('← All places') && await row('Cluster') && await row('api') && await row('Look inside →'), zones: tags('.zone').sort(),
                             near: tags('.near').sort(), wires: tags('.wire').sort(), verdict: text('.living-verdict') };
            const door = { hit: await row(tags('.part').length ? tags('.part')[0].split(' | ')[0] : ''), panel: text('.living-panel') };
            // The Deployment tab of the X-Ray draws the same model flat: a place is a box, what stands on it is inside.
            document.querySelector('[data-arch-view="deployment"]').click();
            await new Promise(r => setTimeout(r, 900));
            const cy = window.MVArchitecture.cy;
            const first = n => n.data('label').split('\\n')[0];
            const headings = cy.nodes().filter(n => n.data('kind') === 'heading').sort((a, b) => a.position('x') - b.position('x'));
            const flat = { titles: headings.map(n => n.data('label')), columns: {}, on: {}, hidden: view.hidden,
                           links: cy.edges().map(e => first(e.source()) + ' > ' + first(e.target()) + (e.data('label') ? ' | ' + e.data('label') : '')).sort() };
            cy.nodes().orphans().filter(n => n.data('kind') !== 'heading').forEach(n => {
                const title = cy.getElementById('heading:' + n.data('column')).data('label');
                flat.columns[title] = (flat.columns[title] || []).concat(n.data('label').split('\\n').join(' | ')).sort();
                if (n.children().length) flat.on[first(n)] = n.children().map(c => c.data('label').split('\\n').join(' | ')).sort();
            });
            cy.getElementById('p:deploy').emit('tap');
            await new Promise(r => setTimeout(r, 200));
            flat.card = document.getElementById('arch-details').textContent;
            return JSON.stringify({ whole, place, api, relay, store, started, helper, lab, tool, device, inside, part, back: returned, called, door, flat });
            } catch (error) { return JSON.stringify({ failed: String(error) + ' ' + String(error.stack).slice(0, 900) }); }
            """, ["payload": try XCTUnwrap(stand.store.living.payload), "rootPath": stand.store.rootPath ?? ""])
        XCTAssertNil(seen["failed"], "the page ran into an error")
        func part(_ name: String) throws -> [String: Any] { try XCTUnwrap(seen[name] as? [String: Any], "\(name): \(seen)") }
        func said(_ name: String, _ field: String) throws -> String { try XCTUnwrap(try part(name)[field] as? String, "\(name).\(field): \(seen)") }

        try checkTheDeploymentTab(try part("flat"))
        // The places, by kind, and what stands on each.
        let whole = try part("whole")
        // The CI service is one place, and the stack of local development is not among the places the program runs on.
        // A place inside another that nothing stands on is a thing of that place, not a place of its own.
        XCTAssertEqual((whole["sites"] as? [String] ?? []).sorted(), ["Cluster | ECS", "Customer's browser | any device",
            "Docker Compose | compose.yaml · local development", "GitHub Actions | CI", "Registry | container registry",
            "Upstash", "Workers | wrangler · nothing deploys here"], "\(whole)")
        XCTAssertEqual(whole["zones"] as? [String], ["DEVELOPMENT AND TESTS", "BUILT ON", "PACKAGES", "KEPT IN", "RUNS ON", "OUTSIDE WORLD"], "\(whole)")
        let items = whole["items"] as? [String] ?? []
        for expected in ["Deploy", "api | Go", "orders | PostgreSQL", "SQLite | local", "relay | Worker", "site | TypeScript", "Stripe", "api image",
                         "worker", "ffmpeg | program on this machine", "test database | PostgreSQL", "mail | Mailpit", "Scheduler | cron",
                         "Sessions | Redis", "Rate limits"] {
            XCTAssertTrue(items.contains(expected), "\(expected) stands in the scene: \(items)")
        }
        XCTAssertEqual(items.filter { $0 == "Files on disk | local" }.count, 1, "only the place whose code writes files keeps files: \(items)")
        XCTAssertEqual(whole["search"] as? Int, 0, "the search of the form is not offered here")
        let verdict = try said("whole", "verdict")
        XCTAssertTrue(verdict.hasPrefix("Ends up in 2 places: Cluster, Customer's browser. Packages are kept in Registry."), verdict)
        XCTAssertTrue(verdict.contains("Data: SQLite, Files on disk local on Cluster; orders on Cluster; Sessions on Upstash."),
                      "local data is told apart from the platform's, a store is on the place of its provider, where the program does "
                        + "not end up, and the test database is no data of the program: \(verdict)")
        XCTAssertTrue(verdict.contains("Starts programs on the same machine: ffmpeg. Talks to the outside: Stripe."),
                      "a program started as a process is not the outside world, and neither is a service that stands on the place "
                        + "of its provider: \(verdict)")
        XCTAssertTrue(verdict.contains("1 place is declared, but nothing in the repository deploys there: Workers."), verdict)

        // A place says how things get there and what is installed on it.
        let place = try said("place", "panel")
        for expected in ["Cluster", "Where it runs · ECS", "Deploy on GitHub Actions → api image → deployed to api", "Installed here", "orders", "SQLite", "worker",
                         "Scheduler"] {
            XCTAssertTrue(place.contains(expected), "\(expected): \(place)")
        }
        // What exists for tests or for development says so, and is no place the program is deployed to.
        let helper = try said("helper", "panel")
        XCTAssertTrue(helper.contains("tests only · on GitHub Actions") && helper.contains("It is started for the tests"), helper)
        let lab = try said("lab", "panel")
        XCTAssertTrue(lab.contains("Development and tests") && lab.contains("The program is not deployed here.") && lab.contains("mail"), lab)
        // A program an application starts as a process stands where that application runs.
        let tool = try said("tool", "panel")
        XCTAssertTrue(tool.contains("program on the same machine · on Cluster") && tool.contains("start as a process") && tool.contains("worker"), tool)
        let device = try said("device", "panel")
        XCTAssertTrue(device.contains("Where it runs: the user's device") && device.contains("Nothing is deployed to this place"), device)

        // A thing of the picture: how it gets there, what it keeps, whom it calls.
        XCTAssertEqual(try part("api")["hit"] as? Bool, true, "\(seen)")
        let api = try said("api", "panel")
        for expected in ["api", "service · Go · on Cluster", "Look inside", "Deploy on GitHub Actions → api image → deployed to Cluster", "orders",
                         "on the same place, Cluster", "SQLite", "local · on Cluster", "No outside calls found in its code.", "is called by it · HTTP · on Customer's browser"] {
            XCTAssertTrue(api.contains(expected), "\(expected): \(api)")
        }
        XCTAssertGreaterThan(try part("api")["dim"] as? Int ?? 0, 0, "what is not on its routes fades")
        let relay = try said("relay", "panel")
        XCTAssertTrue(relay.contains("No workflow or script that puts it on Workers was found."), relay)
        XCTAssertTrue(relay.contains("it has no inside to show") && relay.contains("No data store found in its code."), relay)
        XCTAssertTrue(try said("store", "panel").contains("Local: it lives on Cluster, beside the application that uses it."), "\(seen)")
        // No deployment file names the worker: the service starts it, so it runs where the service runs.
        let started = try said("started", "panel")
        XCTAssertTrue(started.contains("on Cluster") && started.contains("Started by api as a process, so it runs where api runs.")
                      && started.contains("Programs on the same machine") && started.contains("ffmpeg"), started)

        // A double click on the page application: its parts, and the part that calls the server.
        XCTAssertEqual(try part("inside")["hit"] as? Bool, true, "\(seen)")
        XCTAssertEqual(try said("inside", "crumbs"), "← Whole deploymentCustomer's browser  ▸  site")
        let inner = try said("inside", "verdict")
        XCTAssertTrue(inner.hasPrefix("Inside site on Customer's browser:") && inner.contains("No data store found in its code.")
                      && inner.contains("Outside calls: Stripe."), inner)
        let inside = try part("inside")
        XCTAssertFalse((inside["parts"] as? [String] ?? []).isEmpty, "the application has parts: \(inside)")
        XCTAssertEqual(inside["near"] as? [String], ["Stripe | outside world", "api | on Cluster"], "\(inside)")
        XCTAssertEqual(inside["zones"] as? [String], ["IT CALLS"], "\(inside)")
        XCTAssertTrue((inside["wires"] as? [String] ?? []).contains("HTTP"), "the call to the server is named: \(inside)")
        let calling = try said("part", "panel")
        XCTAssertTrue(calling.contains("part of site") && calling.contains("Calls") && calling.contains("HTTP · on Cluster")
                      && calling.contains("apps/site/src/api.ts:2"), "the part that calls the server, with its line: \(calling)")
        XCTAssertEqual(try part("back")["sites"] as? Int, 7, "the way back shows the whole deployment again")

        // Inside the service: who calls it, into which part, and the data on its place.
        let called = try part("called")
        XCTAssertEqual(called["hit"] as? Bool, true, "\(seen)")
        XCTAssertEqual(called["zones"] as? [String], ["CALLS IT", "DATA ON THIS PLACE", "IT CALLS"], "\(called)")
        XCTAssertEqual(called["near"] as? [String], ["SQLite | local · on Cluster", "Scheduler | on the same place, Cluster", "Sessions | on Upstash", "orders | on the same place, Cluster", "site | on Customer's browser",
                                                     "worker | on the same place, Cluster"], "\(called)")
        let within = try said("called", "verdict")
        XCTAssertTrue(within.contains("Data: SQLite (local, on this place); orders (on the same place, Cluster), Sessions (on Upstash).")
                      && within.contains("No outside calls found in its code."), within)
        let door = try said("door", "panel")
        XCTAssertTrue(door.contains("Is called by") && door.contains("site") && door.contains("HTTP · on Customer's browser"),
                      "the part the page's call arrives in: \(door)")
    }

    /// The card on the left and the details on the right are dragged to the width the person wants, fold away, and
    /// come back as they were left for this project (Boris, 2026-12-27: "either too little room or too much"). They
    /// lie over the picture, which keeps the whole view ("it need not stay between the panels").
    /// BUG-182: the Deployment tab draws the model the scene draws, flat: a place is a box and what stands on it is
    /// inside, in columns named as the zones of the scene.
    private func checkTheDeploymentTab(_ flat: [String: Any]) throws {
        XCTAssertEqual(flat["titles"] as? [String], ["Built on", "Packages", "Kept in", "Runs on", "Outside world", "Development and tests"],
                       "the columns stand in the order of the way from a build to where it runs: \(flat)")
        let columns = try XCTUnwrap(flat["columns"] as? [String: [String]], "\(flat)")
        XCTAssertEqual(columns["Built on"], ["GitHub Actions | CI"])
        XCTAssertEqual(columns["Packages"], ["api image | Docker image"])
        XCTAssertEqual(columns["Kept in"], ["Registry | container registry"])
        XCTAssertEqual(columns["Runs on"], ["Cluster | ECS", "Customer's browser | any device", "Upstash | provides what stands here",
                                            "Workers | wrangler · nothing deploys here"], "a place nothing is shipped to says so")
        XCTAssertEqual(columns["Outside world"], ["Stripe"], "a program started on the same machine and a service on its provider's place are not here")
        XCTAssertEqual(columns["Development and tests"], ["Docker Compose | compose.yaml · local development"],
                       "the stack of local development is not among the places the program runs on")
        let on = try XCTUnwrap(flat["on"] as? [String: [String]], "\(flat)")
        XCTAssertEqual(on["GitHub Actions"], ["Deploy | push to main", "test database | PostgreSQL · tests only"],
                       "a builder stands on the place it runs on, with the helpers of its tests")
        XCTAssertEqual(on["Cluster"], ["Files on disk | local", "SQLite | local", "Scheduler | cron", "api | Go", "ffmpeg | program on this machine",
                                       "orders | PostgreSQL", "worker | started by api"], "what the scene works out stands on the place: \(on)")
        XCTAssertEqual(on["Upstash"], ["Rate limits", "Sessions | Redis"])
        XCTAssertEqual(on["Docker Compose"], ["mail | Mailpit"])
        XCTAssertEqual(on["Customer's browser"], ["site | TypeScript"])
        XCTAssertEqual(flat["links"] as? [String], [
            "Deploy > api image | produces", "Scheduler > api | HTTPS", "api > SQLite | database", "api > Sessions | database", "api > orders | database",
            "api > worker | starts", "api image > Registry | published to", "api image > api | deployed to", "site > Stripe | HTTP", "site > api | HTTP",
            "worker > Files on disk | files", "worker > Rate limits | HTTP", "worker > ffmpeg"], "where a job runs is its place, not a link: \(flat)")
        let card = try XCTUnwrap(flat["card"] as? String)
        XCTAssertTrue(card.contains("Runs onGitHub Actions") && card.contains("Producesapi image") && card.contains("1. docker build"), card)
        XCTAssertEqual(flat["hidden"] as? Bool, true, "the Living form is hidden while the tab is shown")
    }

    func testTheSidePanelsAreDraggedFoldedAndKeptForTheProject() async throws {
        let stand = try await DevelopmentPageStand(files: [
            "Sources/Invoice.swift": "struct Invoice {\n    let tax: Tax\n    func total() -> Double { tax.rate() }\n}\n",
            "Other/Tax.swift": "struct Tax {\n    func rate() -> Double { 0.2 }\n}\n",
        ])
        defer { stand.close() }
        try await stand.show()
        stand.store.living.build(root: stand.root, scope: "")
        try await xrayWait(2000) { stand.store.living.payload != nil }
        let seen = try await stand.facts("""
            document.querySelector('[data-arch-view="living"]').click();
            await new Promise(r => setTimeout(r, 1500));
            window.setLivingMap(rootPath, JSON.parse(payload));
            const wait = () => new Promise(r => setTimeout(r, 250));
            await wait();
            const view = document.getElementById('arch-living');
            const shown = el => !!el && el.getClientRects().length > 0;
            const box = name => view.querySelector(name).getBoundingClientRect();
            const now = () => ({ card: Math.round(box('.living-io').width), details: shown(view.querySelector('.living-panel')) ? Math.round(box('.living-panel').width) : 0,
                picture: Math.round(box('.living-canvas').width), view: Math.round(view.getBoundingClientRect().width),
                open: Math.round((shown(view.querySelector('.living-panel')) ? box('.living-panel').left : box('.living-canvas').right) - box('.living-io').right),
                cardBody: shown(view.querySelector('.living-io > div')), grips: Array.from(view.querySelectorAll('.living-grip')).filter(shown).length });
            const drag = async (grip, by) => {
                const at = box(grip), x = at.left + at.width / 2, y = at.top + at.height / 2;
                const event = (type, dx) => new PointerEvent(type, { bubbles: true, button: 0, clientX: x + dx, clientY: y, pointerId: 1 });
                view.querySelector(grip).dispatchEvent(event('pointerdown', 0));
                window.dispatchEvent(event('pointermove', by / 2));
                window.dispatchEvent(event('pointermove', by));
                window.dispatchEvent(event('pointerup', by));
                await wait();
            };
            const steps = { start: now() };
            await drag('.living-grip-right', -90); steps.detailsWider = now();
            await drag('.living-grip-left', 70); steps.cardWider = now();
            await drag('.living-grip-right', -5000); steps.detailsWidest = now();
            await drag('.living-grip-right', 5000); steps.detailsNarrowest = now();
            view.querySelector('.living-fold').click(); await wait(); steps.detailsFolded = now();
            view.querySelector('.living-fold').click(); await wait(); steps.detailsBack = now();
            view.querySelector('.living-io-title').click(); await wait(); steps.cardFolded = now();
            // Another project has the usual sizes; this one gets its own back. The view reads them when its project
            // changes and draws itself again.
            const living = window.MVArchitecture.living;
            living.panels.load('/another/project'); living.fit(); await wait(); steps.another = now();
            living.panels.load(rootPath); living.fit(); await wait(); steps.again = now();
            view.querySelector('.living-io-title').click(); await wait(); steps.cardBack = now();
            return JSON.stringify(steps);
            """, ["payload": try XCTUnwrap(stand.store.living.payload), "rootPath": stand.store.rootPath ?? ""])
        func step(_ name: String, _ part: String) throws -> Int { try XCTUnwrap((seen[name] as? [String: Any])?[part] as? Int, "\(name).\(part): \(seen)") }
        XCTAssertEqual(try step("start", "card"), 280)
        XCTAssertEqual(try step("start", "details"), 380)
        XCTAssertEqual(try step("start", "grips"), 2, "each panel has its strip to drag: \(seen)")
        XCTAssertEqual(try step("detailsWider", "details"), 470, "dragging the strip to the left widens the details")
        XCTAssertEqual(try step("detailsWider", "open"), try step("start", "open") - 90, "over the picture, which keeps its size")
        for name in ["start", "detailsWider", "detailsWidest", "detailsFolded", "cardFolded"] {
            XCTAssertEqual(try step(name, "picture"), try step(name, "view"), "\(name): the picture has the whole view")
        }
        XCTAssertEqual(try step("cardWider", "card"), 350)
        XCTAssertEqual(try step("cardWider", "open"), try step("detailsWider", "open") - 70)
        XCTAssertGreaterThanOrEqual(try step("detailsWidest", "open"), 260, "some of the picture stays open between the panels: \(seen)")
        XCTAssertEqual(try step("detailsWidest", "card"), 350, "the other panel is not squeezed")
        XCTAssertEqual(try step("detailsNarrowest", "details"), 200, "a panel is never narrower than it can be read")
        XCTAssertEqual(try step("detailsFolded", "details"), 0, "the details fold away")
        XCTAssertGreaterThan(try step("detailsFolded", "open"), try step("detailsNarrowest", "open") + 200, "and uncover the picture")
        XCTAssertEqual(try step("detailsFolded", "grips"), 1)
        XCTAssertEqual(try step("detailsBack", "details"), 200, "they come back as wide as they were")
        XCTAssertEqual((seen["cardFolded"] as? [String: Any])?["cardBody"] as? Bool, false, "the card folds to its title: \(seen)")
        XCTAssertEqual(try step("cardFolded", "grips"), 1)
        XCTAssertEqual(try step("another", "details"), 380, "another project has the usual sizes: \(seen)")
        XCTAssertEqual((seen["another"] as? [String: Any])?["cardBody"] as? Bool, true)
        XCTAssertEqual(try step("again", "details"), 200, "this project gets its own back")
        XCTAssertEqual((seen["again"] as? [String: Any])?["cardBody"] as? Bool, false)
        XCTAssertEqual(try step("cardBack", "card"), 350, "the card opens at the width it was dragged to")
    }

    func testAQuestionRanksTheComponentsByHowMuchOfEachIsAboutIt() async throws {
        let stand = try await DevelopmentPageStand(files: [
            "app/limits.py": "class RiskLimits:\n    def check(self):\n        self.stop()\n    def stop(self):\n        pass\n",
            "app/screen.py": "class Screen:\n    def draw(self):\n        pass\n    def title(self):\n        return 'risk'\n    def close(self):\n        pass\n",
        ])
        defer { stand.close() }
        AIAssistantRunner.setTestRunner { request, _, _ in
            let answer: [String: Any] = request.label == "living-rating"
                ? ["components": [["component": 0, "relevance": 90, "why": "It holds the limits."]]]
                : ["terms": ["risk"], "explanation": "Limits and checks."]
            return try CLICompletion.Result(text: "", structured: answer, inputTokens: 1, outputTokens: 1, costUSD: nil)
        }
        defer { AIAssistantRunner.setTestRunner(nil) }
        try await stand.show()
        _ = try await stand.run("document.querySelector('[data-arch-view=\"living\"]').click(); await new Promise(r => setTimeout(r, 1500)); return 'ok';")
        stand.store.living.build(root: stand.root, scope: "")
        try await xrayWait(2000) { stand.store.living.payload != nil }
        let map = try XCTUnwrap(stand.store.living.payload)
        stand.store.living.search("where is risk handled", ask: true, root: stand.root, scope: "")
        try await xrayWait(2000) { stand.store.living.found?.contains("\"ratings\"") == true }
        let found = try XCTUnwrap(stand.store.living.found)

        let seen = try await stand.facts("""
            window.setLivingMap(rootPath, JSON.parse(map));
            await new Promise(r => setTimeout(r, 500));
            window.setLivingFound(rootPath, JSON.parse(found));
            await new Promise(r => setTimeout(r, 500));
            const view = document.getElementById('arch-living');
            const texts = selector => Array.from(view.querySelectorAll(selector)).map(n => n.textContent);
            const panel = view.querySelector('.living-panel').textContent;
            const ranked = texts('.living-ranked-head'), examples = texts('.living-example'), labels = texts('.living-organ b');
            view.querySelector('.living-ranked-head').click();
            await new Promise(r => setTimeout(r, 500));
            const inside = texts('.living-ranked-head'), path = view.querySelector('.living-crumbs').textContent;
            Array.from(view.querySelectorAll('.living-panel button')).find(b => b.textContent === 'Clear').click();
            window.setLivingFound(rootPath, JSON.parse(found));
            await new Promise(r => setTimeout(r, 300));
            return JSON.stringify({ panel, ranked, examples, labels, inside, path,
                                    after: texts('.living-ranked-head'), plain: texts('.living-organ b') });
            """, ["map": map, "found": found, "rootPath": stand.store.rootPath ?? ""])
        let ranked = try XCTUnwrap(seen["ranked"] as? [String])
        XCTAssertEqual(ranked.count, 1, "\(seen)")
        XCTAssertTrue(ranked[0].hasSuffix("AI 90%"), "the assistant's rating is shown: \(seen)")
        XCTAssertTrue((seen["panel"] as? String ?? "").contains("It holds the limits."), "\(seen)")
        XCTAssertTrue((seen["labels"] as? [String] ?? []).contains { $0.hasSuffix("· AI 90%") }, "and on the picture: \(seen)")
        XCTAssertEqual((seen["examples"] as? [String])?.first, "RiskLimits.check", "\(seen)")
        XCTAssertNotEqual(seen["inside"] as? [String], ranked, "a click goes inside, where the parts are ranked: \(seen)")
        XCTAssertEqual(seen["after"] as? [String], [], "a cleared search stays cleared: \(seen)")
        XCTAssertFalse((seen["plain"] as? [String] ?? []).contains { $0.contains("%") }, "\(seen)")
    }
}
