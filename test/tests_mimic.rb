#!/usr/bin/env ruby
# frozen_string_literal: true

# Registered before the tests are loaded so it runs after test-unit has run
# them from its own at_exit. This used to require helper.rb, which loads
# minitest/autorun: minitest then ran first, found no tests and exited, and
# test-unit skipped its run, so this file reported 0 tests.
at_exit do
  # This method was added in Ruby 3.0.0. Calling it this way asks the GC to
  # move objects around, helping to find object movement bugs.
  if defined?(GC.verify_compaction_references) == 'method' && RbConfig::CONFIG['host_os'] !~ /(mingw|mswin)/
    if Gem::Version.new(RUBY_VERSION) >= Gem::Version.new('3.2.0')
      GC.verify_compaction_references(expand_heap: true, toward: :empty)
    else
      GC.verify_compaction_references(double_heap: true, toward: :empty)
    end
  end
end

$LOAD_PATH << __dir__
$LOAD_PATH << File.join(__dir__, 'json_gem')

require 'json_common_interface_test'
require 'json_encoding_test'
require 'json_ext_parser_test'
require 'json_fixtures_test'
require 'json_generator_test'
require 'json_parser_test'
require 'json_string_matching_test'
