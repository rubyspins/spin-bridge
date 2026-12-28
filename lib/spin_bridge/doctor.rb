# frozen_string_literal: true

require "open3"

module SpinBridge
  # Independent Wasm toolchain diagnostics (separate from server-native checks).
  module Doctor
    Check = Struct.new(:name, :ok, :detail, :fix, keyword_init: true)

    module_function

    def run(spinel_root: ENV["SPINEL_ROOT"], emcc: ENV["EMCC"] || "emcc")
      checks = []

      spinel_bin = spinel_root && !spinel_root.empty? ? File.join(spinel_root, "bin", "spinel") : nil
      if spinel_bin && File.executable?(spinel_bin)
        ver, _, st = Open3.capture3(spinel_bin, "--version")
        checks << if st.success?
                    Check.new(name: "spinel", ok: true, detail: ver.lines.first.to_s.strip)
                  else
                    Check.new(name: "spinel", ok: false, detail: "failed to run #{spinel_bin}", fix: "rebuild Spinel at SPINEL_ROOT")
                  end
      else
        checks << Check.new(
          name: "spinel",
          ok: false,
          detail: "SPINEL_ROOT is unset or missing bin/spinel",
          fix: "set SPINEL_ROOT=/path/to/spinel (with bin/spinel built)"
        )
      end

      em_rt = spinel_root && !spinel_root.empty? ? File.join(spinel_root, "lib", "wasm32-emscripten", "libspinel_rt.a") : nil
      if em_rt && File.file?(em_rt)
        checks << Check.new(name: "emscripten-rt", ok: true, detail: em_rt)
      else
        checks << Check.new(
          name: "emscripten-rt",
          ok: false,
          detail: "missing lib/wasm32-emscripten/libspinel_rt.a",
          fix: spinel_root && !spinel_root.empty? ? "run: make -C #{spinel_root} emscripten-rt" : "set SPINEL_ROOT and run: make -C \"$SPINEL_ROOT\" emscripten-rt"
        )
      end

      em_out, _, em_st = Open3.capture3(emcc, "--version")
      checks << if em_st.success?
                  Check.new(name: "emcc", ok: true, detail: em_out.lines.first.to_s.strip)
                else
                  Check.new(name: "emcc", ok: false, detail: "#{emcc} not found",
                    fix: "install Emscripten (e.g. brew install emscripten) or set EMCC")
                end

      checks
    rescue Errno::ENOENT
      checks << Check.new(name: "emcc", ok: false, detail: "#{emcc} not found", fix: "install Emscripten (e.g. brew install emscripten) or set EMCC")
      checks
    end

    def format(checks)
      lines = checks.map do |c|
        tag = c.ok ? "ok     " : "missing"
        line = "  #{tag} #{c.name.ljust(15)} #{c.detail}"
        line += "\n          fix: #{c.fix}" if !c.ok && c.fix
        line
      end
      ok = checks.all?(&:ok)
      lines << (ok ? "spin-bridge doctor: all Wasm checks pass" : "spin-bridge doctor: #{checks.count { |c| !c.ok }} missing")
      [ok, lines.join("\n")]
    end
  end
end
