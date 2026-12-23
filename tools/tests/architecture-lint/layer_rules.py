"""The layering of the domain folders, the Cockpit tool classifications and the allow-list files themselves."""
import subprocess

from harness import app_swift, check, fresh, lint, project, run, write


def domain_files(root, models=None, views=None):
    """Write the given {domain: swift text} to MarkView/Models/<domain>/Files.swift (and Views), then refresh the project."""
    for layer, domains in (("Models", models or {}), ("Views", views or {})):
        for domain, text in domains.items():
            write(root, f"MarkView/{layer}/{domain}/{domain}Files.swift", text)
    project(root, app_swift(root))


ALPHA = "struct AlphaOne {}\nstruct AlphaTwo {}\nstruct AlphaThree {}\n"
BETA = "struct BetaOne {}\nstruct BetaTwo {}\n"

def domain_cycle_ratchet():
    """domain-cycles ratchet (AR-21)"""
    root = fresh()
    check("domain-cycles: 0 in 0 back-edge(s), 0 allowed" in run(root)[1], "a tree without a cycle reports domain-cycles 0")
    domain_files(root, models={"Alpha": ALPHA + "let b = BetaOne()\n", "Beta": BETA + "let a = [AlphaOne(), AlphaTwo()]\n"})
    code, out = run(root)
    check(code == 1 and "[domain-cycles] Models/Alpha -> Models/Beta: 1 type(s) named against the layering or across a cycle, 0 allowed (new sites)" in out and out.count("[domain-cycles]") == 1,
          "two domains that name each other's types are a cycle: the lighter direction is the back-edge and a new one fails, named"
    )
    write(root, "tools/lint/domain-cycles-allowlist.txt", "1 Models/Alpha -> Models/Beta  # Alpha shows a Beta type\n")
    code, out = run(root)
    check(code == 0 and "domain-cycles: 1 in 1 back-edge(s), 1 allowed" in out, "a listed back-edge passes while it does not grow")
    domain_files(root, models={"Beta": BETA + "let a = [AlphaOne(), AlphaTwo(), AlphaThree()]\n"})
    code, out = run(root)
    check(code == 0, "the forward direction may grow: only the back-edge is limited")
    domain_files(root, models={"Alpha": ALPHA + "let b = [BetaOne(), BetaTwo()]\n"})
    code, out = run(root)
    check(code == 1 and "[domain-cycles] Models/Alpha -> Models/Beta: 2 type(s) named against the layering or across a cycle, 1 allowed (more sites)" in out,
          "a back-edge that names one more type fails"
    )
    domain_files(root, models={"Alpha": ALPHA + "let b = 1\n"})
    code, out = run(root)
    check(code == 1 and "[domain-cycles] Models/Alpha -> Models/Beta: 0 type(s) named against the layering or across a cycle, 1 allowed; the count fell" in out,
          "a cycle that is gone fails until the allowance is lowered (no slack)"
    )
    code, out = run(root, "--tighten")
    check(code == 0 and "Alpha -> Models/Beta" not in (root / "tools/lint/domain-cycles-allowlist.txt").read_text(), "--tighten drops the entry of a cycle that is gone")

def domain_cycle_mentions():
    """domain-cycles: what counts as naming a type"""
    root = fresh()
    ignored = ("// BetaOne in a comment\nlet s = \"BetaTwo in a string\"\nlet t = other.BetaOne\n"
               "struct Local {\n    struct BetaTwo {}\n}\nlet u = Local.BetaTwo()\nlet w = AlphaTwo()\n"
    )
    domain_files(root, models={"Alpha": ALPHA + ignored, "Beta": BETA + "let a = AlphaOne()\n"})
    code, out = run(root)
    check(code == 0 and "domain-cycles: 0 in 0 back-edge(s)" in out,
          "a type named in a comment, in a string, as a member, or that is also declared nested in the domain does not count as a dependency"
    )
    domain_files(root, models={"Alpha": ALPHA + "let line = \"count: \\(BetaOne().id)\"\n"})
    code, out = run(root)
    check(code == 1 and "[domain-cycles] Models/Alpha -> Models/Beta: 1 type(s)" in out, "a type named inside a string interpolation counts")

