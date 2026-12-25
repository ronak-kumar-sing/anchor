import test from 'node:test';
import assert from 'node:assert';
import handler, { mergeWorkspace } from '../api/sync.js';

const merge = (prev, incoming) => mergeWorkspace(prev, incoming, {});
const task = (id, updatedAtMs, title = id) => ({ id, updatedAtMs, title });

test('a deletion removes the record and keeps removing stale copies', () => {
  let workspace = merge(null, { tasks: [task('a', 10), task('b', 10)] });
  workspace = merge(workspace, { deletions: { tasks: { a: 20 } } });
  assert.deepEqual(workspace.tasks.map((t) => t.id), ['b']);

  // Another device that has not heard about it uploads the old copy.
  workspace = merge(workspace, { tasks: [task('a', 10)] });
  assert.deepEqual(workspace.tasks.map((t) => t.id), ['b']);
  assert.equal(workspace.deletions.tasks.a, 20);
});

test('a record changed after the deletion comes back', () => {
  let workspace = merge(null, { deletions: { tasks: { a: 20 } } });
  workspace = merge(workspace, { tasks: [task('a', 30)] });
  assert.deepEqual(workspace.tasks.map((t) => t.id), ['a']);
  assert.equal(workspace.deletions.tasks.a, undefined);
});

test('the newer journal entry wins, even when its note is shorter', () => {
  const entry = (updatedAtMs, reflection) => ({
    id: 'j',
    dateKey: '2026-12-25',
    updatedAtMs,
    reflection,
    sleepRating: null,
  });
  let workspace = merge(null, {
    journal: [{ ...entry(10, 'a long first draft'), sleepRating: 4 }],
  });
  workspace = merge(workspace, { journal: [entry(20, 'short')] });
  workspace = merge(workspace, { journal: [entry(10, 'a long first draft')] });
  assert.equal(workspace.journal[0].reflection, 'short');
  assert.equal(workspace.journal[0].sleepRating, 4);
});

test('short and published sync keys are refused', async () => {
  for (const key of ['', 'too-short', undefined]) {
    let status;
    const res = {
      status(code) {
        status = code;
        return this;
      },
      json() {},
    };
    await handler({ method: 'GET', headers: { 'x-anchor-sync-key': key } }, res);
    assert.equal(status, 401, String(key));
  }
});
