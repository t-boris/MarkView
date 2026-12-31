"""Runs every check of the architecture lint against fixture trees. Started by ../architecture-lint-tests.sh."""
import sys

import harness
import layer_rules
import ownership_rules
import page_rules
import project_rules
import ratchets

CHECKS = [
    project_rules.clean_tree, project_rules.window_shutdown_order, project_rules.no_loose_swift, project_rules.no_vendor_markview,
    project_rules.target_membership, project_rules.semantic_database_actor,
    ratchets.process_ratchet, ratchets.clicompletion_ratchet, ratchets.assistant_switch_ratchet, ratchets.workspace_manager_ratchet,
    ratchets.file_size_ratchet, ratchets.atomic_write_ratchet, ratchets.project_paths_ratchet, ratchets.app_log_ratchet,
    ratchets.silent_decode_sites, ratchets.silent_decode_limits, ratchets.nsalert_in_models_ratchet,
    ownership_rules.unowned_task_owned, ownership_rules.unowned_task_sites, ownership_rules.unowned_task_ratchet,
    ownership_rules.window_wiring_hooks, ownership_rules.window_wiring_references,
    page_rules.bridge_no_bypass, page_rules.no_private_escape, page_rules.js_interpolation, page_rules.webview_configuration, page_rules.operation_text,
    page_rules.settings_rules, page_rules.tabs_direct, page_rules.unchecked_sendable,
    ownership_rules.studio_part_tasks,
    layer_rules.domain_cycle_ratchet, layer_rules.domain_cycle_mentions, layer_rules.domain_cycle_graphs,
    layer_rules.domain_workspace_layer, layer_rules.domain_lower_layers, layer_rules.domain_allowlist_direction,
    layer_rules.cockpit_tool_classifications, layer_rules.allow_lists,
]

try:
    for check_rule in CHECKS:
        check_rule()
finally:
    harness.remove_fixtures()

if harness.failures:
    print(f"architecture-lint checks FAILED: {harness.failures}")
    sys.exit(1)
print("architecture-lint checks passed")
