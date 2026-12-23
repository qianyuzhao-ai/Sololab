// Chrome DevTools MCP 1.17.0 uses an in-process counter. Target identity
// survives reconnects and distinguishes two tabs displaying the same URL.
import { createHash } from 'node:crypto';

export function pageIds() {
    const owners = new Map();
    return target => {
        const key = target._getTargetInfo()?.targetId;
        if (typeof key !== 'string' || !key) throw Error('Missing Chrome target ID');
        // Stay within JS safe integers and outside the legacy counter range.
        const id = 2 ** 48 + createHash('sha256').update(key).digest().readUIntBE(0, 6);
        if (owners.has(id) && owners.get(id) !== key) {
            throw Error('Ambiguous Chrome page ID');
        }
        owners.set(id, key);
        return id;
    };
}
