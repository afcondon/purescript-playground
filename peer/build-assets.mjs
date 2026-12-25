// Build what the wasm peer serves beside the frontend bundle, into frontend/public/purs/:
//
//   purs-repl-core.wasm    the PureScript compiler (0.15.17) as a wasm32-wasi reactor, from
//                          MMesch/jupyterlite-purescript-kernel's release, checksum-pinned
//   browser_wasi_shim/     the WASI implementation the worker runs it on
//   compiler-worker.js     the worker (peer/compiler-worker.js)
//   index.json             package set, modules in dependency order, each module's imports
//   output/<Module>/       externs.cbor (the compiler reads it), index.js and foreign.js (the
//                          page imports them when it runs a session)
//
// The package set is the runtime workspace's: what a session may import here is exactly what
// it may import with the server. Compiling it takes about a minute and is cached in
// peer/.cache/; delete that to rebuild.
//
//   node peer/build-assets.mjs        (Node 24: Node 22's node:wasi crashes on this binary)
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { cpSync, existsSync, mkdirSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { WASI } from 'node:wasi';
import { brotliCompressSync, constants as zlib, gzipSync } from 'node:zlib';
import { fileURLToPath } from 'node:url';

import { fetchPackage, resolve } from './registry.js';

const here = dirname(fileURLToPath(import.meta.url));
const repo = join(here, '..');
const cache = join(here, '.cache');
const target = join(repo, 'frontend/public/purs');
const runtime = join(repo, 'runtime-workspace');

const RELEASE = 'repl-core-0.15.17-13';
const KERNEL = 'MMesch/jupyterlite-purescript-kernel';
const SHIM = '@bjorn3/browser_wasi_shim@0.4.2';
const OUT = '.psci_modules';

if (Number(process.versions.node.split('.')[0]) < 24) {
  console.error(`Node ${process.versions.node}: this needs Node 24 (nix shell nixpkgs#nodejs_24 -c node peer/build-assets.mjs)`);
  process.exit(2);
}

const walk = dir => readdirSync(dir).flatMap(f => {
  const p = join(dir, f);
  return statSync(p).isDirectory() ? walk(p) : [p];
});
const say = (...words) => console.error('•', ...words);

mkdirSync(cache, { recursive: true });

// the compiler
const wasmPath = join(cache, 'purs-repl-core.wasm');
const wantSha = readFileSync(join(here, 'purs-repl-core.wasm.sha256'), 'utf8').split(/\s+/)[0];
if (!existsSync(wasmPath)) {
  say(`fetching the compiler (${KERNEL} ${RELEASE})`);
  execFileSync('gh', ['release', 'download', RELEASE, '-R', KERNEL, '--pattern', 'purs-repl-core.wasm', '--dir', cache, '--clobber'], { stdio: 'inherit' });
}
const haveSha = createHash('sha256').update(readFileSync(wasmPath)).digest('hex');
if (haveSha !== wantSha) throw new Error(`purs-repl-core.wasm is ${haveSha}, expected ${wantSha}`);

// the WASI shim
const shimDir = join(cache, 'shim/package');
if (!existsSync(shimDir)) {
  say(`fetching ${SHIM}`);
  mkdirSync(join(cache, 'shim'), { recursive: true });
  const tgz = execFileSync('npm', ['pack', SHIM, '--silent'], { cwd: join(cache, 'shim') }).toString().trim();
  execFileSync('tar', ['-xzf', tgz], { cwd: join(cache, 'shim') });
}

// the packages a session may import: the runtime workspace's
const setVersion = readFileSync(join(runtime, 'spago.yaml'), 'utf8').match(/registry:\s*(\S+)/)[1];
const deps = readFileSync(join(runtime, 'workspaces/main/spago.yaml'), 'utf8')
  .split('dependencies:')[1].split('\n').map(l => l.match(/^\s+-\s+(\S+)/)?.[1]).filter(Boolean);
const stamp = JSON.stringify({ setVersion, deps, wantSha });
const stampFile = join(cache, 'stamp.json');
const runtimeSrc = join(runtime, 'workspaces/main/src/Playground');

if (!existsSync(stampFile) || readFileSync(stampFile, 'utf8') !== stamp) {
  for (const d of ['pkgs', OUT, 'repl', 'atelier']) rmSync(join(cache, d), { recursive: true, force: true });
  const todo = await resolve(setVersion, deps, new Map());
  for (const [name, version] of todo) {
    const { files } = await fetchPackage(name, version);
    for (const [path, data] of Object.entries(files)) {
      mkdirSync(join(cache, 'pkgs', dirname(path)), { recursive: true });
      writeFileSync(join(cache, 'pkgs', path), data);
    }
  }
  say(`fetched ${todo.size} packages of set ${setVersion}`);
}
// Playground.Runtime is ours and small: always the current one
mkdirSync(join(cache, 'atelier/src/Playground'), { recursive: true });
for (const f of ['Runtime.purs', 'Runtime.js']) cpSync(join(runtimeSrc, f), join(cache, 'atelier/src/Playground', f));

const sources = [...walk(join(cache, 'pkgs')), ...walk(join(cache, 'atelier'))]
  .filter(p => p.includes('/src/') && p.endsWith('.purs')).map(p => relative(cache, p)).sort();

// a make of everything (cache hits when nothing changed)
const { PWD, ...guestEnv } = process.env;
const wasi = new WASI({ version: 'preview1', args: ['purs-repl-core'], env: guestEnv, preopens: { '.': cache }, returnOnExit: true });
const instance = await WebAssembly.instantiate(await WebAssembly.compile(readFileSync(wasmPath)), {
  ...wasi.getImportObject(),
});
wasi.initialize(instance);
instance.exports.hs_init(0, 0);
mkdirSync(join(cache, 'repl'), { recursive: true });
writeFileSync(join(cache, 'repl/request.json'), JSON.stringify({ cmd: 'load', files: sources }));
const t0 = Date.now();
say(`compiling ${sources.length} modules`);
instance.exports.repl_step();
const res = JSON.parse(readFileSync(join(cache, 'repl/response.json'), 'utf8'));
if (!res.ok) throw new Error(`the package set does not compile:\n${res.errors ?? res.output}`);
say(`compiled in ${((Date.now() - t0) / 1000).toFixed(1)} s`);
writeFileSync(stampFile, stamp);

const order = res.modules;
const imports = {};
for (const p of sources) {
  const text = readFileSync(join(cache, p), 'utf8');
  const name = text.match(/^module\s+([A-Z][\w.]*)/m)?.[1];
  if (!name) continue;
  imports[name] = [...text.matchAll(/^import\s+([A-Z][\w]*(?:\.[A-Z][\w]*)*)/gm)]
    .map(m => m[1]).filter(m => m !== 'Prim' && !m.startsWith('Prim.'));
}

// what is served
rmSync(target, { recursive: true, force: true });
mkdirSync(target, { recursive: true });
cpSync(wasmPath, join(target, 'purs-repl-core.wasm'));
cpSync(join(shimDir, 'dist'), join(target, 'browser_wasi_shim'), { recursive: true, filter: src => !src.endsWith('.tsbuildinfo') && !src.endsWith('.d.ts') });
cpSync(join(here, 'compiler-worker.js'), join(target, 'compiler-worker.js'));
let bytes = 0;
for (const mod of order) {
  mkdirSync(join(target, 'output', mod), { recursive: true });
  for (const f of ['externs.cbor', 'index.js', 'foreign.js']) {
    const from = join(cache, OUT, mod, f);
    if (!existsSync(from)) continue;
    if (f === 'index.js') {
      // the source maps are not served: without this, devtools ask for one per module
      writeFileSync(join(target, 'output', mod, f), readFileSync(from, 'utf8').replace(/\n\/\/# sourceMappingURL=\S*\s*$/, '\n'));
    } else cpSync(from, join(target, 'output', mod, f));
    bytes += statSync(from).size;
  }
}
writeFileSync(join(target, 'index.json'), JSON.stringify({ set: setVersion, compiler: RELEASE, order, imports }));

// Precompressed siblings, for servers that hand them out (http-server -g -b, Cloudflare Pages
// compresses by itself). gzip as well as brotli: browsers ask for brotli only over https.
let raw = 0, gz = 0, br = 0;
for (const p of walk(target)) {
  const data = readFileSync(p);
  const g = gzipSync(data, { level: 9 });
  const b = brotliCompressSync(data, { params: { [zlib.BROTLI_PARAM_QUALITY]: 9, [zlib.BROTLI_PARAM_SIZE_HINT]: data.length } });
  writeFileSync(p + '.gz', g);
  writeFileSync(p + '.br', b);
  raw += data.length; gz += g.length; br += b.length;
}
const mb = n => (n / 1e6).toFixed(1);
say(`${order.length} modules -> ${relative(repo, target)}: ${mb(raw)} MB, ${mb(gz)} MB gzip, ${mb(br)} MB brotli`);
