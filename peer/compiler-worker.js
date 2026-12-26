// The compiler, in the page: purs-repl-core.wasm (the PureScript compiler's REPL core as a
// wasm32-wasi reactor, from MMesch/jupyterlite-purescript-kernel) on browser_wasi_shim. One
// instance lives as long as the worker, so loaded interfaces stay in memory.
//
// It does what the server's adapter and purs ide sidecar did for one session: compile the two
// synthesised modules (Playground.User, then Main), and report each cell's type.
//
//   {id, type: 'init'}                 -> {id, ok, set, modules, timings}
//   {id, type: 'compile', user, main}  -> {id, ok, errors, warnings, js: {user, main} | null,
//                                          types: [{id, signature}], timings}
//   {id, type: 'typeOf', name}         -> {id, ok, hits: [{identifier, moduleName, typeSignature}]}
//                                          (what the server's /ide/type answers for a hover)
//
// Errors are {code, filename, position: {startLine, startColumn, endLine, endColumn} | null,
// message}: the shape the server's CompileError has.
//
// The FS handling (Stat, TimedFile, lookup) and the on-demand loading of interfaces follow the
// kernel's assets-src/worker.js (BSD-3-Clause, see peer/LICENSE.jupyterlite-purescript-kernel).
import { WASI, File, Directory, OpenFile, ConsoleStdout, PreopenDirectory } from './browser_wasi_shim/index.js';

const OUT = '.psci_modules';
const USER_FILE = 'src/Playground/User.purs';
const MAIN_FILE = 'src/Main.purs';

// The shim's files all have time 0 and its Filestat writes the times at the wrong offsets; a
// rewritten source needs a real mtime, in the WASI layout.
class Stat {
  constructor(s, time) {
    Object.assign(this, s);
    this.atim = this.mtim = this.ctim = time;
  }
  write_bytes(view, ptr) {
    view.setBigUint64(ptr, this.dev, true);
    view.setBigUint64(ptr + 8, this.ino, true);
    view.setUint8(ptr + 16, this.filetype);
    view.setBigUint64(ptr + 24, this.nlink, true);
    view.setBigUint64(ptr + 32, this.size, true);
    view.setBigUint64(ptr + 40, this.atim, true);
    view.setBigUint64(ptr + 48, this.mtim, true);
    view.setBigUint64(ptr + 56, this.ctim, true);
  }
}
class TimedFile extends File {
  constructor(data, time) {
    super(data);
    this.time = time;
  }
  stat() {
    return new Stat(super.stat(), this.time);
  }
}

let repl;                  // exports of the compiler instance
let root;                  // the FS root
let order = [];            // library modules in dependency order
let imports = {};          // library module -> modules it imports
let setVersion;
const loaded = new Set();  // library modules whose interfaces the compiler has
const held = new Set();    // library modules whose interface file is in the FS (loaded or not)
const unindexed = new Set();       // loaded library modules not yet in `names`
const names = new Map();           // identifier -> [{moduleName, typeSignature}] over the libraries
let sessionImports = [];           // what the last compiled session imports, for ranking hits
const stdout = [];
const spent = { fetchMs: 0, fetched: 0 };  // interfaces fetched during the current request

function lookup(path, create) {
  const parts = path.split('/');
  let dir = root;
  for (const p of parts.slice(0, -1)) {
    let next = dir.get(p);
    if (!next) {
      if (!create) return undefined;
      next = new Directory(new Map());
      dir.set(p, next);
    }
    dir = next.contents;
  }
  return { dir, name: parts.at(-1) };
}
const writeFile = (path, data) => {
  const { dir, name } = lookup(path, true);
  dir.set(name, new File(data));
};
const writeSource = (path, text) => {
  const { dir, name } = lookup(path, true);
  dir.set(name, new TimedFile(new TextEncoder().encode(text), BigInt(Date.now()) * 1_000_000n));
};
const readText = path => {
  const r = lookup(path, false);
  const f = r?.dir.get(r.name);
  return f?.data ? new TextDecoder().decode(f.data) : undefined;
};

function step(req) {
  writeFile('repl/request.json', new TextEncoder().encode(JSON.stringify(req)));
  stdout.length = 0;
  repl.repl_step();
  return JSON.parse(readText('repl/response.json'));
}

const importsOf = text =>
  [...text.matchAll(/^\s*import\s+([A-Z][\w]*(?:\.[A-Z][\w]*)*)/gm)].map(m => m[1]);

/** Put a pack of interfaces (build-assets.mjs: base-externs.bin, rest-externs.bin) in the FS. */
function unpack(buffer, { modules, externs }) {
  let at = 0;
  modules.forEach((m, i) => {
    writeFile(`${OUT}/${m}/externs.cbor`, new Uint8Array(buffer, at, externs[i]));
    at += externs[i];
    held.add(m);
  });
}

