# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "open3"
require "tmpdir"
require_relative "version"
require_relative "config"
require_relative "codegen"

module SpinBridge
  class BuildError < StandardError; end

  class Compiler
    attr_reader :config, :spinel_root, :emcc

    def initialize(config, spinel_root: ENV["SPINEL_ROOT"], emcc: ENV["EMCC"] || "emcc")
      @config = config
      @spinel_root = spinel_root
      @emcc = emcc
    end

    def source_files
      entry = @config.entry_path
      raise BuildError, "entry file not found: #{entry}" unless File.file?(entry)

      visited = {}
      queue = [File.realpath(entry)]
      root_real = File.realpath(@config.root)
      while (cur = queue.shift)
        next if visited[cur]
        visited[cur] = true
        content = File.read(cur, encoding: "UTF-8")
        content.scan(/^\s*require_relative\s+["']([^"']+)["']/) do |match|
          rel = match[0]
          rel = "#{rel}.rb" unless rel.end_with?(".rb")
          candidate = File.expand_path(rel, File.dirname(cur))
          next unless File.file?(candidate)
          real = File.realpath(candidate)
          next unless real.start_with?("#{root_real}#{File::SEPARATOR}")
          queue << real
        end
      end
      visited.keys.sort
    end

    def input_hashes
      hashes = {}
      root_real = File.realpath(@config.root)
      if @config.config_path && File.file?(@config.config_path)
        rel = relative_to(root_real, File.realpath(@config.config_path))
        hashes[rel] = Digest::SHA256.file(@config.config_path).hexdigest
      end
      source_files.each do |abs|
        rel = relative_to(root_real, abs)
        hashes[rel] = Digest::SHA256.file(abs).hexdigest
      end
      hashes
    end

    def fingerprint(hashes = input_hashes)
      digest = Digest::SHA256.new
      digest.update("spin-bridge:#{VERSION}:abi=#{ABI_VERSION}\n")
      digest.update("name=#{@config.name}\n")
      hashes.keys.sort.each do |k|
        digest.update("#{k}:#{hashes[k]}\n")
      end
      digest.hexdigest[0, 16]
    end

    def output_files
      p = @config.name
      [
        "#{p}.mjs",
        "#{p}.wasm",
        "#{p}.js",
        "#{p}.d.ts",
        "#{p}.manifest.json"
      ]
    end

    def check_freshness
      manifest_path = File.join(@config.out_path, "#{@config.name}.manifest.json")
      return {fresh: false, reasons: ["missing manifest #{manifest_path}"]} unless File.file?(manifest_path)

      missing = output_files.reject { |f| File.file?(File.join(@config.out_path, f)) }
      return {fresh: false, reasons: ["missing outputs: #{missing.join(", ")}"]} unless missing.empty?

      manifest = JSON.parse(File.read(manifest_path, encoding: "UTF-8"))
      current_hashes = input_hashes
      current_fp = fingerprint(current_hashes)
      reasons = []
      if manifest["fingerprint"] != current_fp
        prev = manifest["inputs"] || {}
        changed = []
        (prev.keys | current_hashes.keys).sort.each do |k|
          changed << k if prev[k] != current_hashes[k]
        end
        reasons << (changed.empty? ? "bridge version or config changed" : "changed: #{changed.join(", ")}")
      end
      {fresh: reasons.empty?, reasons: reasons, fingerprint: current_fp}
    rescue JSON::ParserError
      {fresh: false, reasons: ["corrupt manifest #{manifest_path}"]}
    end

    # Builds into an isolated staging directory and atomically publishes outputs.
    # On any compiler error, existing outputs in out_dir remain untouched.
    def build(out: $stdout)
      ensure_toolchain!

      hashes = input_hashes
      fp = fingerprint(hashes)
      p = @config.name
      out_dir = @config.out_path
      FileUtils.mkdir_p(out_dir)

      Dir.mktmpdir("spin-bridge-build") do |tmp|
        gen_c = File.join(tmp, "#{p}_gen.c")
        adapter_c = File.join(tmp, "#{p}_adapter.c")
        stage = File.join(tmp, "stage")
        FileUtils.mkdir_p(stage)

        ext_entries = @config.exports.map(&:ext_entry).join(",")
        spinel_bin = File.join(@spinel_root, "bin", "spinel")
        run_cmd!(
          [
            spinel_bin,
            "--target=wasm32-emscripten",
            "-c",
            "--force",
            "--no-line-map",
            "--ext-init", @config.init_c_name,
            "--ext-entry", ext_entries,
            @config.entry_path,
            "-o", gen_c
          ],
          "spinel"
        )

        File.write(adapter_c, Codegen.c_adapter(@config))

        exported_fns = JSON.generate(Codegen.exported_c_functions(@config))
        em_rt = File.join(@spinel_root, "lib", "wasm32-emscripten", "libspinel_rt.a")
        run_cmd!(
          [
            @emcc,
            "-Os",
            "-Wno-all",
            "-ffunction-sections", "-fdata-sections", "-Wl,--gc-sections",
            "-sSUPPORT_LONGJMP=emscripten",
            "-sMODULARIZE=1",
            "-sEXPORT_ES6=1",
            "-sENVIRONMENT=web,node",
            "-sFILESYSTEM=0",
            "-sNO_EXIT_RUNTIME=1",
            "-sALLOW_MEMORY_GROWTH=1",
            "-sINITIAL_MEMORY=#{@config.initial_memory}",
            "-sSTACK_SIZE=#{@config.stack_size}",
            "-sEXPORTED_FUNCTIONS=#{exported_fns}",
            '-sEXPORTED_RUNTIME_METHODS=["UTF8ToString","HEAP32","ENV"]',
            "-I", File.join(@spinel_root, "lib"),
            "-I", tmp,
            gen_c,
            adapter_c,
            em_rt,
            "-o", File.join(stage, "#{p}.mjs")
          ],
          "emcc"
        )

        File.write(File.join(stage, "#{p}.js"), Codegen.es_module(@config, fingerprint: fp))
        File.write(File.join(stage, "#{p}.d.ts"), Codegen.dts_module(@config))

        manifest = {
          "name" => p,
          "version" => VERSION,
          "abi_version" => ABI_VERSION,
          "fingerprint" => fp,
          "entry" => @config.entry,
          "exports" => @config.exports.map(&:ext_entry),
          "inputs" => hashes
        }
        File.write(File.join(stage, "#{p}.manifest.json"), "#{JSON.pretty_generate(manifest)}\n")

        # Publish atomically per file via temp rename in out_dir, manifest last.
        publish_order = ["#{p}.wasm", "#{p}.mjs", "#{p}.js", "#{p}.d.ts", "#{p}.manifest.json"]
        publish_order.each do |fname|
          src = File.join(stage, fname)
          tmp_dst = File.join(out_dir, ".#{fname}.new.#{Process.pid}")
          final_dst = File.join(out_dir, fname)
          FileUtils.cp(src, tmp_dst)
          File.rename(tmp_dst, final_dst)
        end

        out.puts "spin-bridge: built #{p} (#{fp}) -> #{out_dir}"
        {fingerprint: fp, out_dir: out_dir, files: output_files}
      end
    end

    private

    def ensure_toolchain!
      if @spinel_root.nil? || @spinel_root.empty?
        raise BuildError, "SPINEL_ROOT is not set; run `spin-bridge doctor` for setup instructions"
      end
      spinel_bin = File.join(@spinel_root, "bin", "spinel")
      raise BuildError, "missing #{spinel_bin}; run `spin-bridge doctor`" unless File.executable?(spinel_bin)

      em_rt = File.join(@spinel_root, "lib", "wasm32-emscripten", "libspinel_rt.a")
      unless File.file?(em_rt)
        raise BuildError, "missing #{em_rt}; run: make -C #{@spinel_root} emscripten-rt"
      end
    end

    def run_cmd!(argv, label)
      stdout, stderr, status = Open3.capture3(*argv)
      return if status.success?

      detail = [stderr, stdout].map(&:strip).reject(&:empty?).join("\n")
      raise BuildError, "#{label} failed (exit #{status.exitstatus}):\n#{detail}"
    rescue Errno::ENOENT
      raise BuildError, "#{label} executable not found (#{argv.first}); run `spin-bridge doctor`"
    end

    def relative_to(root_real, abs_real)
      prefix = "#{root_real}#{File::SEPARATOR}"
      abs_real.start_with?(prefix) ? abs_real.delete_prefix(prefix) : abs_real
    end
  end

  def self.build(config_path = "spin-bridge.json", spinel_root: ENV["SPINEL_ROOT"], emcc: ENV["EMCC"] || "emcc", out: $stdout)
    cfg = Config.load(config_path)
    Compiler.new(cfg, spinel_root: spinel_root, emcc: emcc).build(out: out)
  end

  def self.check(config_path = "spin-bridge.json")
    cfg = Config.load(config_path)
    Compiler.new(cfg).check_freshness
  end
end
