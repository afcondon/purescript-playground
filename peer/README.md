# The wasm peer

Atelier with no server: the same Halogen frontend, with the PureScript
compiler running in the page as WebAssembly. A static directory is the whole
deployment.

    make peer          # bundle the frontend, build frontend/public/purs/
    make serve-peer    # then open /standalone.html

It is a peer of the server, not a replacement. The server still owns what a
browser cannot do: the Node and BEAM runtimes, the HTTP API for agents, shared
sessions and the conch. `index.html` talks to the server as before;
`standalone.html` (or `?backend=wasm`) selects the compiler in the page.

## How it works

| | with the server | in the page |
|---|---|---|
| synthesis of `Playground.User` + `Main` | `Playground.Synthesize` (shared) | the same module |
| compile | `spago bundle` in a workspace | `purs-repl-core.wasm` in a worker, one module at a time |
| per-cell types, hover types | `purs ide` sidecar | the compiler's own `model` of the modules |
| packages | the runtime workspace | the same set, compiled ahead by `build-assets.mjs` |
| running | one bundled script in a worker | the emitted ES modules, imported in the same worker |
| the session | the server's store | this browser's `localStorage` |

`Playground.Frontend.LocalCompiler` answers with the same `CompileResponse`
the server does, so the shell does not know which it spoke to.

The compiler is the real `purs` 0.15.17, built for wasm32-wasi by
[MMesch/jupyterlite-purescript-kernel](https://github.com/MMesch/jupyterlite-purescript-kernel)
and taken from its release, pinned by checksum
(`purs-repl-core.wasm.sha256`). `compiler-worker.js` follows that project's
worker and `registry.js` is its file (BSD-3-Clause, licence beside this file).

## Measured (headless Chrome, the Mini, 2026-12-25)

- First values on screen about 1 s after navigation from a local server,
  318 requests and 31 MB uncompressed (24.7 MB of it the compiler; it is
  2.7 MB with brotli).
- A compile is 180 to 300 ms for the Monads starters and 700 ms for the
  world-map starter, whose module is 250 countries long.
- Building the assets compiled 541 modules in about 70 s, once. With
  hylograph-selection and hylograph-simulation added (2026-12-26) it is 703
  modules in about 94 s, and 5.3 MB with brotli where it was 4.6 MB.
- The Hylograph starters compile in about 1.4 s (their modules carry data).

## What a visit downloads

Measured 2026-12-26, headless Chrome, cold cache, default starter: 27
requests, 5.4 MB with brotli to first values and 1.0 MB more in the background (the compiler is 2.75 MB of it). Loading either
Hylograph starter afterwards asks for nothing more.

- All 703 modules are served, but one file a module and only when a session
  imports them. They cost a visitor nothing until then.
- The 351 modules every session needs, with those the starters import, go in
  two files (`base-externs.bin` for the compiler, `base-js.json` for the page).
  One file each, it was 699 requests for the same bytes.
- The other 352 modules are packed the same way (`rest-externs.bin`,
  `rest-js.json`, 1.03 MB with brotli together) and fetched in the background
  once the compiler is up and the first compile is done, or at once by a
  session that imports one of them first. Importing a Sankey module after that
  asked for nothing. The per-module files remain as the fallback.
- Everything cacheable is under `purs/v/<version>/`, the version a hash of the
  content. `purs/current.json` names it and is fetched afresh each visit.
  `make peer-site` writes a `_headers` file that lets Cloudflare Pages mark the
  versioned directory immutable.
- The compiler is 23.6 MiB; Cloudflare Pages takes files up to 25 MiB.

## Cells that are Hylograph

A cell whose value is a `Hylograph.HATS.Tree`, or a `Playground.Runtime.Live`
(given the selector of its container, start; return how to stop), cannot
cross from the worker as a value: it is made of functions. The worker reports
only which the cell is. The page then takes `cell_<id>` from the session's
compiled `Main` module and runs it in the Render column with the library
modules of the same module graph (`RenderView.js`, `window.__atelierSession`),
so Hylograph's own interpreter draws it: keys, hover, tooltips, transitions,
simulations.

- What is drawn stays while the next run starts, so an edit is a *change* to
  the picture: a fold with an update transition moves its kept elements.
- `Playground.Runtime.draw` is `rerender` plus running the transitions, for a
  `Live` that draws again when something happens.
- The cell is evaluated a second time, on the main thread, after the worker
  has shown that the module evaluates. What a behaviour does on a click runs
  there with no time limit.
- The server's bundle runs whole in the worker, so in server mode such a cell
  is not drawn.

## Not done

- **Warnings** are not reported; only errors come back.
- **Errors are parsed from the compiler's rendered text**, since the reactor
  does not return them structured. Position and code survive; it is a parser
  of prose all the same.
- **Hover types** come from the compiler's `model` of the loaded modules.
  A class member's type is shown without its class constraint
  (`pure :: a -> f a`). **Completion and type search** have no equivalent
  yet; the reactor has `complete`.
- **Packages are fixed at build time.** The kernel can install from the
  registry in the page; that is not wired in.
- **Libraries are served one file a module**, not bundled.
- Tested in Chrome only.

## Publishing it

    make peer-site     # dist/peer: index.html, the bundle, purs/

`dist/peer` is the whole site: 1270 files, 47 MB before the host's own
compression, largest file the compiler at 24.7 MB (Cloudflare Pages allows
25 MiB a file, which is 26.2 MB; GitHub Pages 100 MB). Every path in it is
relative, and it was tested under a sub-path, as `user.github.io/<repo>/`
would be. It carries `purs/THIRD-PARTY-LICENSES.txt`: the compiler's, every
package's, the WASI shim's. One package in set 88.0.0, `affjax-web`, ships
no licence text; the notice states what its manifest declares.