def domain_cycle_graphs():
    """domain-cycles: Models and Views are separate graphs"""
    root = fresh()
    models = {"Alpha": ALPHA + "let b = BetaOne()\n", "Beta": BETA + "let a = [AlphaOne(), AlphaTwo()]\n"}
    domain_files(root, models=models, views={"Alpha": "struct AlphaView {}\nlet m = BetaOne()\n", "Beta": "struct BetaView {}\n"})
    write(root, "tools/lint/domain-cycles-allowlist.txt", "1 Models/Alpha -> Models/Beta\n")
    code, out = run(root)
    check(code == 0 and "domain-cycles: 1 in 1 back-edge(s), 1 allowed" in out, "a view that names a model is not a cycle: Models and Views are separate graphs")
    domain_files(root, views={"Beta": "struct BetaView { let a = AlphaView() }\n"})
    code, out = run(root)
    check(code == 0 and "domain-cycles: 1 in 1 back-edge(s), 1 allowed" in out, "a view domain that names a view of another domain, which names only models back, is not a cycle")
    domain_files(root, views={"Alpha": "struct AlphaView {}\nlet b = BetaView()\n"})
    code, out = run(root)
    check(code == 1 and "[domain-cycles] Views/Alpha -> Views/Beta: 1 type(s) named against the layering or across a cycle, 0 allowed (new sites)" in out,
          "two view domains that name each other are a cycle of the Views graph"
    )

def domain_workspace_layer():
    """domain-cycles: the layering (AR-20), Appearance < Shared < AI < feature domains < Workspace"""
    root = fresh()
    domain_files(root, models={"Alpha": ALPHA + "let w = [WorkspaceOne(), WorkspaceTwo()]\n", "Workspace": "struct WorkspaceOne {}\nstruct WorkspaceTwo {}\nlet a = AlphaOne()\n"})
    code, out = run(root)
    check(code == 1 and "[domain-cycles] Models/Alpha -> Models/Workspace: 2 type(s) named against the layering or across a cycle, 0 allowed (new sites)" in out,
          "in a pair with Workspace, the composition domain, the back-edge points at it even when it is the heavier direction"
    )

    # The layering (AR-20): Appearance < Shared < AI < feature domains < Workspace. An edge that points up is a back-edge although nothing points back.
    root = fresh()
    domain_files(root, models={"Alpha": ALPHA + "let w = [WorkspaceOne(), WorkspaceTwo()]\n", "Workspace": "struct WorkspaceOne {}\nstruct WorkspaceTwo {}\n"})
    code, out = run(root)
    check(code == 1 and "[domain-cycles] Models/Alpha -> Models/Workspace: 2 type(s) named against the layering or across a cycle, 0 allowed (new sites)" in out,
          "a feature domain that names a Workspace type fails although Workspace names nothing back: no feature domain names Workspace"
    )

def domain_lower_layers():
    """domain-cycles: naming downwards is allowed, upwards is a back-edge"""
    root = fresh()
    shared = "struct SharedOne {}\nstruct SharedTwo {}\n"
    workspace = "struct WorkspaceOne {}\nlet a = AlphaOne()\nlet s = [SharedOne(), SharedTwo()]\n"
    domain_files(root, models={"Alpha": ALPHA + "let s = SharedOne()\n", "Shared": shared, "Workspace": workspace})
    code, out = run(root)
    check(code == 0 and "domain-cycles: 0 in 0 back-edge(s)" in out, "naming a lower domain is no back-edge: a feature names Shared, Workspace names both")
    domain_files(root, models={"Shared": "struct SharedOne {}\nstruct SharedTwo {}\nlet a = [AlphaOne(), AlphaTwo()]\n"})
    code, out = run(root)
    check(code == 1 and "[domain-cycles] Models/Shared -> Models/Alpha: 2 type(s) named against the layering or across a cycle, 0 allowed (new sites)" in out
          and out.count("[domain-cycles]") == 1,
          "Shared naming a feature domain is the back-edge of their cycle even when it is the heavier direction: Shared is the lower layer"
    )
    root = fresh()
    domain_files(root, models={"Appearance": "struct LookOne {}\nlet a = SharedOne()\n", "Shared": "struct SharedOne {}\n"})
    code, out = run(root)
    check(code == 1 and "[domain-cycles] Models/Appearance -> Models/Shared: 1 type(s) named against the layering or across a cycle, 0 allowed (new sites)" in out,
          "Appearance, the lowest layer, names nothing above it"
    )

