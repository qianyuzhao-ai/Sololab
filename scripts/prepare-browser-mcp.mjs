// Adapt only the pinned SoloLab-local installation. Refuse unknown layouts.
import { createHash } from 'node:crypto';
import { copyFileSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const dir = join(process.argv[2], 'node_modules/chrome-devtools-mcp/out/Default/gen/src');
const path = join(dir, 'McpContext.js');
const current = readFileSync(path, 'utf8');
const before = ['let nextPageId = 1;', 'nextPageId = 1;', 'nextPageId++'];
const after = [
    "import { pageIds } from './sololab-page-id.mjs';\nlet pageIdForTarget = pageIds();",
    'pageIdForTarget = pageIds();',
    'pageIdForTarget(target)',
];
const original = after.reduce((s, part, i) => s.replace(part, before[i]), current);
if (createHash('sha256').update(original).digest('hex') !==
    '45b4c381604bbea2a5492ffdd491e6cb2a3f34da537cd646239c8217f989cdba') {
    throw Error('Unexpected chrome-devtools-mcp 1.17.0 McpContext.js');
}
const updated = before.reduce((s, part, i) => s.replace(part, after[i]), original);
const helper = join(dir, 'sololab-page-id.mjs');
copyFileSync(new URL('./browser-page-id.mjs', import.meta.url), helper + '.tmp');
renameSync(helper + '.tmp', helper);
writeFileSync(path + '.tmp', updated);
renameSync(path + '.tmp', path);
