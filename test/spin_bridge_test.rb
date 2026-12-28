# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "json"
require "open3"
require "tmpdir"

$LOAD_PATH.unshift(File.expand_path("../lib", __dir__))
require "spin-bridge"
require "spin_bridge"

class SpinBridgeTest < Minitest::Test
  BIN = File.expand_path("../exe/spin-bridge", __dir__)

  def test_require_spellings_and_constants
    assert_equal SpinBridge::VERSION, ::SpinBridge::VERSION
    assert_equal 1, SpinBridge::ABI_VERSION
    assert_equal %w[int32], SpinBridge::SUPPORTED_TYPES
  end

  def test_config_validation_and_traversal_refusal
    Dir.mktmpdir do |tmp|
      bad_path = File.join(tmp, "bad.json")
      File.write(bad_path, JSON.generate(
        "name" => "pricing",
        "entry" => "../secret.rb",
        "exports" => [{ "module" => "Pricing", "method" => "total_cents", "args" => [], "returns" => "int32" }]
      ))
      err = assert_raises(SpinBridge::ConfigError) { SpinBridge::Config.load(bad_path) }
      assert_includes err.message, "safe project-relative path"

      bad_type = File.join(tmp, "bad_type.json")
      File.write(bad_type, JSON.generate(
        "name" => "pricing",
        "entry" => "shared/pricing.rb",
        "exports" => [{ "module" => "Pricing", "method" => "total_cents", "args" => [{ "name" => "x", "type" => "float64" }], "returns" => "int32" }]
      ))
      err2 = assert_raises(SpinBridge::ConfigError) { SpinBridge::Config.load(bad_type) }
      assert_includes err2.message, "unsupported arg type"
    end
  end

  def test_codegen_c_es_and_dts
    cfg = SpinBridge::Config.new(
      {
        "name" => "pricing",
        "entry" => "shared/pricing.rb",
        "out_dir" => "dist/bridge",
        "exports" => [
          {
            "module" => "Pricing",
            "method" => "total_cents",
            "args" => [{ "name" => "seats", "type" => "int32" }, { "name" => "unit_cents", "type" => "int32" }],
            "returns" => "int32",
            "batch" => true
          }
        ]
      },
      root: "/tmp"
    )

    c = SpinBridge::Codegen.c_adapter(cfg)
    assert_includes c, "sp_Pricing_s_total_cents"
    assert_includes c, "pricing_rt_init_try"
    assert_includes c, "int32_t pricing_total_cents(int32_t a_seats, int32_t a_unit_cents)"
    assert_includes c, "int32_t pricing_batch_total_cents("

    es = SpinBridge::Codegen.es_module(cfg, fingerprint: "deadbeef12345678")
    assert_includes es, 'import createModule from "./pricing.mjs";'
    assert_includes es, "export async function loadPricingBridge("
    assert_includes es, "batchTotalCents(seatsArr, unitCentsArr)"
    assert_includes es, "SPINEL_GC_SLAB = \"0\""
    assert_includes es, "import.meta.hot.dispose"

    dts = SpinBridge::Codegen.dts_module(cfg)
    assert_includes dts, "export interface PricingBridge"
    assert_includes dts, "totalCents(seats: number, unitCents: number): number;"
    assert_includes dts, "batchTotalCents(seatsArr: Int32Array, unitCentsArr: Int32Array): Int32Array;"
  end

  def test_cli_init_dry_run_and_collision
    Dir.mktmpdir do |tmp|
      out, err, st = Open3.capture3("ruby", BIN, "init", tmp, "--dry-run")
      assert_equal 0, st.exitstatus, err
      assert_includes out, "would create"
      refute File.exist?(File.join(tmp, "spin-bridge.json"))

      _, err2, st2 = Open3.capture3("ruby", BIN, "init", tmp)
      assert_equal 0, st2.exitstatus, err2
      assert File.file?(File.join(tmp, "spin-bridge.json"))
      assert File.file?(File.join(tmp, "shared/pricing.rb"))

      _, err3, st3 = Open3.capture3("ruby", BIN, "init", tmp)
      assert_equal 1, st3.exitstatus
      assert_includes err3, "refusing to overwrite"
    end
  end

  def test_doctor_reports_missing_toolchain_cleanly
    checks = SpinBridge::Doctor.run(spinel_root: "/nonexistent/spinel", emcc: "nonexistent-emcc-bin")
    ok, text = SpinBridge::Doctor.format(checks)
    refute ok
    assert_includes text, "missing spinel"
    assert_includes text, "missing emscripten-rt"
    assert_includes text, "missing emcc"
  end

  def test_end_to_end_build_check_staleness_rollback_and_node_execution
    spinel_root = ENV["SPINEL_ROOT"]
    skip "SPINEL_ROOT with emscripten-rt not set" unless spinel_root && File.file?(File.join(spinel_root, "lib/wasm32-emscripten/libspinel_rt.a"))
    _, _, em_st = begin
      Open3.capture3("emcc", "--version")
    rescue StandardError
      [nil, nil, nil]
    end
    skip "emcc not installed" unless em_st&.success?

    Dir.mktmpdir do |tmp|
      spaced = File.join(tmp, "my app")
      FileUtils.mkdir_p(spaced)

      _, err, st = Open3.capture3("ruby", BIN, "init", spaced)
      assert_equal 0, st.exitstatus, err

      cfg_path = File.join(spaced, "spin-bridge.json")

      # Before build: --check reports stale (exit 1)
      _, stale_err, stale_st = Open3.capture3("ruby", BIN, "build", cfg_path, "--check")
      assert_equal 1, stale_st.exitstatus
      assert_includes stale_err, "stale"

      # Full build
      out, b_err, b_st = Open3.capture3("ruby", BIN, "build", cfg_path)
      assert_equal 0, b_st.exitstatus, b_err
      assert_includes out, "spin-bridge: built pricing"

      bridge_dir = File.join(spaced, "frontend/src/bridge")
      %w[pricing.wasm pricing.mjs pricing.js pricing.d.ts pricing.manifest.json].each do |f|
        assert File.file?(File.join(bridge_dir, f)), "missing output #{f}"
      end

      # Fresh after build
      c_out, c_err, c_st = Open3.capture3("ruby", BIN, "build", cfg_path, "--check")
      assert_equal 0, c_st.exitstatus, c_err
      assert_includes c_out, "outputs are current"

      # Execute generated ES module in Node (concurrent deduplication, scalar, batch, error, 10k calls, dispose)
      js_url = "file://#{File.join(bridge_dir, "pricing.js").gsub(" ", "%20")}"
      node_script = <<~JS
        import { loadPricingBridge, disposePricingBridge } from #{js_url.inspect};
        const [a, b] = await Promise.all([loadPricingBridge(), loadPricingBridge()]);
        if (a !== b) throw new Error("concurrent loads were not deduplicated");
        if (a.totalCents(12, 500) !== 5400) throw new Error("12@500 != 5400");
        if (a.discountCents(12, 500) !== 600) throw new Error("discount 12@500 != 600");
        if (a.totalCents(11, 333) !== 3296) throw new Error("11@333 != 3296");
        let caught = null;
        try { a.totalCents(-1, 500); } catch (e) { caught = e.name; }
        if (caught !== "ArgumentError") throw new Error("expected ArgumentError, got " + caught);
        let caughtRange = null;
        try { a.totalCents(100001, 500); } catch (e) { caughtRange = e.name; }
        if (caughtRange !== "RangeError") throw new Error("expected RangeError, got " + caughtRange);
        const batch = a.batchTotalCents(Int32Array.from([0, 9, 10, 12]), Int32Array.from([500, 500, 500, 500]));
        if (batch.join(",") !== "0,4500,4500,5400") throw new Error("batch mismatch: " + batch.join(","));
        const mem0 = a.memoryBytes();
        for (let i = 0; i < 10000; i++) a.totalCents(i % 25, 333);
        if (a.memoryBytes() !== mem0) throw new Error("memory grew during 10k calls");
        disposePricingBridge();
        let disposedErr = false;
        try { a.totalCents(1, 100); } catch { disposedErr = true; }
        if (!disposedErr) throw new Error("expected disposed bridge to throw");
        console.log("node_ok");
      JS
      n_out, n_err, n_st = Open3.capture3("node", "--input-type=module", "-e", node_script)
      assert_equal 0, n_st.exitstatus, n_err
      assert_equal "node_ok\n", n_out

      # Edit shared/pricing.rb -> --check detects staleness naming the file
      pricing_rb = File.join(spaced, "shared/pricing.rb")
      orig_rb = File.read(pricing_rb)
      prev_wasm = File.binread(File.join(bridge_dir, "pricing.wasm"))

      File.write(pricing_rb, "#{orig_rb}\n# comment change\n")
      _, st_err, st_st = Open3.capture3("ruby", BIN, "build", cfg_path, "--check")
      assert_equal 1, st_st.exitstatus
      assert_includes st_err, "shared/pricing.rb"

      # Broken syntax -> build fails cleanly AND preserves previous good pricing.wasm
      File.write(pricing_rb, "module Pricing\n  def self.total_cents(\n")
      _, fail_err, fail_st = Open3.capture3("ruby", BIN, "build", cfg_path)
      assert_equal 1, fail_st.exitstatus
      assert_includes fail_err, "spinel failed"
      assert_equal prev_wasm, File.binread(File.join(bridge_dir, "pricing.wasm"))
    end
  end
end
