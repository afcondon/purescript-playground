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
- Building the assets compiles 541 modules in about 70 s, once.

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
