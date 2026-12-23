import test from 'node:test';
import assert from 'node:assert/strict';
import { pageIds } from './browser-page-id.mjs';

const target = targetId => ({
    url: () => 'https://example.invalid/',
    _getTargetInfo: () => ({targetId}),
});

test('reordering same-URL tabs on reconnect preserves identity', () => {
    const first = pageIds();
    const a = first(target('A'));
    const b = first(target('B'));
    assert.ok(Number.isSafeInteger(a) && a > 2 ** 48);
    assert.notEqual(a, b);
    const next = pageIds();
    assert.equal(next(target('B')), b);
    assert.equal(next(target('A')), a);
    assert.notEqual(next(target('replacement')), a);
});

test('missing identity never falls back to a positional index', () => {
    for (const id of [undefined, null, '', 1]) {
        assert.throws(() => pageIds()(target(id)), /Missing Chrome target ID/);
    }
});
