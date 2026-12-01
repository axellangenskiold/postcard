// Collage layout: every photo once, in order, in the shapes the app draws too. Run: npm test
import assert from 'node:assert/strict';
import { groups } from '../src/html.ts';

assert.deepEqual(groups(1), [[0]]);
assert.deepEqual(groups(2), [[0, 1]]);
assert.deepEqual(groups(3), [[0], [1, 2]]);
assert.deepEqual(groups(5), [[0, 1], [2, 3, 4]]);
for (let n = 1; n <= 10; n++) assert.deepEqual(groups(n).flat(), [...Array(n).keys()]);
console.log('html ok');
