// Remembers answers per (action, params) so moving between views is
// instant, and so a failed refresh keeps showing the last good answer
// (clearly labelled with its age) instead of blanking the view.

export function keyOf(action, params) {
  return action + ":" + JSON.stringify(params ?? {});
}

export function createCache(api, { ttlMs, now = Date.now }) {
  const entries = new Map();
  const listeners = new Set();
  const notify = () => listeners.forEach((fn) => fn());

  function get(action, params) {
    return entries.get(keyOf(action, params)) ?? null;
  }

  function load(action, params, { force = false } = {}) {
    const key = keyOf(action, params);
    const entry = entries.get(key);
    if (entry?.pending) return entry.pending;
    if (!force && entry?.response && now() - entry.at < ttlMs) return Promise.resolve(entry.response);
    const next = { ...(entry ?? { response: null, error: null, at: 0 }) };
    next.pending = api.call(action, params).then(
      (response) => {
        entries.set(key, { response, error: null, at: now(), pending: null });
        notify();
        return response;
      },
      (error) => {
        entries.set(key, { ...(entries.get(key) ?? {}), error, pending: null });
        notify();
        throw error;
      },
    );
    entries.set(key, next);
    notify();
    return next.pending;
  }

  return {
    get,
    load,
    clear() {
      entries.clear();
      notify();
    },
    subscribe(fn) {
      listeners.add(fn);
      return () => listeners.delete(fn);
    },
  };
}
