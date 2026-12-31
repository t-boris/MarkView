#!/bin/bash
# Architecture lint (FU-28, CLAUDE.md "Architecture & Refactoring Rules" 4): the structural rules of the repository, kept out of
# the feature tests. It reads the working tree, lists every violation and exits 1 when there is one. CI runs it in the pure job.
#
# Rules that must hold:
#   cockpit-tool-classes  every registered project/control/deployment/discussion tool is classified
#   window-shutdown-order  the window's owned components and tasks stop in their required order
#   workflow-test-paths  literal test paths named in GitHub workflows exist
#   no-loose-swift       no *.swift directly in MarkView/Models or MarkView/Views (every file lives in a domain folder)
#   no-vendor-markview   no reference to `vendor/js/markview-` in the app's Swift code and HTML (the scripts live in Editor/js)
#   target-membership    every MarkView/**/*.swift on disk is a file reference and a Sources build file of the Xcode target in
#                        MarkView.xcodeproj/project.pbxproj, and every Swift file the project references exists on disk
#   semantic-database-actor  MarkView/Models/Shared/SemanticDatabase.swift declares `actor SemanticDatabase` and no @MainActor, so
#                        none of its sqlite3 calls can run on the main thread (AR-37)
#   bridge-no-bypass     (AR-28) the editor page's scripts send through mvBridge.send only: no `messageHandlers` in
#                        Editor/js/*.js (except mv-kit.js, the one sender, and markview-ui-studio-*.js, a different host) or in
#                        EditorWindowPrefs.swift, and no string `case "..."` in Bridge/WebViewBridge.swift (handlers are registered)
#   no-private-escape    (AR-29) no private HTML escaping in Editor/js/*.js: every `&amp;` literal outside mv-kit.js (mvKit.escapeHtml and
#                        escapeAttr are the one implementation) needs an `mvkit-exempt:` note within three lines above it
#   js-interpolation     (AR-04) no `evaluateJavaScript(` or `callAsyncJavaScript(` in MarkView/ or Packages/ takes a script that is built by
#                        string interpolation `\(...)`, directly or through a variable or a helper function: a script that takes values
#                        is a `JS.call(function, args:)` (JSON-encoded arguments) or a constant literal with `arguments:`. A raw string
#                        (`#"..."#`) interpolates with `\#(`; it is not scanned and is for a script made of compile-time constants only
#   operation-text       no `AssistantOperation(rawValue:` in MarkView/: an assistant call is named by an entry of the list in
#                        Models/AI/AssistantOperation.swift, which declares its name, its screen and its type of work; an operation made
#                        from a text would be a call that declares nothing
#   webview-configuration (AR-27) no `WKWebViewConfiguration(...)` and no `WKWebView(...)` in MarkView/: every host makes its configuration
#                        with WebHost.makeConfiguration and its web view with WebHost.makeWebView (a subclass of WKWebView calls
#                        WebHost.markInspectable), so handlers are registered weakly and a Debug build is inspectable the same way
#   settings-literal     (AR-18) no setting is named by a string literal outside the registry: no `@AppStorage("...")`, `@WindowStorage("...")`
#                        or `AppStorage(wrappedValue: x, "...")`, and no direct UserDefaults call (`UserDefaults.standard.set`,
#                        `defaults.string(forKey:)` ...) in MarkView/ or in a package's Sources outside Settings.swift: a setting is a
#                        SettingsKey of `Setting` (Packages/MarkViewCore SettingsKeys.swift), read and written through `Settings`
#   settings-observer    (AR-18) no `didChangeNotification` outside Settings.swift: the notification fires on every write to the
#                        preferences (a divider drag, a window's own state); a view or a model that follows a setting uses
#                        SettingsObserver(keys) or SettingsObserver.changes(of:), which calls back only when one of its keys changed
#   tabs-direct          (AR-15) a view never reads the window's tabs (openTabs, activeTab, activeTabIndex, lastSaveError) through the
#                        manager, and the manager never forwards a part's objectWillChange (tabs, file tree, layout, Git) into its own:
#                        a view observes the part it shows, so typing redraws what shows the tabs and nothing else
#   (the ratchets below also include window-wiring, AR-17: closure hooks assigned after construction, references to the window's
#                        whole WorkspaceManager, and hooks a view writes into a model)
#   unchecked-sendable   (AR-43) every `@unchecked Sendable` and `nonisolated(unsafe)` in MarkView/ and Packages/ says what guards it, in a
#                        `// unchecked Sendable: <what guards it>` comment on the same or the previous line; a type that can be
#                        checked says `Sendable` and a value behind a lock is an OSAllocatedUnfairLock, so the escape hatch stays rare
#   studio-part-tasks    (AR-16) a part of a UI Studio session (a file under MarkView/Models/UIStudio with `unowned let session: StudioSession`,
#                        or with an extension of such a class)
#                        starts no `Task { }`, `Timer`, `.asyncAfter` or `DispatchQueue.main` of its own, and says why its `unowned` is safe:
#                        the task it starts holds the part but not the session, and a read of `session` after an `await` traps once the
#                        session is released, so a part starts every task with `session.startPartTask { session in ... }` (the task holds the
#                        session until it ends and `close()` cancels it). A site that needs none says `// task: <why>` on the same or the
#                        previous line; each `unowned let session` has a `/// Unowned: ...` line above it
# Ratchets: a count that may fall and never rise. Today's sites are listed per file in an allow-list; a new site or a higher
# count fails, and so does a lower count that the list does not yet say (run `--tighten`), so that the allowance never has slack.
#   process              Process() outside Packages/MarkViewCore Subprocess.swift     tools/lint/process-allowlist.txt
#   clicompletion        CLICompletion.run outside Models/AI/AIOperation.swift          tools/lint/clicompletion-allowlist.txt
#   workspace-manager    `@EnvironmentObject ... WorkspaceManager` declarations         tools/lint/workspace-manager-views.txt
#   assistant-switch     a literal `.claude` / `.codex` / `.cline` / `.copilot` / `.antigravity` outside Models/AI/Providers
#                        (a `case`, a comparison, a default: the assistants are named only by their providers)  tools/lint/assistant-switch-allowlist.txt
#   atomic-write         `.write(to:` / `.write(toFile:` outside AtomicFile (CoreFiles.swift)  tools/lint/atomic-write-allowlist.txt
#   project-paths        a string literal that starts with `.dde` or `.markview-` outside ProjectPaths (CoreFiles.swift)
#                        tools/lint/project-paths-allowlist.txt
#   app-log              `NSLog(` and `Logger(subsystem:` outside AppLog (Packages/MarkViewCore AppLog.swift)  tools/lint/app-log-allowlist.txt
#   silent-decode        (AR-36) a line with `try?` and `decode(` (not StoredJSON.decode, JSONLinesFile.decode or PreferenceRecord.decode, which
#                        log what they cannot read): a decode whose failure reads as "nothing". Data the app stored itself is read
#                        through SchemaVersionedStore, PlainJSONFile, PreferenceRecord, StoredJSON or JSONLinesFile (a failure is logged, a file is
#                        copied before it is replaced), so what stays is a tolerant parse of what other programs send (an assistant's answer,
#                        a process's output, a page's message) and the union idiom of a decoder; each entry says which, after `#`
#                        tools/lint/silent-decode-allowlist.txt
#   unowned-task         (AR-19) a `Task { }`, `Task.detached`, `Timer`, or `.asyncAfter` that is not stored (TaskBag or a task property), not
#                        awaited in place and not justified by a `// task: <why it needs no owner>` comment: work that nothing cancels
#                        when its window, folder or tool tab closes. Classified by tools/lint/task-ownership.sh  tools/lint/unowned-task-allowlist.txt
#   domain-cycles        (AR-20, AR-21) a back-edge between domain folders of Models (or of Views): a domain naming a type of a higher layer
#                        (Appearance < Shared < AI < feature domains < Workspace; Workspace is named by no feature domain), or one side of two
#                        feature domains that name each other. The count is the number of types the back-edge names
#                        (tools/lint/domain-dependencies.py measures it; `--why A B` lists them).
#                        `<count> Models/<from> -> Models/<to>  # why it stays` in tools/lint/domain-cycles-allowlist.txt; a new back-edge
#                        is a new entry the lint refuses until a person writes it down with its reason
#   window-wiring        (AR-17) three lists: closure `var` hooks of Models classes and protocols (window-wiring-hooks.txt), Models that hold
#                        the whole WorkspaceManager or a back-reference set after construction (window-wiring-backrefs.txt), and hooks that a
#                        view writes into the window's models (window-wiring-views.txt)
# A migration that reaches zero ends with an empty list (no lines), which means none allowed.
#
# Usage: tools/lint/architecture-lint.sh [--root <repo>] [--tighten]
#   --root     lint another tree (the self-test uses a fixture); default: this repository
#   --tighten  rewrite the allow-lists to today's counts; refuses when any count rose or a new site exists
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TIGHTEN=0
while [ $# -gt 0 ]; do
    case "$1" in
        --root) ROOT="$(cd "${2:?--root requires a folder}" && pwd)"; shift 2 ;;
        --tighten) TIGHTEN=1; shift ;;
        *) echo "usage: $0 [--root <repo>] [--tighten]" >&2; exit 2 ;;
    esac
done

# The rules are implemented in the architecture/ folder beside this script (-B: leave no __pycache__ in the repository).
LINT_DIR="$(cd "$(dirname "$0")" && pwd)"
exec python3 -B "$LINT_DIR/architecture" "$ROOT" "$TIGHTEN" "$LINT_DIR"
