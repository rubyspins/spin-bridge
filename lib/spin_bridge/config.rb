# frozen_string_literal: true

require "json"
require_relative "version"

module SpinBridge
  class ConfigError < StandardError; end

  ExportSpec = Struct.new(:ruby_module, :ruby_method, :js_name, :args, :returns, :batch, keyword_init: true) do
    def ext_entry
      "#{ruby_module}.#{ruby_method}"
    end

    def spinel_c_symbol
      "sp_#{ruby_module}_s_#{ruby_method}"
    end

    def c_export_name(prefix)
      "#{prefix}_#{ruby_method}"
    end

    def c_batch_export_name(prefix)
      "#{prefix}_batch_#{ruby_method}"
    end

    def js_batch_name
      "batch#{js_name[0].upcase}#{js_name[1..]}"
    end
  end

  class Config
    IDENT_RE = /\A[a-z][a-z0-9_]{0,39}\z/
    MODULE_RE = /\A[A-Z][A-Za-z0-9_]{0,39}\z/
    METHOD_RE = /\A[a-z][a-z0-9_]{0,39}\z/
    JS_NAME_RE = /\A[a-z][A-Za-z0-9_]{0,39}\z/

    attr_reader :root, :config_path, :name, :entry, :out_dir, :exports, :initial_memory, :stack_size

    def self.load(path)
      config_path = File.expand_path(path)
      raise ConfigError, "config file not found: #{config_path}" unless File.file?(config_path)

      raw = JSON.parse(File.read(config_path, encoding: "UTF-8"))
      raise ConfigError, "config must be a JSON object" unless raw.is_a?(Hash)

      new(raw, root: File.dirname(config_path), config_path: config_path)
    rescue JSON::ParserError => e
      raise ConfigError, "invalid JSON in #{path}: #{e.message}"
    end

    def initialize(raw, root:, config_path: nil)
      @root = File.expand_path(root)
      @config_path = config_path

      @name = raw["name"].to_s
      raise ConfigError, "name must match #{IDENT_RE.inspect} (got #{@name.inspect})" unless IDENT_RE.match?(@name)

      @entry = validate_relative_path("entry", raw["entry"])
      @out_dir = validate_relative_path("out_dir", raw["out_dir"] || "dist/bridge")

      @initial_memory = Integer(raw.fetch("initial_memory", 4_194_304))
      @stack_size = Integer(raw.fetch("stack_size", 1_048_576))
      raise ConfigError, "initial_memory must be a positive multiple of 65536" unless @initial_memory > 0 && (@initial_memory % 65_536).zero?
      raise ConfigError, "stack_size must be positive and < initial_memory" unless @stack_size > 0 && @stack_size < @initial_memory

      raw_exports = raw["exports"]
      raise ConfigError, "exports must be a non-empty array" unless raw_exports.is_a?(Array) && !raw_exports.empty?

      seen_js = {}
      seen_ext = {}
      @exports = raw_exports.map do |item|
        spec = parse_export(item)
        raise ConfigError, "duplicate export js_name: #{spec.js_name}" if seen_js[spec.js_name]
        raise ConfigError, "duplicate export ruby method: #{spec.ext_entry}" if seen_ext[spec.ext_entry]
        seen_js[spec.js_name] = true
        seen_ext[spec.ext_entry] = true
        spec
      end
    end

    def entry_path
      File.join(@root, @entry)
    end

    def out_path
      File.join(@root, @out_dir)
    end

    def init_c_name
      "#{@name}_rt_init"
    end

    def camel_name
      @name.split("_").map(&:capitalize).join
    end

    private

    def validate_relative_path(label, value)
      s = value.to_s
      if s.empty? || s.start_with?("/") || s.start_with?("~") || s.include?("\\") || s.split("/").include?("..")
        raise ConfigError, "#{label} must be a safe project-relative path (got #{value.inspect})"
      end
      s
    end

    def parse_export(item)
      raise ConfigError, "each export must be a JSON object" unless item.is_a?(Hash)

      mod = item["module"].to_s
      meth = item["method"].to_s
      raise ConfigError, "export module must match #{MODULE_RE.inspect} (got #{mod.inspect})" unless MODULE_RE.match?(mod)
      raise ConfigError, "export method must match #{METHOD_RE.inspect} (got #{meth.inspect})" unless METHOD_RE.match?(meth)

      js_name = (item["js_name"] || camelize_method(meth)).to_s
      raise ConfigError, "export js_name must match #{JS_NAME_RE.inspect} (got #{js_name.inspect})" unless JS_NAME_RE.match?(js_name)

      raw_args = item["args"]
      raise ConfigError, "export #{mod}.#{meth} args must be an array" unless raw_args.is_a?(Array)
      args = raw_args.map do |arg|
        raise ConfigError, "each arg in #{mod}.#{meth} must be {\"name\": ..., \"type\": ...}" unless arg.is_a?(Hash)
        aname = arg["name"].to_s
        atype = arg["type"].to_s
        raise ConfigError, "arg name must match #{METHOD_RE.inspect} (got #{aname.inspect})" unless METHOD_RE.match?(aname)
        raise ConfigError, "unsupported arg type #{atype.inspect} (supported: #{SUPPORTED_TYPES.join(", ")})" unless SUPPORTED_TYPES.include?(atype)
        {name: aname, type: atype}
      end

      returns = item["returns"].to_s
      raise ConfigError, "unsupported return type #{returns.inspect} (supported: #{SUPPORTED_TYPES.join(", ")})" unless SUPPORTED_TYPES.include?(returns)

      batch = !!item["batch"]
      if batch && args.empty?
        raise ConfigError, "batch export #{mod}.#{meth} requires at least one int32 argument"
      end

      ExportSpec.new(
        ruby_module: mod,
        ruby_method: meth,
        js_name: js_name,
        args: args,
        returns: returns,
        batch: batch
      )
    end

    def camelize_method(meth)
      parts = meth.split("_")
      parts[0] + parts[1..].map(&:capitalize).join
    end
  end
end
