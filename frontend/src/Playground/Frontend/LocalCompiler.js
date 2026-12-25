// The wasm peer's side of the page: the compiler worker (public/purs/compiler-worker.js,
// built by peer/build-assets.mjs), and turning what it emits into something the execution
// worker can run.
//
// The compiler emits ES modules that import their dependencies by relative path
// (../Data.Maybe/index.js). The libraries are static files under purs/output/; the two session
// modules are not files at all, so they become blob URLs with their imports made absolute.

let worker = null;
let nextId = 1;
const pending = new Map();
let ready = null;
let liveUrls = [];

const assetBase = () => new URL('purs/', document.baseURI);

function send(message) {
  return new Promise((resolve) => {
    const id = nextId++;
    pending.set(id, resolve);
    worker.postMessage({ id, ...message });
  });
}

function start() {
  if (ready) return ready;
  worker = new Worker(new URL('compiler-worker.js', assetBase()), { type: 'module' });
  worker.addEventListener('message', ({ data }) => {
    const resolve = pending.get(data.id);
    pending.delete(data.id);
    if (resolve) resolve(data);
  });
  worker.addEventListener('error', (event) => {
    const failure = { ok: false, errors: [{ code: 'Compiler', filename: null, position: null,
      message: `the compiler worker failed to start: ${event.message || 'see the console'}` }] };
    for (const resolve of pending.values()) resolve(failure);
    pending.clear();
    ready = null;
  });
  ready = send({ type: 'init' });
  const boot = document.getElementById('atelier-boot');
  ready.then((up) => {
    if (!boot) return;
    if (up.ok) boot.remove();
    else boot.textContent = 'The compiler did not start: ' + (up.errors?.[0]?.message ?? 'see the console');
  });
  return ready;
}

const outcome = (r, js) => ({
  js,
  errors: r.errors ?? [],
  warnings: r.warnings ?? [],
  types: r.types ?? [],
});

const blobUrl = (text) => {
  const url = URL.createObjectURL(new Blob([text], { type: 'text/javascript' }));
  liveUrls.push(url);
  return url;
};

function link(js) {
  for (const url of liveUrls) URL.revokeObjectURL(url);
  liveUrls = [];
  const output = new URL('output/', assetBase()).href;
  // (and no source-map trailer: relative to a blob URL it names nothing)
  const absolute = (text, overrides) =>
    text.replace(/\n\/\/# sourceMappingURL=\S*\s*$/, '\n').replace(/from "\.\.\/([^"/]+)\/index\.js"/g, (_, mod) =>
      `from "${overrides[mod] ?? `${output}${mod}/index.js`}"`);
  const userUrl = blobUrl(absolute(js.user, {}));
  const mainUrl = blobUrl(absolute(js.main, { 'Playground.User': userUrl }));
  // What the execution worker evaluates. A failed import (or a throw while the module
  // initialises) has to reach the page as the worker's own error message.
  // 'loaded' tells the page the libraries have arrived, which over a slow link is most of
  // the wait: the run's own time limit starts there, not here.
  return `import(${JSON.stringify(mainUrl)}).then(m => { self.postMessage({ type: 'loaded' }); m.main(); }).catch(e =>
    self.postMessage({ type: 'error', message: String(e && e.stack || e) }));`;
}

export const _compile = (user) => (main) => async () => {
  const up = await start();
  if (!up.ok) return outcome(up, null);
  const r = await send({ type: 'compile', user, main });
  // One line that says where the time went: the compiler itself (user, main, types), or
  // fetching library interfaces it had not seen yet.
  console.debug(`atelier: compiled in ${r.ms} ms ${JSON.stringify(r.timings ?? {})}; ` +
    `${r.interfaces?.fetched ?? 0} interfaces fetched in ${r.interfaces?.fetchMs ?? 0} ms; ` +
    `compiler start ${up.ms} ms ${JSON.stringify(up.timings ?? {})}`);
  return outcome(r, r.ok && r.js ? link(r.js) : null);
};

export const _warm = () => { start(); };

// Hover types: the editor (CodeMirror.js) asks here when the page is the wasm peer, where the
// server's /ide/type does not exist.
if (typeof window !== 'undefined') {
  window.__atelierTypeOf = async (name) => {
    if (!ready) return [];
    const up = await ready;
    if (!up.ok) return [];
    const r = await send({ type: 'typeOf', name });
    return r.ok ? (r.hits ?? []) : [];
  };
}

const KEY = 'atelier.session.v1';

export const _save = (json) => () => {
  try { window.localStorage.setItem(KEY, json); } catch (_) { /* private mode, quota */ }
};

export const _restore = () => {
  try { return window.localStorage.getItem(KEY); } catch (_) { return null; }
};
