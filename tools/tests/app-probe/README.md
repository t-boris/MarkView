# App probe: look at the real app without showing it

Compiles and injects `mvprobe.m` into a **copy** of the Debug build, so a check can use the real windows, the real
`ContentView` and the real routing (tiles, sheets, panels) without a window on the screen and without touching the
running app or its data.

## Set up

```bash
xcodebuild -project MarkView.xcodeproj -scheme MarkView -configuration Debug \
  -derivedDataPath /tmp/MarkViewDerivedData CODE_SIGNING_ALLOWED=NO build
mkdir -p /tmp/markview-probe && cp -R /tmp/MarkViewDerivedData/Build/Products/Debug/MarkView.app /tmp/markview-probe/MarkViewProbe.app
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.markview.MarkViewProbe" /tmp/markview-probe/MarkViewProbe.app/Contents/Info.plist
```

The own bundle id keeps the probe's preferences apart from the installed app's. The preferences file
`~/Library/Preferences/com.markview.MarkViewProbe.plist` is the only thing left outside `$PROBE_WORK`; delete it when done
(`defaults delete com.markview.MarkViewProbe`: the preferences daemon keeps a copy of a file removed by hand). The windows AppKit
restores are kept in the user's temporary folder; `run.sh` removes them before and after each run, so a run never reopens the
project windows of the one before.

## Script

One step per line, run on the main queue (`#` starts a comment). Output goes to `$PROBE_WORK/out-<name>/` (`log.txt`, PNGs).
Use an absolute scratch path for `PROBE_WORK` and a single name containing only letters, numbers, `.`, `_` or `-`.

| Step | Does |
|---|---|
| `wait <s>` | pause |
| `pick <n>` | work on the n-th visible window (default: the largest) |
| `picktitle <part>` | work on the visible window whose title contains this text (useful with several project windows) |
| `key` | make the picked window the key window (needed before `openurl`: the app opens a folder in the key window) |
| `openurl <path>` | calls the delegate's `application(_:open:)`, as Finder does |
| `size <w> <h>` | content size of the window |
| `snap <name>` | PNG of the window's content view (model layers: an animated backdrop shows its first frame) |
| `frame <name>` | PNG of the backdrop's presentation layer (what the render server shows now) |
| `motion begin` / `motion end` | how many backdrop layers moved between the two, and the backdrop's hit test |
| `ax` | accessibility tree: every button with its frame in window coordinates (top-left origin), whether it is enabled and its value (a toolbar toggle that is on says `current`) |
| `menu` | the application's main menu: one line per item with its path, key equivalent and whether it is enabled (the View menu shows what the registry generated). The probe's app never has the keyboard, so an item that acts on "the window in front" (View > Layout, X-Ray) is listed as disabled; `menuchoose` drives the same choices from the toolbar |
| `menuchoose <item>` | chooses an item of a toolbar `Menu` of the picked window, or of one of its submenus, without opening it (`menuchoose Review`); the menu's delegate fills the menu, the item's action runs, no pop-up is shown. Do not `click` a menu button: its tracking loop shows a menu on the screen and blocks the probe |
| `move x y` / `click x y` | real mouse events through `sendEvent:` |
| `clicklabel <label>` | clicks the first element whose accessibility label or title is `<label>` (independent of the layout) |
| `clickcontains <text>` | the same, for the first element whose accessibility label or title contains `<text>` (a list row whose label is its texts put together) |
| `drag x1 y1 x2 y2` | mouse down, five drags, mouse up (content coordinates, top-left origin) |
| `scroll x y dy` | scrolls the scroll view under the point by `dy` points (down when positive), so an element below the window's height can be looked at and clicked |
| `type <text>` | inserts the text into the picked window's text field that has the focus, as typing would (click the field first with `clicklabel`; the probe's app never has the keyboard) |
| `cmdkey <char>` | presses ⌘<char> in the picked window (menu and `.keyboardShortcut` equivalents) |
| `sheet on` / `sheet off` | with `on`, the steps that follow (`snap`, `ax`, `clicklabel`, `click`) act on the sheet attached to the window they would act on, so a SwiftUI `.sheet` can be looked at and dismissed with its own button; `off` returns to the window |
| `windows` | every window: class, title, visibility, sheets, modal window |
| `close` | closes the picked window as its close button does (`performClose:`, so the window's own close checks run), then posts one empty event: the probe's app gets no events of its own, and the last one, which names the window, would otherwise keep it alive as `NSApp.currentEvent` |
| `fds <text>` | how many of the app's open file descriptors have a path containing `<text>` (a project folder a closed window still watches) |
| `quit` | exit |

A step with too few arguments (a bare `wait`, `snap`, `click 5`) is a script error: the probe logs `script error at step N` and exits with status 2.
It never throws inside the app, because a crashed probe shows the system crash dialog on the screen of whoever runs it.

## Safety

Every `NSWindow` is created with alpha 0 and `ignoresMouseEvents`, the activation policy is accessory, `HOME` is empty,
`MARKVIEW_SOCKET_DIR` is its own, and a watchdog exits after 90 s. Child processes of the app (indexer, MCP servers) and the applications it launches (the QA native player's application) are not probed.
Do not click a tile that opens a system panel (Open File, Open Folder): a panel is a window the probe cannot promise to hide.
Keychain items are shared with the installed app; avoid features that read them (browser passwords, database connections).