// The interfaces outside the base, in one file. Asked for once: in the background when the
// compiler is up, or at once by a session that imports one of them first.
let restIndex = null;
let rest = null;
const fetchRest = () => rest ??= fetch(new URL('rest-externs.bin', import.meta.url))
  .then(res => { if (!res.ok) throw new Error(String(res.status)); return res.arrayBuffer(); })
  .then(buffer => unpack(buffer, restIndex))
  .catch(() => {});  // the files, one a module, are still there

/** Fetch and load the interfaces of these library modules and all they import. */
async function ensure(modules) {
  const todo = new Set();
  const visit = m => {
    if (loaded.has(m) || todo.has(m) || !(m in imports)) return;
    todo.add(m);
    for (const dep of imports[m]) visit(dep);
  };
  for (const m of modules) visit(m);
  if (!todo.size) return { ok: true, fetched: 0 };
  const t0 = performance.now();
  if ([...todo].some(m => !held.has(m)) && restIndex) await fetchRest();
  await Promise.all([...todo].filter(m => !held.has(m)).map(async m => {
    const res = await fetch(new URL(`output/${m}/externs.cbor`, import.meta.url));
    if (!res.ok) throw new Error(`${res.status} for the interface of ${m}`);
    writeFile(`${OUT}/${m}/externs.cbor`, new Uint8Array(await res.arrayBuffer()));
  }));
  spent.fetchMs += Math.round(performance.now() - t0);
  spent.fetched += [...todo].filter(m => !held.has(m)).length;
  for (const m of todo) held.add(m);
  const r = step({ cmd: 'loadExterns', modules: order.filter(m => todo.has(m)) });
  if (r.ok) for (const m of todo) { loaded.add(m); unindexed.add(m); }
  return { ...r, fetched: todo.size };
}

async function init() {
  const timings = {};
  let t = performance.now();
  const lap = name => { const now = performance.now(); timings[name] = Math.round(now - t); t = now; };
  // base-externs.bin: the interfaces every session needs and the starters', end to end, in
  // the order and with the lengths index.json gives. One request where there were hundreds.
  const [wasm, index, baseExterns] = await Promise.all([
    WebAssembly.compileStreaming(fetch(new URL('purs-repl-core.wasm', import.meta.url))),
    fetch(new URL('index.json', import.meta.url)).then(r => r.json()),
    fetch(new URL('base-externs.bin', import.meta.url)).then(r => r.arrayBuffer()),
  ]);
  lap('download');
  ({ order, imports } = index);
  setVersion = index.set;
  root = new Map();
  writeFile('repl/.keep', new Uint8Array());
  const out = ConsoleStdout.lineBuffered(line => { if (!line.startsWith('@progress')) stdout.push(line); });
  const fds = [new OpenFile(new File([])), out, out, new PreopenDirectory('.', root)];
  const wasi = new WASI(['purs-repl-core'], [], fds, { debug: false });
  const instance = await WebAssembly.instantiate(wasm, { wasi_snapshot_preview1: wasi.wasiImport });
  wasi.initialize(instance);
  repl = instance.exports;
  repl.hs_init(0, 0);
  unpack(baseExterns, index.base);
  restIndex = index.rest ?? null;
  lap('instantiate');
  // what every synthesised Main imports
  const r = await ensure(['Prelude', 'Effect', 'Effect.Aff', 'Effect.Class', 'Data.Array', 'Data.Either',
    'Data.Maybe', 'Data.Tuple', 'Playground.Runtime']);
  lap('interfaces');
  if (restIndex) setTimeout(fetchRest, 0);
  return { ok: r.ok, errors: r.ok ? [] : [internal(r.errors ?? r.output)], set: setVersion, modules: order.length, loaded: loaded.size, timings };
}

const internal = message => ({ code: 'Compiler', filename: null, position: null, message: String(message) });

