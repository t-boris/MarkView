"""The rules of architecture-lint.sh, which documents them and runs this folder: <root> <tighten 0|1> <tools/lint>."""
import sys
from pathlib import Path

from contract_rules import check_database_actor, check_shutdown_order, check_tool_classes
from count_rules import check_literal_ratchets, check_reporting_ratchets, check_site_ratchets
from interpolation_rules import check_js_interpolation
from layout_rules import check_no_loose_swift, check_no_vendor_markview, check_target_membership, check_workflow_test_paths
from ownership_rules import check_domain_cycles, check_unowned_tasks
from page_rules import check_page
from ratchet import Ratchets
from swift_rules import (check_operation_text, check_settings, check_studio_parts, check_tabs_direct, check_unchecked_sendable,
                         check_webview_configuration)
from tree import Tree
from wiring_rules import check_window_wiring

RULES = ["cockpit-tool-classes", "window-shutdown-order", "workflow-test-paths", "no-loose-swift", "no-vendor-markview", "target-membership", "semantic-database-actor", "process", "clicompletion", "workspace-manager", "file-size", "assistant-switch", "atomic-write", "project-paths", "app-log", "silent-decode", "domain-cycles", "unowned-task", "bridge-no-bypass", "no-private-escape", "tabs-direct", "js-interpolation", "webview-configuration", "operation-text", "settings-literal", "settings-observer", "window-wiring", "unchecked-sendable", "studio-part-tasks", "nsalert-in-models"]


def run_rules(tree):
    """Every rule, in the order that fixes the order of the messages and notes."""
    check_workflow_test_paths(tree)
    check_no_loose_swift(tree)
    check_no_vendor_markview(tree)
    check_target_membership(tree)
    run_ratchets(tree)
    check_database_actor(tree)
    check_page(tree)
    check_js_interpolation(tree)
    check_webview_configuration(tree)
    check_operation_text(tree)
    check_settings(tree)
    check_unchecked_sendable(tree)
    check_studio_parts(tree)
    check_tabs_direct(tree)
    check_tool_classes(tree)
    check_shutdown_order(tree)


def run_ratchets(tree):
    ratchets = Ratchets(tree)
    check_site_ratchets(tree, ratchets)
    check_literal_ratchets(tree, ratchets)
    check_reporting_ratchets(tree, ratchets)
    check_unowned_tasks(tree, ratchets)
    check_domain_cycles(tree, ratchets)
    check_window_wiring(tree, ratchets)


def report(tree):
    """Print what was found and return the exit status."""
    if not tree.violations:
        print("architecture-lint: " + ", ".join(RULES) + " hold")
        for note in tree.notes:
            print(f"  {note}")
        return 0
    print(f"architecture-lint: {len(tree.violations)} violation(s)")
    for rule in RULES + sorted({r for r, _ in tree.violations} - set(RULES)):
        print_rule(tree, rule)
    for note in tree.notes:
        print(f"  ({note})")
    return 1


def print_rule(tree, rule):
    for found_rule, message in tree.violations:
        if found_rule == rule:
            print(f"  [{rule}] {message}")


def main(arguments):
    root, tighten, lint_dir = Path(arguments[0]), arguments[1] == "1", Path(arguments[2])
    tree = Tree(root, tighten, lint_dir)
    run_rules(tree)
    return report(tree)


sys.exit(main(sys.argv[1:]))
