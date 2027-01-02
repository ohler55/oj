#!/usr/bin/env ruby
# frozen_string_literal: true

$LOAD_PATH << __dir__
@oj_dir = File.dirname(File.expand_path(__dir__))
%w(lib ext).each do |dir|
  $LOAD_PATH << File.join(@oj_dir, dir)
end

require 'minitest'
require 'minitest/autorun'
require 'open3'
require 'oj'

class Generator < Minitest::Test

  def test_before
    json = Oj.generate({})
    assert_equal('{}', json)
  end

  # The first call sets up the JSON mimic, which replaces the default options.
  # The options for that call used to be copied before, so the first call did
  # not escape or check Strings the way later calls do.
  def test_first_call_like_later_calls
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~'RUBY')
      require 'oj'
      bad = "\xff\xfe".dup.force_encoding('UTF-8')
      2.times do
        puts(begin
          Oj.generate(bad).inspect
        rescue StandardError => e
          e.class
        end)
      end
    RUBY
    assert_predicate(status, :success?, err)
    assert_equal("JSON::GeneratorError\nJSON::GeneratorError\n", out)
  end

  # Only the first call without options sets up the mimic. A call with
  # options, or a later call, must not replace the default options.
  def test_mimic_setup_only_on_first_call_without_options
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      require 'oj'
      Oj.generate([1], {})
      p Oj.default_options[:mode]
      Oj.generate([1])
      p Oj.default_options[:mode]
      Oj.default_options = { indent: 2 }
      p Oj.generate([1])
    RUBY
    assert_predicate(status, :success?, err)
    assert_equal(":object\n:compat\n\"[\\n  1\\n]\\n\"\n", out)
  end

end
