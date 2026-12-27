# MarkView as a website with agents on the person's computer: research (2026-12-27)

Status: research only. Nothing here is decided or built. Asked by Boris on 2026-12-27, with two follow-ups:
"maybe WebAssembly?" and "it can be installed as a web app".

## Question

Can MarkView be offered as a website with all of its functionality, while the agents (Claude Code, Codex and
the others) keep running on the person's own computer?

## Verdict

1. A program on the computer is required in every variant. No browser, installed web app or WebAssembly module
   can start a process, open a PTY or read a project folder freely. The question is therefore never "site
   instead of an install" but "what is the installed part, and where does the interface live".
2. A hosted page cannot reliably talk to that program through `localhost`. Safari blocks it; Chrome, Edge and
   Firefox show a permission prompt.
3. Two shapes work in every browser: the local program serves the interface itself (same computer), or the local
   program dials out to a relay and the site talks to the relay (any device). The industry settled on the second
   for remote use in 2026, and MarkView already has an end-to-end encrypted relay.
4. The cost is the interface, not the transport: 57k lines of SwiftUI have no path into a browser and would be
   rewritten in web technology. WebAssembly does not change this.

## What the code says (counted on main at 8.7.0)

| Part | Size | Browser-ready |
| --- | --- | --- |
| First-party JavaScript pages (editor, terminal, X-Ray and Living, discussions, book) | 30,651 lines, 116 files | Yes: already web, already behind a typed message contract (`bridge-contract.json`, 3 channels; the app calls 32 page functions) |
| SwiftUI views (`MarkView/Views`) | 56,891 lines | No. Largest: Workspace 9.8k, Lifecycle 9.1k, Cockpit 5.8k, QA 5.3k, Audit 4.9k, Appearance 3.5k, Git 3.4k, UI Studio 2.7k, Deployments 2.4k |
| Models (`MarkView/Models`) | 170,433 lines, 983 files | Stay on the computer. 51 files import AppKit, 31 WebKit, 11 SwiftUI |
| `MarkViewCore` package | 27,468 lines, 182 files | Pure logic for the most part: 4 files import a UI framework, 5 start processes, 8 use Dispatch, 7 CryptoKit, 4 SQLite |

Assets that already point this way:

- `tools/remote-relay` and `Models/Remote`: a relay that joins the outgoing HTTPS connections of two MarkView
  instances, stores bounded encrypted mailboxes and never receives the key. Terminals and tool calls already
  travel through it. It polls HTTPS mailboxes; interactive latency for a full interface is not measured.
- `AgentToolServer` (`--mcp-control` and the others): 76 tools that open windows, start agents and drive
  features over a private socket with a per-instance token. It is the beginning of an engine API.
- The state the interface observes is explicit: 87 `ObservableObject` classes with 581 `@Published` properties in
  `Models`. A web interface needs every one it shows carried over a protocol; today SwiftUI reads them in-process.

What cannot leave the Mac process whatever the interface is: the embedded browser with the person's sign-ins
(`WKWebView`; a page cannot embed arbitrary sites with their cookies), PDF export, dictation, the camera
permission flow. A web interface would show their results, not host them.

## What browsers allow

- **Safari** blocks `fetch`, XHR and WebSocket from an https page to `http://localhost` / `127.0.0.1` as mixed
  content (read from WebKit `main`, not tested on a device; WebKit bug 171934 is open since 2017, last user
  reports of `ws://127.0.0.1` failing in 2026-03).
- **Chrome 142+, Edge 143+, Firefox 151+** allow it behind a per-origin Local Network Access prompt; Chrome added
  WebSockets in 147.
