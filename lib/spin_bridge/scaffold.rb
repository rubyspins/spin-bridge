# frozen_string_literal: true

require "fileutils"

module SpinBridge
  module Scaffold
    TEMPLATES_ROOT = File.expand_path("../../templates", __dir__)
    SHARED_DIR = File.join(TEMPLATES_ROOT, "shared")
    SOLID_DIR = File.join(TEMPLATES_ROOT, "solid")

    module_function

    def init(dir = Dir.pwd, dry_run: false, out: $stdout)
      dest = File.expand_path(dir)
      raise ArgumentError, "no such directory: #{dir}" unless File.directory?(dest)

      entries = [
        {path: "shared/pricing.rb", source: File.join(SHARED_DIR, "pricing.rb")},
        {path: "spin-bridge.json", source: File.join(SHARED_DIR, "spin-bridge.json")}
      ]

      collisions = entries.select { |e| File.exist?(File.join(dest, e[:path])) }
      unless collisions.empty?
        raise ArgumentError, "refusing to overwrite existing files: #{collisions.map { |e| e[:path] }.join(", ")}"
      end

      out.puts "#{dry_run ? "would create" : "create"} spin-bridge files in #{dest}"
      entries.each { |e| out.puts "  #{e[:path]}" }
      return dest if dry_run

      entries.each do |e|
        target = File.join(dest, e[:path])
        FileUtils.mkdir_p(File.dirname(target))
        File.write(target, File.read(e[:source], encoding: "UTF-8"))
      end
      out.puts "next: spin-bridge doctor && spin-bridge build"
      dest
    end
  end

  # Optional addon entries for composing spin-bridge with spin-road / spin-solid
  # (zero runtime dependency on either gem).
  module RoadAddon
    module_function

    def shared_entries
      [
        {path: "shared/pricing.rb", source: File.join(Scaffold::SHARED_DIR, "pricing.rb"), verbatim: true},
        {path: "spin-bridge.json", source: File.join(Scaffold::SHARED_DIR, "spin-bridge.json"), verbatim: false}
      ]
    end

    def solid_entries
      [
        {path: "frontend/src/components/PricingDemo.civet", source: File.join(Scaffold::SOLID_DIR, "PricingDemo.civet"), verbatim: true},
        {path: "frontend/tests/fixtures/PricingTsxConsumer.tsx", source: File.join(Scaffold::SOLID_DIR, "PricingTsxConsumer.tsx"), verbatim: true}
      ]
    end
  end

  def self.init(dir = Dir.pwd, dry_run: false, out: $stdout)
    Scaffold.init(dir, dry_run: dry_run, out: out)
  end
end
