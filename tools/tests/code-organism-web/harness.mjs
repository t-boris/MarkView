// What every code-organism web check is written with. The page scripts must be loaded before this is imported.
import assert from 'node:assert/strict';

export const O = globalThis.MVOrganism;
assert.ok(O, 'window.MVOrganism must be exported');

export let checks = 0;
export function counted() {
    checks += 1;
}
export function check(condition, message) {
    assert.ok(condition, message);
    counted();
}
