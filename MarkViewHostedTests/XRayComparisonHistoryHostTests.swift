import AppKit
import Foundation
import MarkViewCore
import WebKit
import XCTest
@testable import MarkView


extension XRayContentHostTests {
    /// The date picker (REQ-001). Returns what the picker showed when it opened.
    @MainActor func checkDatePicker(_ page: ComparisonPage) -> [String: Any] {
        let bridge = page.bridge
        bridge.messages.removeAll()
        let text = page.js("""
        window.showArchitecture(window.make());
        await window.settle(5);
        const day = document.getElementById('arch-history-day');
        const hidden0 = document.getElementById('arch-history').hidden;
        document.getElementById('arch-pr-date').click();
        await window.waitFor(() => !document.getElementById('arch-history').hidden, 3000);
        const pad = n => String(n).padStart(2, '0'); const now = new Date();
        const today = now.getFullYear() + '-' + pad(now.getMonth() + 1) + '-' + pad(now.getDate());
        return JSON.stringify({ hidden0, open: !document.getElementById('arch-history').hidden, value: day.value, today, max: day.max,
            note: document.getElementById('arch-history-list').innerText });
        """)
        var picker = (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
        expectDetailed(picker["hidden0"] as? Bool == true && picker["open"] as? Bool == true, "the date picker opens from the toolbar", text)
        expectDetailed(picker["value"] as? String == picker["today"] as? String && picker["max"] as? String == picker["today"] as? String, "it starts on today and offers no later day", text)
        expectDetailed(bridge.sent("historyCommits").contains { $0["day"] as? String == picker["today"] as? String }, "opening it asks for the commits of that day", "\(bridge.messages)")
        expectDetailed((picker["note"] as? String ?? "").contains("Reading the history"), "until the answer comes it says it is reading", text)
        return picker
    }

    @MainActor func historyText(_ page: ComparisonPage, _ history: String) -> String {
        page.js("""
        const p = window.make({ history: \(history) });
        window.showArchitecture(p);
        await window.afterRender();
        return document.getElementById('arch-history-list').innerText;
        """)
    }

    @MainActor func checkHistoryStates(_ page: ComparisonPage, today: String) {
        let empty = historyText(page, "{ day: '\(today)', state: 'ready', commits: [] }")
        expectDetailed(empty.contains("No commits were made on this day."), "a day without commits says so (REQ-001)", empty)
        expectDetailed(historyText(page, "{ day: '\(today)', state: 'unavailable', commits: [] }").contains("could not be read"), "an unreadable history says so")
        expectDetailed(historyText(page, "{ day: '1999-01-01', state: 'ready', commits: [] }").contains("Reading the history"), "an answer for another day than the chosen one is not shown")
    }

    @MainActor func checkPickingCommit(_ page: ComparisonPage, today: String) {
        let bridge = page.bridge
        let listed = historyText(page, """
        { day: '\(today)', state: 'ready', commits: [
          { sha: '\(String(repeating: "b", count: 40))', short: 'bbbbbbbb', subject: 'Add the engine', author: 'Ada', time: \(Date().timeIntervalSince1970 - 3600) },
          { sha: '\(String(repeating: "c", count: 40))', short: 'cccccccc', subject: 'Fix the panel', author: 'Grace', time: \(Date().timeIntervalSince1970 - 7200) }] }
        """)
        expectDetailed(listed.contains("Add the engine") && listed.contains("bbbbbbbb") && listed.contains("Ada") && listed.contains("Fix the panel"),
              "the commits of the day are listed with their name, subject and author", listed)
        bridge.messages.removeAll()
        let text = page.js("""
        document.querySelectorAll('.arch-history-row')[1].click();
        await window.waitFor(() => document.getElementById('arch-history').hidden, 3000);
        return String(document.getElementById('arch-history').hidden) + '|' + document.querySelectorAll('.arch-history-row').length;
        """)
        expectDetailed(bridge.sent("compareWithCommit").map { $0["sha"] as? String } == [String(repeating: "c", count: 40)], "choosing a commit asks to compare with exactly that commit", "\(bridge.messages)")
        expectDetailed(text.hasPrefix("true|"), "the picker closes once a commit is chosen", text)
    }

    @MainActor func checkChangingDateAndEscape(_ page: ComparisonPage) {
        let bridge = page.bridge
        bridge.messages.removeAll()
        _ = page.js("""
        document.getElementById('arch-pr-date').click();
        const day = document.getElementById('arch-history-day');
        day.value = '2026-11-05'; day.dispatchEvent(new Event('change'));
        await window.afterRender();
        return 'ok';
        """)
        expectDetailed(bridge.sent("historyCommits").last?["day"] as? String == "2026-11-05", "changing the date asks for the commits of the new day", "\(bridge.messages)")
        let text = page.js("""
        document.getElementById('arch-history').dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
        await window.waitFor(() => document.getElementById('arch-history').hidden, 3000);
        return String(document.getElementById('arch-history').hidden);
        """)
        expectDetailed(text == "true", "Escape closes the picker", text)
    }

    /// The project X-Ray is unchanged
    @MainActor func checkProjectViewUnchanged(_ page: ComparisonPage) {
        let text = page.js("""
        window.showArchitecture(window.make({ project: true, noChange: true }));
        await window.settle(2);
        return JSON.stringify({ map: document.getElementById('arch-pr-map').hidden, date: document.getElementById('arch-pr-date').hidden,
            history: document.getElementById('arch-history').hidden, views: document.querySelector('[data-arch-view]').parentElement.hidden,
            ai: !!document.querySelector('#arch-overlay optgroup[data-ai]') });
        """)
        let project = (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
        expectDetailed(project["map"] as? Bool == true && project["date"] as? Bool == false && project["history"] as? Bool == true,
              "the project X-Ray has no map switch, and has the date button with its picker closed (BUG-110)", text)
        expectDetailed(project["views"] as? Bool == false && project["ai"] as? Bool == true, "the project X-Ray keeps its view tabs and AI filters", text)
    }

    /// The date comparison from the project X-Ray (BUG-110): no pull request, no PR view first
    @MainActor func checkDateComparisonFromProject(_ page: ComparisonPage) {
        let bridge = page.bridge
        bridge.messages.removeAll()
        let text = page.js("""
        window.showArchitecture(window.make({ project: true, noChange: true }));
        await window.settle(2);
        document.getElementById('arch-pr-date').click();
        await window.waitFor(() => !document.getElementById('arch-history').hidden, 3000);
        const opened = !document.getElementById('arch-history').hidden;
        window.showArchitecture(window.make({ project: true, noChange: true, history: { day: document.getElementById('arch-history-day').value, state: 'ready',
            commits: [{ sha: 'd'.repeat(40), short: 'dddddddd', subject: 'Earlier work', author: 'Tester', time: 1790000000 }] } }));
        await window.waitFor(() => document.querySelectorAll('.arch-history-row').length > 0, 3000);
        const rows = document.querySelectorAll('.arch-history-row').length;
        if (rows) document.querySelector('.arch-history-row').click();
        await window.waitFor(() => document.getElementById('arch-history').hidden, 3000);
        return JSON.stringify({ opened, rows, closed: document.getElementById('arch-history').hidden });
        """)
        let projectDate = (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
        expectDetailed(projectDate["opened"] as? Bool == true && projectDate["rows"] as? Int == 1 && projectDate["closed"] as? Bool == true,
              "the project X-Ray opens the date picker, lists the day's commits and closes it on a pick", text)
        expectDetailed(bridge.sent("historyCommits").count >= 1, "the project X-Ray asks for the commits of the chosen day", "\(bridge.messages)")
        expectDetailed(bridge.sent("compareWithCommit").map { $0["sha"] as? String } == [String(repeating: "d", count: 40)],
              "a commit picked in the project X-Ray asks to compare with exactly that commit", "\(bridge.messages)")
    }

    @MainActor func checkFolderHasNoDateComparison(_ page: ComparisonPage) {
        let text = page.js("""
        window.showArchitecture(window.make({ project: true, folder: true, noChange: true }));
        await window.settle(2);
        return String(document.getElementById('arch-pr-date').hidden);
        """)
        expectDetailed(text == "true", "a folder X-Ray has no date comparison (it has no comparison view to open)", text)
    }
}
