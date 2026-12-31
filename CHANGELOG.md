# Changelog

## Unreleased

- Needs Ruby 3.4 or later. Ruby 3.2 has reached the end of its life, and 3.3 does in March 2027.

## [0.1.2] - 2026-12-31

- The gem's files have no `# frozen_string_literal: true`: run Ruby with `--enable-frozen-string-literal` to freeze string literals, as Spinel does.

## [0.1.1] - 2026-12-28

- The code is formatted with [spin-lint](https://github.com/rubyspins/spin-lint). The gem's behavior does not change.

## [0.1.0] - 2026-12-16

- Initial `spin-bridge` gem: declarative `spin-bridge.json` export manifest, C adapter + ES module + `.d.ts` code generation over Spinel `--ext-init`/`--ext-entry` + Emscripten, content-hash staleness checks (`--check`), atomic builds, independent `spin-bridge doctor`, and Solid 2 + Civet/TSX integration templates.