/** The compiler's rendered errors, as the structured ones the frontend places in its editors. */
function parseErrors(text) {
  const clean = String(text ?? '').replace(/\u001b\[[0-9;]*m/g, '');
  const chunks = clean.split(/^(?:Error|Warning) (?:found|\d+ of \d+):\s*$/m).map(c => c.trim()).filter(Boolean);
  return (chunks.length ? chunks : [clean.trim()]).filter(Boolean).map(chunk => {
    const at = chunk.match(/^\s*at (\S+):(\d+):(\d+) - (\d+):(\d+)/m);
    const code = chunk.match(/documentation\/blob\/master\/errors\/(\w+)\.md/)?.[1] ?? 'Error';
    const lines = chunk.split('\n')
      .filter(l => !/^\s*in module \S+\s*$/.test(l) && !/^\s*at \S+:\d+:\d+ - \d+:\d+/.test(l));
    const see = lines.findIndex(l => /^\s*See https:\/\/github\.com\/purescript\/documentation/.test(l));
    const body = (see >= 0 ? lines.slice(0, see) : lines);
    const indent = Math.min(...body.filter(l => l.trim()).map(l => l.match(/^ */)[0].length), 99);
    const message = body.map(l => l.slice(Math.min(indent, l.length))).join('\n').trim();
    return {
      code,
      filename: at?.[1] ?? null,
      position: at ? { startLine: +at[2], startColumn: +at[3], endLine: +at[4], endColumn: +at[5] } : null,
      message,
    };
  });
}

/** A module, with the library modules it imports loaded first; one it names that is not
 *  loaded yet (through a re-export, say) is loaded and the module tried again. */
async function compileModule(file, text) {
  writeSource(file, text);
  await ensure(importsOf(text));
  let r = step({ cmd: 'module', file, foreign: null });
  for (let tries = 0; !r.ok && tries < 3; tries++) {
    const missing = [...String(r.errors ?? '').replace(/\u001b\[[0-9;]*m/g, '').matchAll(/Unknown module ([A-Z][\w.]*)/g)]
      .map(m => m[1]).filter(m => m in imports && !loaded.has(m));
    if (!missing.length || !(await ensure(missing)).ok) break;
    r = step({ cmd: 'module', file, foreign: null });
  }
  return r;
}

/** Every name a module's model gives a type to: values, class members, constructors. */
function signaturesOf(m) {
  const out = [];
  for (const v of m.values ?? []) out.push([v.name, v.type]);
  for (const c of m.classes ?? []) for (const member of c.members ?? []) out.push([member.name, member.type]);
  for (const t of m.types ?? []) {
    const result = [t.name, ...(t.params ?? [])].join(' ');
    for (const c of t.constructors ?? []) {
      const fields = (c.fields ?? []).map(f => (/\s/.test(f) ? `(${f})` : f));
      out.push([c.name, [...fields, result].join(' -> ')]);
    }
  }
  return out;
}

/** The type of a name: the session's own first, then libraries the session imports, then any
 *  library loaded so far. */
function typeOf({ name }) {
  if (unindexed.size) {
    const r = step({ cmd: 'model', modules: [...unindexed] });
    if (r.ok) {
      for (const m of r.model.modules) {
        for (const [n, typeSignature] of signaturesOf(m)) {
          if (!names.has(n)) names.set(n, []);
          names.get(n).push({ moduleName: m.name, typeSignature });
        }
      }
      unindexed.clear();
    }
  }
  const hits = [];
  const session = step({ cmd: 'model', modules: ['Main', 'Playground.User'] });
  if (session.ok) {
    for (const m of session.model.modules) {
      if (m.name !== 'Main' && m.name !== 'Playground.User') continue;
      for (const [n, typeSignature] of signaturesOf(m)) if (n === name) hits.push({ identifier: name, moduleName: m.name, typeSignature });
    }
  }
  const rank = h => { const i = sessionImports.indexOf(h.moduleName); return i < 0 ? sessionImports.length : i; };
  const library = (names.get(name) ?? []).map(h => ({ identifier: name, ...h })).sort((a, b) => rank(a) - rank(b));
  return { ok: true, hits: [...hits, ...library] };
}

async function compile({ user, main }) {
  sessionImports = [...new Set([...importsOf(user), ...importsOf(main)])];
  const timings = {};
  let t = performance.now();
  const lap = name => { const now = performance.now(); timings[name] = Math.round(now - t); t = now; };
  const failed = r => ({ ok: false, errors: parseErrors(r.errors ?? r.output), warnings: [], js: null, types: [], timings });

  const u = await compileModule(USER_FILE, user);
  lap('user');
  if (!u.ok) return failed(u);
  const m = await compileModule(MAIN_FILE, main);
  lap('main');
  if (!m.ok) return failed(m);

  const model = step({ cmd: 'model', modules: ['Main'] });
  lap('types');
  const values = model.ok ? (model.model.modules.find(x => x.name === 'Main')?.values ?? []) : [];
  const types = values.filter(v => v.name.startsWith('cell_'))
    .map(v => ({ id: v.name.slice('cell_'.length), signature: v.type }));
  return {
    ok: true,
    errors: [],
    warnings: [],
    js: { user: u.js['Playground.User']['index.js'], main: m.js['Main']['index.js'] },
    types,
    timings,
  };
}

// one request at a time: the compiler is one instance with one request file
let queue = Promise.resolve();
onmessage = ({ data }) => {
  queue = queue.then(async () => {
    const t0 = performance.now();
    spent.fetchMs = 0; spent.fetched = 0;
    try {
      const result = data.type === 'init' ? await init()
        : data.type === 'compile' ? await compile(data)
        : data.type === 'typeOf' ? typeOf(data)
        : { ok: false, errors: [internal(`unknown request ${data.type}`)] };
      postMessage({ id: data.id, ...result, ms: Math.round(performance.now() - t0), interfaces: { ...spent } });
    } catch (e) {
      postMessage({ id: data.id, ok: false, errors: [internal(e?.stack ?? e)], warnings: [], js: null, types: [], ms: Math.round(performance.now() - t0) });
    }
  });
};
