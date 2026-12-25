// Atelier without its backend: compile Atelier's own synthesised session (Playground.User +
// Main, as checked in under runtime-workspace/workspaces/main) with the real purs compiler as
// wasm, get per-cell types from the compiler (no purs ide), and run the result.
//   node spike.mjs WASM WORK ATELIER KERNEL
import { readFileSync, writeFileSync, mkdirSync, cpSync, existsSync, readdirSync, statSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { WASI } from 'node:wasi';
import { argv, env } from 'node:process';
import { pathToFileURL } from 'node:url';

const [wasmPath, work, atelier, kernel] = argv.slice(2);
const { fetchPackage, resolve } = await import(pathToFileURL(join(kernel, 'assets-src/registry.js')));

const SET = '88.0.0';
const runtimeDir = join(atelier, 'runtime-workspace/workspaces/main');
const deps = readFileSync(join(runtimeDir, 'spago.yaml'), 'utf8')
  .split('dependencies:')[1].split('\n').map(l => l.match(/^\s+-\s+(\S+)/)?.[1]).filter(Boolean);

const walk = dir => readdirSync(dir).flatMap(f => {
  const p = join(dir, f);
  return statSync(p).isDirectory() ? walk(p) : [p];
});

// 1. packages from the registry (what spago install did)
let t = performance.now();
if (!existsSync(join(work, 'pkgs'))) {
  const todo = await resolve(SET, deps, new Map());
  for (const [name, version] of todo) {
    const { files } = await fetchPackage(name, version);
    for (const [path, data] of Object.entries(files)) {
      mkdirSync(join(work, 'pkgs', dirname(path)), { recursive: true });
      writeFileSync(join(work, 'pkgs', path), data);
    }
  }
  console.log(`fetched ${todo.size} packages (set ${SET}) for ${deps.length} direct deps: ${Math.round(performance.now() - t)} ms`);
}
mkdirSync(join(work, 'atelier/src/Playground'), { recursive: true });
for (const f of ['Runtime.purs', 'Runtime.js']) {
  cpSync(join(runtimeDir, 'src/Playground', f), join(work, 'atelier/src/Playground', f));
}
cpSync(join(runtimeDir, 'src/Playground/User.purs'), join(work, 'atelier/User.purs'));
cpSync(join(runtimeDir, 'src/Main.purs'), join(work, 'atelier/Main.purs'));

// 2. the compiler
const { PWD, ...guestEnv } = env;
const wasi = new WASI({ version: 'preview1', args: ['purs-repl-core'], env: guestEnv,
  preopens: { '.': work }, returnOnExit: true });
t = performance.now();
const instance = await WebAssembly.instantiate(
  await WebAssembly.compile(readFileSync(wasmPath)), wasi.getImportObject());
wasi.initialize(instance);
instance.exports.hs_init(0, 0);
mkdirSync(join(work, 'repl'), { recursive: true });
console.log(`compiler instantiated: ${Math.round(performance.now() - t)} ms`);

const step = req => {
  writeFileSync(join(work, 'repl/request.json'), JSON.stringify(req));
  const t0 = performance.now();
  instance.exports.repl_step();
  const res = JSON.parse(readFileSync(join(work, 'repl/response.json'), 'utf8'));
  res.ms = Math.round(performance.now() - t0);
  return res;
};
const need = (label, r) => {
  console.log(`${label}: ok=${r.ok} ${r.ms} ms`);
  if (!r.ok) { console.log(r.errors ?? r.output); process.exit(1); }
  return r;
};

// 3. dependencies + Playground.Runtime: a full make the first time, cache hits after
const sources = [...walk(join(work, 'pkgs')), ...walk(join(work, 'atelier/src'))]
  .filter(p => p.includes('/src/') && p.endsWith('.purs')).map(p => relative(work, p)).sort();
const loaded = need(`load ${sources.length} library modules`, step({ cmd: 'load', files: sources }));

// 4. Atelier's synthesised pair, as whole modules
const out = join(work, '.psci_modules');
const emit = r => {
  for (const [mn, files] of Object.entries(r.js)) {
    mkdirSync(join(out, mn), { recursive: true });
    for (const [f, text] of Object.entries(files)) writeFileSync(join(out, mn, f), text);
  }
};
emit(need('compile Playground.User', step({ cmd: 'module', file: 'atelier/User.purs' })));
emit(need('compile Main (6 cells)', step({ cmd: 'module', file: 'atelier/Main.purs' })));

// 5. per-cell types from the compiler itself (what the purs ide sidecar did)
const model = need('model Main', step({ cmd: 'model', modules: ['Main', 'Playground.User'] }));
for (const m of model.model.modules) {
  for (const v of m.values ?? []) {
    if (m.name === 'Main' ? v.name.startsWith('cell_') : m.name === 'Playground.User') {
      console.log(`  ${m.name}.${v.name} :: ${v.type}`);
    }
  }
}

// 6. a recompile after an edit (the steady-state cost per keystroke burst)
const edited = readFileSync(join(work, 'atelier/Main.purs'), 'utf8').replace('divSafe 100 5\n', 'divSafe 100 4\n');
writeFileSync(join(work, 'atelier/Main.purs'), edited);
emit(need('recompile Main after editing a cell', step({ cmd: 'module', file: 'atelier/Main.purs' })));

// 7. an error, to see what the frontend's squiggles would be fed
writeFileSync(join(work, 'atelier/Bad.purs'), edited.replace('cell_c1 = divSafe 100 4', 'cell_c1 = divSafe "x" 4').replace('module Main', 'module Bad'));
const bad = step({ cmd: 'module', file: 'atelier/Bad.purs' });
console.log(`type error: ok=${bad.ok} ${bad.ms} ms\n${(bad.errors ?? '').split('\n').slice(0, 12).map(l => '  | ' + l).join('\n')}`);

// 8. run it: the hooks Atelier's Web Worker provides
const emits = [];
await new Promise(async (done) => {
  globalThis.__playground_emit = (id, value) => emits.push([id, value]);
  globalThis.__playground_done = done;
  const main = await import(pathToFileURL(join(out, 'Main/index.js')));
  main.main();
});
for (const [id, value] of emits) console.log(`  emit ${id}: ${typeof value === 'string' ? value : JSON.stringify(value)}`);
console.log(`ran: ${emits.length} cells emitted`);
