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
let target = join(repo, 'frontend/public/purs');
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
const licencesPath = join(cache, 'purs-repl-core.licenses.txt');
if (!existsSync(licencesPath)) {
  execFileSync('gh', ['release', 'download', RELEASE, '-R', KERNEL, '--pattern', 'purs-repl-core.licenses.txt', '--dir', cache, '--clobber'], { stdio: 'inherit' });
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

// The base: the modules every session needs (what a synthesised Main imports, with all they
// import) and those the starters import. A cold visit would otherwise ask for each of them by
// itself, about 700 requests; they go in two files instead (base-externs.bin, base-js.json).
// Everything else stays one file a module and is fetched only by a session that imports it.
const starterImports = [...readFileSync(join(repo, 'frontend/src/Playground/Frontend/Starter.purs'), 'utf8')
  .matchAll(/^import\s+([A-Z][\w]*(?:\.[A-Z][\w]*)*)/gm)].map(m => m[1]);
const baseSet = new Set();
const visit = m => { if (baseSet.has(m) || !(m in imports)) return; baseSet.add(m); imports[m].forEach(visit); };
['Prelude', 'Effect', 'Effect.Aff', 'Effect.Class', 'Data.Array', 'Data.Either', 'Data.Maybe', 'Data.Tuple',
  'Playground.Runtime', ...starterImports].forEach(visit);
const base = order.filter(m => baseSet.has(m));

// What is served. Everything a visit caches goes in a directory named for its content, so a
// host can tell browsers to keep it for good (see `make peer-site`); current.json, which is
// never cached, says which directory that is.
const noMap = text => text.replace(/\n\/\/# sourceMappingURL=\S*\s*$/, '\n');  // the maps are not served
const served = mod => ['externs.cbor', 'index.js', 'foreign.js'].map(f => join(cache, OUT, mod, f)).filter(existsSync);
const digest = createHash('sha256').update(JSON.stringify([4, setVersion, wantSha, SHIM, base]));
digest.update(readFileSync(join(here, 'compiler-worker.js')));
for (const mod of order) for (const p of served(mod)) digest.update(readFileSync(p));
const version = digest.digest('hex').slice(0, 12);
rmSync(target, { recursive: true, force: true });
const site = target;
target = join(site, 'v', version);
mkdirSync(target, { recursive: true });
writeFileSync(join(site, 'current.json'), JSON.stringify({ version, path: `v/${version}/` }));
cpSync(wasmPath, join(target, 'purs-repl-core.wasm'));
cpSync(join(shimDir, 'dist'), join(target, 'browser_wasi_shim'), { recursive: true, filter: src => !src.endsWith('.tsbuildinfo') && !src.endsWith('.d.ts') });
cpSync(join(here, 'compiler-worker.js'), join(target, 'compiler-worker.js'));
for (const mod of order) {
  mkdirSync(join(target, 'output', mod), { recursive: true });
  for (const from of served(mod)) {
    const to = join(target, 'output', mod, from.slice(from.lastIndexOf('/') + 1));
    if (to.endsWith('index.js')) writeFileSync(to, noMap(readFileSync(from, 'utf8')));
    else cpSync(from, to);
  }
}
const read = (mod, f) => existsSync(join(target, 'output', mod, f)) ? readFileSync(join(target, 'output', mod, f)) : null;
// The rest of the library is packed the same way (rest-externs.bin, rest-js.json). The page
// asks for those once it is usable, in the background, so that by the time someone imports a
// module from outside the base it is already there. The files, one a module, stay as the
// fallback.
const rest = order.filter(m => !baseSet.has(m));
const packed = {};
for (const [name, mods] of [['base', base], ['rest', rest]]) {
  const externs = mods.map(mod => read(mod, 'externs.cbor'));
  writeFileSync(join(target, `${name}-externs.bin`), Buffer.concat(externs));
  writeFileSync(join(target, `${name}-js.json`), JSON.stringify(Object.fromEntries(
    mods.map(mod => [mod, [read(mod, 'index.js').toString(), read(mod, 'foreign.js')?.toString() ?? null]]))));
  packed[name] = { modules: mods, externs: externs.map(b => b.length) };
}
writeFileSync(join(target, 'index.json'), JSON.stringify({ set: setVersion, compiler: RELEASE, order, imports, ...packed }));
say(`base: ${base.length} of ${order.length} modules, the rest: ${rest.length}, two files each; version ${version}`);

// What a public copy of this directory has to carry: the licences of everything in it.
const hr = '='.repeat(78);
const notice = [`Third-party licences of what this directory serves.

1. purs-repl-core.wasm: the PureScript compiler's REPL core, built for WebAssembly by
   ${KERNEL} (release ${RELEASE}).
2. PureScript packages of package set ${setVersion}, served compiled (output/).
3. browser_wasi_shim, the WASI implementation the compiler runs on.
4. compiler-worker.js follows ${KERNEL}'s worker.
`];
notice.push(`\n${hr}\n1. purs-repl-core.wasm\n${hr}\n\n` + readFileSync(licencesPath, 'utf8'));
notice.push(`\n${hr}\n2. PureScript packages\n${hr}\n`);
for (const pkg of readdirSync(join(cache, 'pkgs')).sort()) {
  const dir = join(cache, 'pkgs', pkg);
  const licence = existsSync(join(dir, 'purs.json')) ? JSON.parse(readFileSync(join(dir, 'purs.json'), 'utf8')).license : '?';
  const files = readdirSync(dir).filter(f => /^(LICEN[CS]E|COPYING)/i.test(f));
  if (!files.length) {
    // A registry tarball with no licence text (affjax-web, as of set 88.0.0). What it declares
    // is stated; one that declares nothing cannot be served publicly as it stands.
    if (!licence || licence === '?') throw new Error(`${pkg} has neither a licence file nor a declared licence`);
    say(`${pkg} ships no licence file; its manifest declares ${licence}`);
    notice.push(`\n--- ${pkg} (${licence}) ---\n\nThis package's registry tarball carries no licence text. Its manifest (purs.json) declares\n${licence}` +
      (licence === 'Apache-2.0' ? '; the text of the Apache License 2.0 is in section 3 below.' : '.') + '\n');
    continue;
  }
  notice.push(`\n--- ${pkg} (${licence}) ---\n\n` + files.map(f => readFileSync(join(dir, f), 'utf8').trimEnd()).join('\n\n') + '\n');
}
notice.push(`\n${hr}\n3. ${SHIM} (MIT OR Apache-2.0)\n${hr}\n\n` +
  readdirSync(shimDir).filter(f => /^LICEN[CS]E/i.test(f)).map(f => `--- ${f} ---\n` + readFileSync(join(shimDir, f), 'utf8').trimEnd()).join('\n\n') + '\n');
notice.push(`\n${hr}\n4. ${KERNEL} (BSD-3-Clause)\n${hr}\n\n` + readFileSync(join(here, 'LICENSE.jupyterlite-purescript-kernel'), 'utf8'));
writeFileSync(join(site, 'THIRD-PARTY-LICENSES.txt'), notice.join(''));

// Precompressed siblings, for servers that hand them out (http-server -g -b, Cloudflare Pages
// compresses by itself). gzip as well as brotli: browsers ask for brotli only over https.
let raw = 0, gz = 0, br = 0;
for (const p of walk(site)) {
  const data = readFileSync(p);
  const g = gzipSync(data, { level: 9 });
  const b = brotliCompressSync(data, { params: { [zlib.BROTLI_PARAM_QUALITY]: 9, [zlib.BROTLI_PARAM_SIZE_HINT]: data.length } });
  writeFileSync(p + '.gz', g);
  writeFileSync(p + '.br', b);
  raw += data.length; gz += g.length; br += b.length;
}
const mb = n => (n / 1e6).toFixed(1);
say(`${order.length} modules -> ${relative(repo, site)}: ${mb(raw)} MB, ${mb(gz)} MB gzip, ${mb(br)} MB brotli`);