- Workarounds are poor: a public name resolving to 127.0.0.1 with a certificate whose key ships in the app is
  treated as key compromise and revoked (Let's Encrypt; Cisco, GitHub and Dropbox cases in 2017); a per-install
  local CA needs elevated rights and leaves a key that can sign for any site; a browser extension with native
  messaging means one store install per browser.
- A page served **by the local program itself** from `http://localhost` has none of these problems: same origin,
  no mixed content, no prompt.
- An **outbound relay** has none of them either: the browser never touches localhost.

## Installed web app

- Installing works: Chromium needs a manifest; Safari on macOS 14+ offers "Add to Dock" for any site, with push
  and Dock badges; iOS installs from the Share menu; Firefox has no install on macOS.
- Installing changes nothing about reaching the machine: same Local Network Access and mixed-content rules;
  `showDirectoryPicker` stays Chromium-only.
- Isolated Web Apps with Direct Sockets are limited to enterprise-managed ChromeOS and partners.
- What it does give: an own window and Dock icon, notifications, and an interface that updates by reloading the
  page.

## WebAssembly

- Swift on WebAssembly is official since Swift 6.2. It needs a swift.org toolchain (Xcode's has no Wasm
  platform). Unavailable there: `Process`, `FoundationNetworking`, `RunLoop`, Dispatch (so `concurrentPerform`,
  which the Living map uses). `Int` is 32-bit. Threads are on `main` snapshots only. swift-crypto failed to build
  for Wasm in 2026-07 (current state not confirmed). SQLite compiles from the amalgamation.
- It cannot start agents, git or terminals, and outside Chromium it cannot open a project folder, so the local
  program is still required. Once that program exists, it runs the index, parsing and git natively: Wasm becomes
  an option, not the enabler. A 1.3 GB source index does not belong in a browser tab.
- SwiftUI does not come along: Tokamak was archived in 2026-01, SwiftCrossUI and Skip have no web target.
  Goodnotes shares 1.47M lines of Swift logic through Wasm, ships about 12 MB compressed, and rewrote I/O and
  interface in TypeScript; read-only took about 6 months and first editing 9 more.
- WASI outside the browser has no process or PTY interface, so it is not a portability layer for the engine.
  Native Swift builds are: Linux is straightforward, Windows needs ConPTY and Job Objects written by hand.
- Where Wasm could fit later: a read-only viewer with no install. The Living, X-Ray and Book pages already draw
  from JSON payloads, so a published snapshot needs no Wasm at all.

## How others do it

| Product | Shape | Pairing | Relay can read traffic |
| --- | --- | --- | --- |
| Claude Code Remote Control | Local session polls out; claude.ai and mobile connect through the vendor | Account, session URL or QR | No end-to-end claim |
| Codex remote connections | Desktop host to a vendor relay to phone or another desktop | QR, same account | Not stated |
| Cursor "My Machines" | Worker dials out; agent loop in the vendor cloud, tools local | Login or API key | Yes |
| VS Code tunnels + vscode.dev | `code tunnel` dials out to a Microsoft relay | Same GitHub or Microsoft account | No for editor traffic (SSH inside) |
| Happy (third party) | CLI to relay to app | QR with a one-time key | No: encrypted blobs, self-hostable |
| Jupyter, code-server, opencode, OpenHands | Local program serves its own page on localhost | Token or password | No relay |
| Plex, Home Assistant | Local server, direct first, vendor relay as fallback | Account | No |

Recurring: outbound-only connections; identity is an account plus a QR or pairing code; the host must be awake;
a relay is a standing cost (Vibe Kanban closed its hosted relay); enterprises block or gate tunnels into
developer machines. For one interface on desktop and web, VS Code and opencode run the same web interface
against a local server, with the desktop app as a shell around it.

## Security

A local server that a web page may command to run processes is the pattern behind a run of 2024-2026
vulnerabilities: MCP Inspector (CVE-2025-49596), Claude Code IDE extensions (CVE-2025-52882), Vite
(CVE-2025-24010), OpenCode (CVE-2026-22812, unauthenticated `/pty`), marimo (CVE-2026-39987, exploited in the
wild), jupyter-server-proxy (CVE-2024-28179), and the "0.0.0.0 day" class.

Required of any MarkView listener: bind loopback only; allow-list the Host header; exact Origin match on every
HTTP and WebSocket request; no wildcard CORS; a random per-install secret from explicit pairing, never from a URL
parameter; authentication on every endpoint including terminals; rate-limited attempts; confirmation on the
computer before a new browser attaches.

With a hosted site and a relay, the site's JavaScript holds the session key. End-to-end encryption protects
against a compromised relay, not against a compromised site: whoever can change the served page can run commands
on every paired computer. That is a standing responsibility the Mac app does not carry today.

## Options

| | A. Local server, interface in the browser | B. Hosted site + relay | C. Hosted site to localhost | D. WebAssembly engine |
| --- | --- | --- | --- | --- |
| Works in Safari | Yes | Yes | No | Yes, without agents |
| From a phone or another computer | No | Yes | No | No |
| Account and hosting | None | Both | Site only | Site only |
| Agents run | Yes | Yes | Yes | No |
| New attack surface | Loopback listener | Site, relay, pairing | Loopback listener open to a public origin | None |
| Verdict | Base for everything | The remote answer | Rejected | Not needed |

## Recommended path, if this is pursued

1. **Engine with a local page.** MarkView gains a loopback server that serves the pages it already has (editor,
   terminal, X-Ray and Living, discussions, book) to a browser on the same computer, under the checklist above.
   Nothing is thrown away, and every later step builds on it.
2. **One interface.** Move the SwiftUI screens to web pages, screen by screen, and let the Mac app show the same
   pages. This is the large cost (57k lines) and a product decision: it ends SwiftUI as the interface.
3. **Remote.** Put the same pages on a site and connect them through the existing encrypted relay with QR
   pairing. This is where a phone or a second computer starts to work.

WebAssembly is not on this path.

## Direction from Boris (2026-12-27) and what it implies

Boris: the main goal is working from a phone or a second computer; Windows and Linux users matter too; the local
program should be small, "a router between the locally running codex/claude" and the site.

A small router is feasible. MarkView already contains one: the work-computer side of the Remote feature is seven
tools (`workspace_info`, `list_directory`, `read_file`, `write_file`, `edit_file`, `exec_command`, `write_stdin`)
over the encrypted relay, in 864 lines (`RemoteWorkspace`, `RemoteCommand`, `RemoteProtocol`, `RemoteChannel`,
`RemoteFraming`). A router adds agent terminal sessions, pairing and self-update to that.

The router stays small only if it knows nothing about MarkView's features. That moves the question to where
MarkView's own logic runs, and the code was not written to move: 297 of 983 model files read or write the disk
directly, 108 call the assistant, 25 start processes, and 86 stores are built on Combine (not available on Linux).
Whatever leaves the computer is rewritten, not re-hosted.

| Where the logic runs | Small local program | Runs go on with the phone closed | Windows and Linux | Vendor sees code | Cost |
| --- | --- | --- | --- | --- | --- |
| In the page | Yes | No | Yes | No | Rewrite of each screen's logic in web code |
| In a cloud service | Yes | Yes | Yes | Yes | The same rewrite, plus servers, accounts and custody of people's code |
| On the computer (today's app) | No | Yes | No, until ported | No | Port of the engine |

Three kinds of work fall out differently:

- **Interactive** (talking to agents, terminals, documents, diffs, features and tasks, answering a run's
  question): the page can hold the logic, the router is enough. This is what a phone needs.
- **Unattended** (Cockpit autopilot, QA runs, the tools agents call while nobody watches): something must stay
  awake next to the agents. With a thin router that is either a cloud service or a second local component.
- **Heavy and local** (X-Ray index, audit over thousands of files; the embedded browser, PDF, dictation): needs
  the files or the Mac. It stays with the Mac app, or becomes an optional local module later.

Proposed order:

1. **The protocol first, with the Mac app as its first host.** The page talks through the relay to the running
   MarkView, which already has terminals, files and commands. Phone and second-computer access for Mac users
   comes from this step alone, and the protocol is shaped by a real interface.
2. **The standalone router** for Windows, Linux and Macs without the app: the same protocol in a small
   single-file program. Interactive work only.
3. **Unattended runs** for router-only computers: decide then between a local runner and a cloud service.

Open for step 2: the router's language. Swift on Windows has no ready PTY (ConPTY) or process-group support;
Go and Rust have both and produce one small static file, but add a language to the repository.

## Variant from Boris: a service with the logic and MCP (2026-12-27)

Boris: "what if we make a service with the logic + MCP, and it talks to the site and to the local app".

Shape: the site is the interface; the service holds MarkView's logic and exposes it as a remote MCP server; the
agents on the computer connect to that MCP endpoint themselves; the router keeps only sessions, files and commands.

Checked on this machine: Claude Code 2.1.352 (`claude mcp add --transport http`, OAuth client id and secret,
headers) and Codex 0.180.0 (`codex mcp add --url`, bearer token or OAuth) both take a remote HTTP MCP server. The
other assistants were not checked.

What it solves that the page-logic variant does not: unattended work. The service is awake while the phone is
closed, agents report to it through MCP, and it tells the router what to start next. The logic is written once
for the site, the agents and every platform. The boundary already exists in the app: the tools given to agents
today (flow, cockpit, project records, discussions, deployments; `Models/AgentTools`) are that MCP surface.

What it costs:

- The service reads what its logic handles: requirements, plans, discussions, the terminal output it supervises.
  End-to-end encryption no longer covers that part.
- When the service is down, every person's tools and runs stop. The Mac app today needs no network.
- A rewrite with the Swift models as the reference: Lifecycle 19.7k, Cockpit 15.7k, AgentTools 4.9k lines. Until the
  Mac app uses the service too, there are two implementations.
- Accounts, OAuth for MCP, isolation between people's projects.
- X-Ray, audit, the embedded browser, PDF and dictation do not move: they need the files or the Mac.

Conditions proposed with it:

1. The project stays the source of truth. Feature records and run records remain files in the repository; the
   service works on them through the router and keeps a snapshot to show when the computer is off.
2. The service holds no model credentials. An assistant call of the logic goes through the router to the person's
   own CLI, as the app does today.
3. The router enforces its own limits (paired folders only, confirmation on the computer for a new device), so
   the service is not the only guard.
4. The service can be run by the person on their own machine. That keeps a private option and lets the Mac app
   use the same logic later.

## Decisions that are Boris's

- The goal. Use from a phone or second computer leads to step 3. Windows and Linux users need the engine ported,
  which a site does not solve. "No install" is not achievable while agents run locally. Updates without
  reinstalling follow from step 1 for interface-only changes.
- Whether SwiftUI may be replaced as the interface (step 2).
- Whether to run a public site and relay, with the cost and the security responsibility that come with them.

## Not confirmed

- Safari's behaviour was read from source and bug reports, not tested on a device.
- Whether Firefox's Local Network Access covers WebSockets; whether Chrome gates WebRTC yet.
- Whether Safari "Add to Dock" accepts a `http://localhost` page.
- Latency of the existing mailbox relay under a full interface.
- Current swift-crypto status on Wasm; JSON, Regex and locale behaviour of Foundation there.
- No effort estimate was made for step 2 beyond the line counts.

## Sources

- Local Network Access: https://developer.chrome.com/blog/local-network-access ·
  https://developer.chrome.com/release-notes/147 ·
  https://learn.microsoft.com/en-us/deployedge/ms-edge-local-network-access ·
  https://www.firefox.com/en-US/firefox/151.0/releasenotes/
- Safari mixed content: https://bugs.webkit.org/show_bug.cgi?id=171934 ·
  https://bugs.webkit.org/show_bug.cgi?id=279249 ·
  https://caniuse.com/mdn-http_mixed-content_allow_localhost_url
- Certificates for localhost: https://letsencrypt.org/docs/certificates-for-localhost/ ·
  https://words.filippo.io/how-plex-is-doing-https-for-all-its-users/
- Installed web apps: https://developer.mozilla.org/en-US/docs/Web/Progressive_web_apps/Guides/Making_PWAs_installable ·
  https://support.apple.com/en-us/104996 · https://developer.chrome.com/docs/iwa/introduction ·
  https://caniuse.com/mdn-api_window_showdirectorypicker
- Swift on WebAssembly: https://swift.org/blog/swift-6.2-released/ ·
  https://swift.org/documentation/articles/wasm-getting-started.html ·
  https://swift.org/blog/bringing-goodnotes-to-web-with-swift/ · https://web.dev/case-studies/goodnotes ·
  http://book.swiftwasm.org/getting-started/porting.html · https://github.com/TokamakUI/Tokamak ·
  https://github.com/WebAssembly/WASI/blob/main/docs/Proposals.md
- Browser sandbox: https://webcontainers.io/guides/troubleshooting ·
  https://developer.mozilla.org/en-US/docs/Web/API/Storage_API/Storage_quotas_and_eviction_criteria ·
  https://sqlite.org/wasm/doc/trunk/persistence.md · https://code.visualstudio.com/docs/setup/vscode-web
- Prior art: https://code.claude.com/docs/en/remote-control ·
  https://openai.com/index/work-with-codex-from-anywhere/ · https://code.visualstudio.com/docs/remote/tunnels ·
  https://happy.engineering/docs/how-it-works/ · https://opencode.ai/docs/server/ ·
  https://jupyter-server.readthedocs.io/en/latest/operators/security.html ·
  https://coder.com/docs/code-server/guide ·
  https://support.plex.tv/articles/216766168-accessing-a-server-through-relay/
- Vulnerabilities: https://github.com/advisories/GHSA-7f8r-222p-6f5g ·
  https://github.com/advisories/GHSA-9f65-56v6-gxw7 · https://github.com/advisories/GHSA-vg6x-rcgg-rjx6 ·
  https://github.com/advisories/GHSA-vxw4-wv6m-9hhh · https://nvd.nist.gov/vuln/detail/CVE-2026-39987 ·
  https://www.oligo.security/blog/0-0-0-0-day-exploiting-localhost-apis-from-the-browser
