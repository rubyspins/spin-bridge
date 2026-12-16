# frozen_string_literal: true

require_relative "spin_bridge/version"

if RUBY_ENGINE != "spinel"
  require_relative "spin_bridge/config"
  require_relative "spin_bridge/codegen"
  require_relative "spin_bridge/doctor"
  require_relative "spin_bridge/compiler"
  require_relative "spin_bridge/scaffold"
end
