# spin-bridge

A lightweight, zero-dependency Ruby gem that compiles explicitly allowlisted Ruby business logic (`Ruby -> Spinel -> C -> Emscripten -> WebAssembly`) into:

- `<name>.wasm` + `<name>.mjs` (Emscripten ES module with `SPINEL_GC_SLAB=0` and `NO_EXIT_RUNTIME=1`)
- `<name>.js` (async one-time loader, concurrent load deduplication, synchronous calls, strict `int32` bounds checks, typed `SpinBridgeError`, and Vite HMR `dispose()`)
- `<name>.d.ts` (strict TypeScript declarations)
- `<name>.manifest.json` (SHA-256 input fingerprint for `spin-bridge build --check`)

Use `spin-bridge` standalone in any project, or compose it with [`spin-road`](https://github.com/rubyspins/spin-road) and [`spin-solid`](https://github.com/rubyspins/spin-solid) without adding Wasm dependencies to ordinary apps.

## Install

```sh
gem install spin-bridge
```

## Quick start

```sh
spin-bridge init
spin-bridge doctor
SPINEL_ROOT=/path/to/spinel spin-bridge build
spin-bridge build --check
```

Make sure Emscripten runtime archives are built once in your Spinel checkout:

```sh
make -C "$SPINEL_ROOT" emscripten-rt
```

## Manifest (`spin-bridge.json`)

```json
{
  "name": "pricing",
  "entry": "shared/pricing.rb",
  "out_dir": "frontend/src/bridge",
  "exports": [
    {
      "module": "Pricing",
      "method": "total_cents",
      "js_name": "totalCents",
      "args": [
        { "name": "seats", "type": "int32" },
        { "name": "unit_cents", "type": "int32" }
      ],
      "returns": "int32",
      "batch": true
    }
  ]
}
```

Only allowlisted methods declared in `exports` are compiled into the C export adapter. Ruby exceptions (`ArgumentError`, `RangeError`, etc.) are caught via Spinel's `*_rt_init_try` and surfaced as `SpinBridgeError` without trapping Wasm.

## Using the generated ES module

```ts
import { loadPricingBridge } from "./bridge/pricing.js";

const bridge = await loadPricingBridge();
const total = bridge.totalCents(12, 500); // 5400
```

Always treat client Wasm calculations as previews and recompute authoritative results on the server using the same `shared/*.rb` file.

## Verification

```sh
SPINEL_ROOT=/path/to/spinel bin/check
```

`rdoc --server` previews the API reference at http://localhost:4000 (RDoc 8.1 or later). The released one is at https://rubyspins.org/api/spin-bridge/.
