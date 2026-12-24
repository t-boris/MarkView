        // X-Ray tab: the deploy button and the project operations of the deployment view.
        (function (A) {
            if (!A.ready) return;   // no #arch-container on this page (the first part returned early): nothing to set up
            const {
                addRow, currentView, el, linkButton, post, ui
            } = A;
            Object.assign(A, {
                isOperationRunning, renderDeployButton, renderOperations, visibleOperations
            });

            function visibleOperations() {
                return ui.operations && Array.isArray(ui.operations.operations) ? ui.operations.operations : [];
            }

            function operationState(operation) {
                return (ui.operations && ui.operations.states || {})[operation.id] || {};
            }

            function isOperationRunning(operation) {
                return ['running', 'cancelling'].indexOf(operationState(operation).state) >= 0;
            }

            function capitalized(text) { return text[0].toUpperCase() + text.slice(1); }

            function environmentName(operation) { return (operation.environment || '').trim(); }

            function compareLabels(a, b) { return a.label.localeCompare(b.label); }

            function deployCaption(operations) {
                if (operations.some(isOperationRunning)) return 'Deploy · Running';
                const state = operations.length === 1 ? operationState(operations[0]).state : null;
                return state ? 'Deploy · ' + capitalized(state) : 'Deploy';
            }

            /** Environment names in order of appearance, one per name whatever its case. */
            function environmentNames(operations) {
                const names = [];
                operations.forEach(function(o) {
                    const name = environmentName(o);
                    if (name && !names.some(function(g) { return g.toLowerCase() === name.toLowerCase(); })) names.push(name);
                });
                return names;
            }

            function isLowConfidence(o) {
                return o.confidence === 'low' && o.origin !== 'user' && o.discovered && o.command === o.discovered.command;
            }

            function deployOption(parent, o) {
                const item = document.createElement('option');
                item.value = o.id;
                item.disabled = !!((ui.operations.unavailable || {})[o.id]) && !isOperationRunning(o);
                const outcome = operationState(o).state;
                item.textContent = (outcome ? capitalized(outcome) + ' · ' : '') + o.label
                    + (isLowConfidence(o) ? ' · Low confidence' : '')
                    + (outcome === 'dispatched' ? ' · Remote run is not tracked' : '');
                parent.appendChild(item);
            }

            function deployGroup(name, operations) {
                const members = operations.filter(function(o) { return environmentName(o).toLowerCase() === name.toLowerCase(); });
                const group = document.createElement('optgroup'); group.label = name + (members.some(isOperationRunning) ? ' · Running' : '');
                members.sort(compareLabels).forEach(function(o) { deployOption(group, o); });
                el.deployPicker.appendChild(group);
            }

            function fillDeployPicker(operations) {
                el.deployPicker.textContent = '';
                const placeholder = document.createElement('option');
                placeholder.textContent = 'Choose deployment…'; placeholder.value = '';
                el.deployPicker.appendChild(placeholder);
                const unnamed = operations.filter(function(o) { return !environmentName(o); });
                const groups = environmentNames(operations);
                unnamed.sort(compareLabels).forEach(function(o) { deployOption(el.deployPicker, o); });
                groups.forEach(function(name) { deployGroup(name, operations); });
            }

            function renderDeployButton() {
                const operations = visibleOperations().filter(function(o) { return o.kind === 'deploy'; });
                el.deploy.hidden = !operations.length;
                el.deploy.disabled = !!(ui.operations && ui.operations.readOnly);
                el.deployPicker.hidden = true;
                if (!operations.length) return;
                el.deploy.textContent = deployCaption(operations);
                fillDeployPicker(operations);
            }

            // ------------------------------------------------------- the operations of a project

            function addText(parent, tag, className, text) {
                const element = document.createElement(tag);
                if (className) element.className = className;
                element.textContent = text;
                parent.appendChild(element);
                return element;
            }

            function operationButton(text, action, fields) {
                return linkButton(text, function() { post(action, fields); }, 'arch-action');
            }

            function differsFromDiscovery(operation) {
                const found = operation.discovered;
                return !!found && (operation.command !== found.command || operation.cwd !== found.cwd);
            }

            function isOutsideProject(cwd) {
                return ['..', '~', '/'].some(function(prefix) { return cwd.indexOf(prefix) === 0; });
            }

            function operationMarks(operation, status) {
                const userAdded = operation.origin === 'user';
                const edited = userAdded || differsFromDiscovery(operation);
                const origin = edited ? (userAdded ? 'User-added' : 'User-edited') : operation.confidence;
                return [origin, status.state, operation.remoteTrigger ? 'Remote trigger' : null,
                    isOutsideProject(operation.cwd) ? 'Outside project' : null].filter(Boolean);
            }

            function operationBadges(operation, status) {
                const badges = document.createElement('div'); badges.className = 'arch-badges';
                operationMarks(operation, status).forEach(function(mark) { addText(badges, 'span', null, mark); });
                return badges;
            }

            function addSourceRow(parent, source) {
                addRow(parent, 'Source', source.location + (source.line ? ':' + source.line : '') + ' · ' + source.kind);
            }

            function operationFacts(wrapper, operation, status, unavailable) {
                addRow(wrapper, 'Directory', operation.cwd);
                (operation.provenance || []).forEach(function(source) { addSourceRow(wrapper, source); });
                (operation.prerequisites || []).forEach(function(item) { addRow(wrapper, 'Prerequisite', item); });
                if (differsFromDiscovery(operation)) {
                    addRow(wrapper, 'Discovery suggests', operation.discovered.command + ' · ' + operation.discovered.cwd);
                }
                if (status.definitionNotice) addRow(wrapper, 'Changed', status.definitionNotice);
                if (unavailable) addRow(wrapper, 'Unavailable', unavailable);
            }

            function operationActions(operation, status, unavailable, readOnly) {
                const actions = document.createElement('div'); actions.className = 'arch-operation-actions';
                const running = isOperationRunning(operation);
                const run = linkButton(running ? 'Open output' : 'Run', function() {
                    post(isOperationRunning(operation) ? 'operationOpen' : 'operationRun', { id: operation.id });
                }, 'arch-action');
                run.disabled = !!unavailable && !running;
                actions.appendChild(run);
                if (status.state && !running) actions.appendChild(operationButton('Last run', 'operationOpen', { id: operation.id }));
                const edit = operationButton('Edit', 'operationEdit', { id: operation.id });
                edit.disabled = readOnly;
                actions.appendChild(edit);
                if (differsFromDiscovery(operation)) {
                    const adopt = operationButton('Adopt discovered', 'operationAdopt', { id: operation.id });
                    adopt.disabled = readOnly;
                    actions.appendChild(adopt);
                }
                return actions;
            }

            function operationCard(d, operation, highlighted) {
                const state = ui.operations;
                const wrapper = document.createElement('div');
                wrapper.className = 'arch-operation' + (highlighted ? ' related' : '');
                addText(wrapper, 'strong', null, operation.label + (operation.environment ? ' · ' + operation.environment : '')
                    + ' · ' + operation.kind);
                const status = operationState(operation);
                wrapper.appendChild(operationBadges(operation, status));
                if (status.state === 'dispatched') addText(wrapper, 'p', 'arch-muted', 'Remote run is not tracked.');
                addText(wrapper, 'code', null, operation.command);
                const unavailable = (state.unavailable || {})[operation.id];
                operationFacts(wrapper, operation, status, unavailable);
                wrapper.appendChild(operationActions(operation, status, unavailable, !!state.readOnly));
                d.appendChild(wrapper);
            }

            /** The operations that run on the selected box of the deployment map. */
            function relatedOperations(all, node) {
                if (!node) return [];
                const currentNodeIDs = new Set((currentView() && currentView().nodes || []).map(function(n) { return n.id; }));
                return all.filter(function(o) {
                    return (o.nodes || []).some(function(n) {
                        return currentNodeIDs.has(n.id) ? n.id === node.id : n.name === node.name;
                    });
                });
            }

            // Known kinds come first in a fixed order, then any other kind by name.
            const operationKinds = ['deploy', 'build', 'test', 'run', 'install', 'clean', 'restart', 'other'];
            function kindRank(kind) { return operationKinds.indexOf(kind) < 0 ? operationKinds.length : operationKinds.indexOf(kind); }

            function groupByKind(operations) {
                const groups = new Map();
                operations.forEach(function(o) {
                    const kind = o.kind || 'other';
                    if (!groups.has(kind)) groups.set(kind, []);
                    groups.get(kind).push(o);
                });
                return groups;
            }

            /** Every other operation, grouped by kind (REQ-010, DEC-009): none is hidden or kept behind a toggle.
             *  Operations inside a group are by label. */
            function renderKindGroups(d, operations) {
                const groups = groupByKind(operations);
                Array.from(groups.keys()).sort(function(a, b) {
                    return (kindRank(a) - kindRank(b)) || a.localeCompare(b);
                }).forEach(function(kind) {
                    const members = groups.get(kind).sort(compareLabels);
                    addText(d, 'h5', null, kind.charAt(0).toUpperCase() + kind.slice(1) + ' (' + members.length + ')');
                    members.forEach(function(o) { operationCard(d, o, false); });
                });
            }

            function renderOperationList(d, node) {
                const all = visibleOperations();
                if (!all.length) addText(d, 'p', 'arch-muted', 'No runnable procedure is known for this project.');
                const related = relatedOperations(all, node);
                if (related.length) {
                    addText(d, 'h5', null, 'Related to ' + node.name);
                    related.forEach(function(o) { operationCard(d, o, true); });
                }
                renderKindGroups(d, all.filter(function(o) { return related.indexOf(o) < 0; }));
            }

            function renderDiscoveryControls(d, state) {
                const addOperation = operationButton('Add operation', 'operationAdd');
                addOperation.disabled = !!state.readOnly;
                d.appendChild(addOperation);
                if (state.sourcesChanged) addText(d, 'p', 'arch-muted', 'Sources changed since the last discovery. The operations remain available.');
                if (state.discoveryPhase) {
                    addText(d, 'p', 'arch-muted', 'Discovering operations · ' + state.discoveryPhase + '…');
                    d.appendChild(operationButton('Cancel discovery', 'operationCancelDiscovery'));
                } else {
                    const discover = operationButton(state.hasFile ? 'Re-discover' : 'Discover operations', 'operationDiscover');
                    discover.disabled = !!state.readOnly;
                    d.appendChild(discover);
                }
            }

            function proposalCard(operation, index) {
                const box = document.createElement('div'); box.className = 'arch-operation related';
                addText(box, 'strong', null, operation.label + ' · Proposal from outside the project');
                addText(box, 'code', null, operation.command);
                addRow(box, 'Confidence', operation.confidence);
                (operation.provenance || []).forEach(function(source) { addRow(box, 'Source', source.location); });
                box.appendChild(operationButton('Accept', 'operationAcceptProposal', { index: index }));
                box.appendChild(operationButton('Reject', 'operationRejectProposal', { index: index }));
                return box;
            }

            function undeterminedCard(item, index) {
                const box = document.createElement('div'); box.className = 'arch-operation';
                addText(box, 'strong', null, item.label + ' · Not determined');
                addRow(box, 'Reason', item.reason);
                addRow(box, 'Investigated', item.investigated);
                box.appendChild(operationButton('Add command', 'operationAddUnknown', { index: index }));
                return box;
            }

            function renderDiscoveryReport(d, report) {
                addText(d, 'h5', null, 'Discovery report');
                addText(d, 'p', null, report.message);
                (report.externalFolders || []).forEach(function(path) { addRow(d, 'External folder read', path); });
                (report.rejectedReferences || []).forEach(function(path) { addRow(d, 'Reference skipped', path); });
                (report.webSources || []).forEach(function(url) { addRow(d, 'Web source', url); });
                if (!report.webSearched) addRow(d, 'Web', 'Not searched');
                (report.proposals || []).forEach(function(operation, index) { d.appendChild(proposalCard(operation, index)); });
                (report.notDetermined || []).forEach(function(item, index) { d.appendChild(undeterminedCard(item, index)); });
                d.appendChild(operationButton('Dismiss report', 'operationDismissReport'));
            }

            function renderOperations(d, node) {
                if (ui.view !== 'deployment' || !ui.operations) return;
                const state = ui.operations;
                addText(d, 'h5', null, 'Project operations');
                if (state.error) {
                    addText(d, 'p', 'arch-error', state.error);
                    return;
                }
                if (state.message) addText(d, 'p', 'arch-muted', state.message);
                if (state.readOnly) addText(d, 'p', 'arch-error', 'This operations file uses a newer schema version. Update MarkView to edit or run operations.');
                renderOperationList(d, node);
                renderDiscoveryControls(d, state);
                if (state.discoveryReport) renderDiscoveryReport(d, state.discoveryReport);
            }
        })(window['MVArchitecture']);
