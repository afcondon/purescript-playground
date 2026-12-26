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

// Where the compiler and the libraries are. They live in a directory named for their content
// (purs/v/<version>/, which a host may tell browsers to keep for good); current.json, which is
// always asked for afresh, says which.
let base = null;
const assetBase = () => base ??= fetch(new URL('purs/current.json', document.baseURI), { cache: 'no-cache' })
  .then((res) => res.json())
  .then((current) => new URL(`purs/${current.path}`, document.baseURI));

// The library modules every session needs, and the starters', in one file:
// { module: [index.js, foreign.js or null] }. The rest are fetched one by one when imported.
// The rest of the library, packed the same way. Asked for once: in the background after the
// first compile, or at once by a session that imports from it first.
const packs = {};
const packOf = (name) => packs[name] ??= assetBase()
  .then((at) => fetch(new URL(`${name}-js.json`, at)))
  .then((res) => res.ok ? res.json() : {})
  .catch(() => ({}));
const basePack = () => packOf('base');
const restPack = () => packOf('rest');

function send(message) {
  return new Promise((resolve) => {
    const id = nextId++;
    pending.set(id, resolve);
    worker.postMessage({ id, ...message });
  });
}

function start() {
  if (ready) return ready;
  basePack();
  ready = assetBase().then(begin, (e) => ({ ok: false, errors: [{ code: 'Compiler', filename: null,
    position: null, message: `purs/current.json could not be read: ${e?.message ?? e}` }] }));
  watchBoot();
  return ready;
}

function begin(at) {
  worker = new Worker(new URL('compiler-worker.js', at), { type: 'module' });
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
  return send({ type: 'init' });
}

function watchBoot() {
  const boot = document.getElementById('atelier-boot');
  ready.then((up) => {
    if (!boot) return;
    if (up.ok) { boot.remove(); return; }
    boot.classList.add('failed');
    const text = document.getElementById('atelier-boot-text') ?? boot;
    text.textContent = 'The compiler did not start: ' + (up.errors?.[0]?.message ?? 'see the console');
  });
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

// Library modules, fetched once and kept in the page as blob URLs. Every run happens in a fresh
// worker (a clean global scope), and a worker importing them over http would ask the server
// about each one again, every time: 160 requests a keystroke burst for the smallest session.
// A blob URL made here is importable there, and costs nothing to import.
const libraries = new Map();  // module name -> Promise<blob URL>
const foreigns = new Map();   // module name -> Promise<blob URL> of its foreign.js
const IMPORT = /from "\.\.\/([^"/]+)\/index\.js"/g;
// One module's foreign file may import another's (Hylograph.HATS.Drag takes
// ../Hylograph.HATS.Stage/foreign.js), so foreign files are held by module too.
const FOREIGN = /from "\.\.\/([^"/]+)\/foreign\.js"/g;

async function fetchText(mod, file) {
  const packed = (await basePack())[mod] ?? (await restPack())[mod];
  if (packed) return packed[file === 'index.js' ? 0 : 1];
  const res = await fetch(new URL(`output/${mod}/${file}`, await assetBase()));
  if (!res.ok) throw new Error(`${res.status} for ${file} of the module ${mod}`);
  return res.text();
}

const held = (text) => URL.createObjectURL(new Blob([text], { type: 'text/javascript' }));

function foreign(mod) {
  if (!foreigns.has(mod)) {
    foreigns.set(mod, (async () => held(await resolveImports(await fetchText(mod, 'foreign.js'), {})))());
  }
  return foreigns.get(mod);
}

function library(mod) {
  if (!libraries.has(mod)) {
    libraries.set(mod, (async () => {
      let text = await fetchText(mod, 'index.js');
      if (text.includes('"./foreign.js"')) {
        text = text.replaceAll('"./foreign.js"', JSON.stringify(await foreign(mod)));
      }
      return held(await resolveImports(text, {}));
    })());
  }
  return libraries.get(mod);
}

/** A module's text with each `../X/index.js` and `../X/foreign.js` replaced by where X really is. */
async function resolveImports(text, overrides) {
  const mods = [...new Set([...text.matchAll(IMPORT)].map(m => m[1]))];
  const urls = Object.fromEntries(await Promise.all(
    mods.map(async mod => [mod, overrides[mod] ?? await library(mod)])));
  const foreignMods = [...new Set([...text.matchAll(FOREIGN)].map(m => m[1]))];
  const foreignUrls = Object.fromEntries(await Promise.all(
    foreignMods.map(async mod => [mod, await foreign(mod)])));
  return text.replace(IMPORT, (_, mod) => `from "${urls[mod]}"`)
    .replace(FOREIGN, (_, mod) => `from "${foreignUrls[mod]}"`);
}

async function link(js) {
  for (const url of liveUrls) URL.revokeObjectURL(url);
  liveUrls = [];
  // no source-map trailer: relative to a blob URL it names nothing
  const plain = text => text.replace(/\n\/\/# sourceMappingURL=\S*\s*$/, '\n');
  const userUrl = blobUrl(await resolveImports(plain(js.user), {}));
  const mainUrl = blobUrl(await resolveImports(plain(js.main), { 'Playground.User': userUrl }));
  // For the Render column (RenderView.js): a cell that is a HATS tree or something live is
  // taken from this module, in the page, and drawn by the library modules held here.
  window.__atelierSession = { mainUrl, library };
  // What the execution worker evaluates. A failed import (or a throw while the module
  // initialises) has to reach the page as the worker's own error message. 'loaded' is where
  // the run's own time limit starts.
  return `import(${JSON.stringify(mainUrl)}).then(m => { self.postMessage({ type: 'loaded' }); m.main(); }).catch(e =>
    self.postMessage({ type: 'error', message: String(e && e.stack || e) }));`;
}

export const _compile = (user) => (main) => async () => {
  const up = await start();
  if (!up.ok) return outcome(up, null);
  const r = await send({ type: 'compile', user, main });
  let js = null;
  let linkMs = 0;
  if (r.ok && r.js) {
    const t0 = performance.now();
    try {
      js = await link(r.js);
    } catch (e) {
      return outcome({ errors: [{ code: 'Libraries', filename: null, position: null, message: String(e?.message ?? e) }] }, null);
    }
    linkMs = Math.round(performance.now() - t0);
  }
  setTimeout(restPack, 0);
  // One line that says where the time went: the compiler itself (user, main, types), fetching
  // library interfaces it had not seen yet, or fetching library code the session had not run yet.
  console.debug(`atelier: compiled in ${r.ms} ms ${JSON.stringify(r.timings ?? {})}; ` +
    `${r.interfaces?.fetched ?? 0} interfaces fetched in ${r.interfaces?.fetchMs ?? 0} ms; ` +
    `linked in ${linkMs} ms (${libraries.size} library modules held); ` +
    `compiler start ${up.ms} ms ${JSON.stringify(up.timings ?? {})}`);
  return outcome(r, js);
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