def domain_allowlist_direction():
    """domain-cycles: the allow-list names the back-edge"""
    root = fresh()
    domain_files(root, models={"Alpha": ALPHA + "let b = BetaOne()\n", "Beta": BETA + "let a = [AlphaOne(), AlphaTwo()]\n"})
    write(root, "tools/lint/domain-cycles-allowlist.txt", "2 Models/Beta -> Models/Alpha  # the allow-list names the direction\n")
    code, out = run(root)
    check(code == 0 and "domain-cycles: 2 in 1 back-edge(s), 2 allowed" in out, "the direction an allow-list entry names is the back-edge, whatever the weights")
    write(root, "tools/lint/domain-cycles-allowlist.txt", "2 Models/Beta -> Models/Alpha  # the allow-list names the direction\n1 Models/Zeta -> Models/Eta  # gone\n")
    run(root, "--tighten")
    check((root / "tools/lint/domain-cycles-allowlist.txt").read_text().endswith("2 Models/Beta -> Models/Alpha  # the allow-list names the direction\n"),
          "--tighten keeps the reason of the entries that stay"
    )

def cockpit_tool_classifications():
    """Cockpit tool classifications"""
    root = fresh()
    names = ["markview_" + a + b for a in "ab" for b in "abcdefghijklmnopqrstuvwxyz"]
    agents = "MarkView/Models/AgentTools/"
    for filename in ("ProjectAgentTools", "ControlAgentTools", "DeploymentAgentTools", "DiscussionAgentTools"):
        write(root, agents + filename + ".swift", "\n".join(f'tool("{name}")' for name in names) if filename == "ProjectAgentTools" else "// no tools\n")
    policy = "MarkView/Models/Cockpit/CockpitStepPolicy.swift"
    def classes(items):
        return "static let classes: [String: ToolClass] = [\n" + "\n".join(f'    "{name}": .read,' for name in items) + "\n    ]\n"
    write(root, policy, classes(names))
    project(root, app_swift(root))
    code, out = run(root)
    check(code == 0, "matching Cockpit tool classifications pass")
    write(root, policy, classes(names[1:]))
    code, out = run(root)
    check(code == 1 and "unclassified tool " + names[0] in out, "an unclassified Cockpit tool fails")
    write(root, policy, classes(names + ["markview_stale"]))
    code, out = run(root)
    check(code == 1 and "stale classification markview_stale" in out, "a stale Cockpit classification fails")
    write(root, agents + "ProjectAgentTools.swift", "tool(\"markview_aa\")\n")
    code, out = run(root)
    check(code == 1 and "only 1 registered tools were found" in out, "an incomplete Cockpit registration scan fails")

def allow_lists():
    """lists"""
    root = fresh()
    (root / "tools/lint/process-allowlist.txt").unlink()
    code, out = run(root)
    check(code == 1 and "[process] tools/lint/process-allowlist.txt is missing" in out, "a missing allow-list fails")
    code, out = run(root, "--tighten")
    check(code == 0 and (root / "tools/lint/process-allowlist.txt").read_text().count("1 MarkView/Models/Workspace/Runner.swift") == 1, "--tighten creates a missing allow-list from today's counts")
    root = fresh()
    write(root, "tools/lint/process-allowlist.txt", "not a count\n")
    code, out = run(root)
    check(code == 1 and "expected `<count> <path>` once per path" in out, "a malformed allow-list line fails")
    check(subprocess.run([lint, "--bogus"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True).returncode == 2, "an unknown option exits 2 with the usage")
