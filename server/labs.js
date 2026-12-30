// Easier Labs (Easier Stack): features to try, feedback, suggestions, and
// changes proposed from that feedback. Off unless EASIER_URL and EASIER_TOKEN
// are set. The token stays on the server; the browser talks to /api/labs.
//
// This app has one user, so every call is made for one subject.
const SUBJECT = 'owner';
const ID = /^[A-Za-z0-9_-]{1,64}$/;
const FLAG = /^[a-z][a-z0-9_-]{0,47}$/;

class LabsError extends Error {
  constructor(status, code, message) { super(message); this.status = status; this.code = code; }
}

function createLabs({ url = process.env.EASIER_URL, token = process.env.EASIER_TOKEN, fetchImpl = fetch, subject = SUBJECT } = {}) {
  const base = (url || '').replace(/\/$/, '');
  const available = !!(base && token);

  async function call(op, body = {}) {
    if (!available) throw new LabsError(503, 'unavailable', 'Labs is not set up');
    let res;
    try {
      res = await fetchImpl(`${base}/labs/v1/${op}`, {
        method: 'POST', headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
        body: JSON.stringify({ subject, ...body }), signal: AbortSignal.timeout(8000),
      });
    } catch { throw new LabsError(503, 'unavailable', 'Labs could not be reached'); }
    const json = await res.json().catch(() => ({}));
    if (!res.ok) throw new LabsError(res.status, json.error?.code || 'error', json.error?.message || res.statusText);
    return json;
  }

  const text = (v, field, max) => {
    if (typeof v !== 'string' || !v.trim() || v.length > max) throw new LabsError(400, 'invalid_input', `${field} is required (at most ${max} characters)`);
    return v.trim();
  };
  const match = (v, re, field) => { if (typeof v !== 'string' || !re.test(v)) throw new LabsError(400, 'invalid_input', `${field} is not valid`); return v; };
  const bool = (v, field) => { if (typeof v !== 'boolean') throw new LabsError(400, 'invalid_input', `${field} must be true or false`); return v; };

  return {
    available,
    /** Flags, settings, changes and the suggestion board, in one reply. */
    async overview() {
      if (!available) return { available: false };
      try {
        const [state, board] = await Promise.all([call('state'), call('board')]);
        return { available: true, ...state, suggestions: board.suggestions };
      } catch (e) {
        // Not turned on for this project, or unreachable: the app works without it.
        if (e.status === 403 || e.status === 404 || e.status >= 500) return { available: false };
        throw e;
      }
    },
    /** Marks flags as used, so unused ones can be retired. */
    used: (flags) => call('state', { used: flags.map((f) => match(f, FLAG, 'flag')) }),
    opt: (b) => call('opt', { flag: match(b.flag, FLAG, 'flag'), on: bool(b.on, 'on') }),
    feedback: (b) => call('feedback', { kind: b.kind === 'bug' ? 'bug' : 'feedback', text: text(b.text, 'text', 4000), context: { app: 'web' } }),
    suggest: (b) => call('suggest', { title: text(b.title, 'title', 120), ...(b.detail ? { detail: text(b.detail, 'detail', 2000) } : {}) }),
    vote: (b) => call('vote', { itemId: match(b.itemId, ID, 'itemId'), on: bool(b.on, 'on') }),
    settings: (b) => call('settings', { settings: b.settings }),
    accept: (id) => call('accept', { changeId: match(id, ID, 'change') }),
    decline: (id) => call('decline', { changeId: match(id, ID, 'change') }),
    revert: (id) => call('revert', { changeId: match(id, ID, 'change') }),
  };
}

module.exports = { createLabs, LabsError };
