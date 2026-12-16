# frozen_string_literal: true

require_relative "lib/spin_bridge/version"

Gem::Specification.new do |spec|
  spec.name = "spin-bridge"
  spec.version = SpinBridge::VERSION
  spec.authors = ["Ruby Spins"]
  spec.summary = "Compile shared Ruby logic via Spinel and Emscripten into typed browser Wasm"
  spec.description = "Zero-dependency Ruby library and CLI that compiles explicitly allowlisted Ruby module methods into a WebAssembly module, typed ES module wrapper, TypeScript declarations, and content-hash freshness manifest. Usable standalone or composed with spin-road and spin-solid."
  spec.license = "MIT"
  spec.homepage = "https://github.com/rubyspins/spin-bridge"
  spec.metadata = {
    "source_code_uri" => spec.homepage,
    "changelog_uri" => "#{spec.homepage}/blob/main/CHANGELOG.md",
    "rubygems_mfa_required" => "true"
  }
  spec.required_ruby_version = ">= 3.2"

  spec.files = [
    "README.md",
    "CHANGELOG.md",
    "LICENSE",
    "spin.toml",
    "spin-bridge.rb",
    "spin_bridge.rb",
    "exe/spin-bridge",
    *Dir.glob("lib/**/*.rb", base: __dir__).sort,
    *Dir.glob("templates/**/*", base: __dir__).select { |p| File.file?(File.join(__dir__, p)) }.sort
  ].uniq
  spec.bindir = "exe"
  spec.executables = ["spin-bridge"]
  spec.require_paths = ["lib"]
end
