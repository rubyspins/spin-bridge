# frozen_string_literal: true

require "spin_bridge"

raise "bad version" unless SpinBridge::VERSION.is_a?(String) && !SpinBridge::VERSION.empty?
raise "bad abi" unless SpinBridge::ABI_VERSION == 1
raise "bad types" unless SpinBridge::SUPPORTED_TYPES == ["int32"]

puts "spin_bridge #{SpinBridge::VERSION} (#{RUBY_ENGINE}): ok"
