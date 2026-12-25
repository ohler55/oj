#!/usr/bin/env ruby
# frozen_string_literal: true

$LOAD_PATH << __dir__

require 'helper'
require 'open3'

class GCTest < Minitest::Test
  class Goo
    attr_accessor :x, :child

    def initialize(x, child)
      @x = x
      @child = child
    end

    def to_hash
      { 'json_class' => self.class.to_s, 'x' => x, 'child' => child }
    end

    def self.json_create(h)
      GC.start
      new(h['x'], h['child'])
    end
  end # Goo

  def setup
    @default_options = Oj.default_options
    GC.stress = true
  end

  def teardown
    Oj.default_options = @default_options
    GC.stress = false
  end

  # if no crash then the GC marking is working
  def test_parse_compat_gc
    g = Goo.new(0, nil)
    100.times { |i| g = Goo.new(i, g) }
    json = Oj.dump(g, :mode => :compat)
    Oj.compat_load(json)
  end

  def test_parse_object_gc
    g = Goo.new(0, nil)
    100.times { |i| g = Goo.new(i, g) }
    json = Oj.dump(g, :mode => :object)
    Oj.object_load(json)
  end

  def test_parse_gc
    json = '{"a":"Alpha","b":true,"c":12345,"d":[true,[false,[-123456789,null],3.9676,["Something else.",false],null]],"e":{"zero":null,"one":1,"two":2,"three":[3],"four":[0,1,2,3,4]},"f":null,"h":{"a":{"b":{"c":{"d":{"e":{"f":{"g":null}}}}}}},"i":[[[[[[[null]]]]]]]}'

    (ENV['RUBY_MEMCHECK_RUNNING'] ? 2 : 50).times do
      data = Oj.load(json)
      assert_equal(json, Oj.dump(data))
    end
  end

  def test_load_non_utf8_input_gc
    [['x', Encoding::ASCII_8BIT, [30, 60, 90]], ['é', Encoding::ISO_8859_1, [1000]]].each do |c, enc, sizes|
      sizes.each do |n|
        s = c * n
        json = %({"a":"#{s}","b":#{n}}).encode(enc)
        assert_equal({ 'a' => s, 'b' => n }, Oj.load(json, mode: :compat))
        assert_equal({ 'a' => s, 'b' => n }, Oj.safe_load(StringIO.new(json)))

        bad = %({"a":"#{s}","b":#{n},})
        err = assert_raises(EncodingError) { Oj.load(bad.encode(enc), mode: :compat) }
        assert_includes(err.message, "in '#{bad}")
      end
    end
  end

  def test_load_to_s_input_gc
    values = (1..80).map { |i| "value#{i}" }
    json = Oj.dump({ 'a' => values }, mode: :compat)
    src = Object.new
    src.define_singleton_method(:to_s) { json + '' }
    assert_equal({ 'a' => values }, Oj.load(src, mode: :compat))
  end

  def test_load_stringio_string_gc
    values = (1..80).map { |i| "value#{i}" }
    json = Oj.dump({ 'a' => values }, mode: :compat)
    src = StringIO.new(json)
    src.define_singleton_method(:string) { json + '' }
    assert_equal({ 'a' => values }, Oj.load(src, mode: :compat))
  end

  # The value stack moves to the heap once the nesting is deeper than 64. Only
  # its mark function then keeps the finished value alive while Oj reads the
  # input to the end.
  def test_load_deep_result_from_io_gc
    GC.stress = false
    json = %({"a":#{'[' * 70}1#{']' * 70}})
    [:strict, :null, :compat, :custom, :object, :rails, :wab].each do |mode|
      chunks = [json]
      io = Object.new
      io.define_singleton_method(:read) do |_len|
        chunks.shift || begin
          GC.start
          1000.times { { 'other' => 1 } }
          nil
        end
      end
      assert_equal(Oj.load(json, mode: mode), Oj.load(io, mode: mode), mode)
    end
  end

  def test_dump_non_utf8_string_gc
    s = 'é' * 3000
    expected = Oj.dump({ 'k' => s }, mode: :compat)
    h = { 'k' => s.encode(Encoding::ISO_8859_1) }
    5.times { assert_equal(expected, Oj.dump(h, mode: :compat)) }
  end

  def test_dump_non_utf8_symbol_gc
    s = 'é' * 3000
    expected_compat = Oj.dump({ s.to_sym => 1 }, mode: :compat)
    expected_object = Oj.dump({ s.to_sym => 1 }, mode: :object)
    sym = s.encode(Encoding::ISO_8859_1).to_sym
    5.times do
      assert_equal(expected_compat, Oj.dump({ sym => 1 }, mode: :compat))
      assert_equal(expected_object, Oj.dump({ sym => 1 }, mode: :object))
    end
  end

  # The String that to_s returns is only referenced from C while it is copied.
  # Its buffer is freed, and the output broken, when it is not guarded.
  def test_dump_to_s_string_gc
    obj = Object.new
    obj.define_singleton_method(:to_s) { 'abcdefgh' * 5000 }
    num = BigDecimal("1.#{'2345678' * 5000}")
    [[obj, :compat], [num, :strict], [num, :null], [num, :wab], [num, :rails]].each do |value, mode|
      GC.stress = false
      expected = Oj.dump([value], mode: mode)
      GC.stress = true
      assert_equal(expected, Oj.dump([value], mode: mode), mode)
    end
  end

  def test_dump_to_json_bigdecimal_as_json_odd_gc
    to_json_obj = Object.new
    to_json_obj.define_singleton_method(:to_json) { %("#{'abcdefgh' * 5000}") }

    as_json_obj = Object.new
    as_json_obj.define_singleton_method(:as_json) { self }
    as_json_obj.define_singleton_method(:to_s) { 'abcdefgh' * 5000 }

    num = BigDecimal("1.#{'2345678' * 5000}")

    odd_class = Class.new do
      def raw_json
        %("#{'abcdefgh' * 5000}")
      end
    end
    self.class.const_set(:OddRawGC, odd_class) unless self.class.const_defined?(:OddRawGC, false)
    Oj.register_odd_raw(self.class::OddRawGC, self.class::OddRawGC, :new, :raw_json)
    odd_obj = self.class::OddRawGC.new

    cases = [
      [to_json_obj, { mode: :compat }],
      [to_json_obj, { mode: :custom, use_to_json: true }],
      [as_json_obj, { mode: :custom, use_as_json: true }],
      [num, { mode: :custom }],
      [num, { mode: :object }],
      [odd_obj, { mode: :custom }],
      [odd_obj, { mode: :object }],
    ]

    cases.each do |value, opts|
      GC.stress = false
      expected = Oj.dump([value], opts)
      GC.stress = true
      assert_equal(expected, Oj.dump([value], opts), opts.inspect)
    end
  end

  # The first GC after the trigger runs while the output buffer grows, so the
  # class name moves between being looked up and being written.
  def test_class_name_moved_while_dumping
    skip 'GC compaction is not supported' unless GC.respond_to?(:auto_compact=)

    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    script = <<~'RUBY'
      require 'oj'
      module Names; end
      class Trigger < StandardError
        def message
          $junk.clear
          GC.auto_compact = true
          GC.stress = true
          $message
        end
      end
      GC.disable
      $junk = []
      $message = 'x' * 3880
      classes = Array.new(300) do |i|
        200.times { |j| $junk << "#{'junk' * 50}#{i}-#{j}" }
        Names.const_set("Name#{'abcd' * 50}#{i}", Class.new(Regexp))
      end
      GC.enable
      regexp = classes[200].new('ab')
      trigger = Trigger.new
      opts = {mode: ARGV[0].to_sym, create_additions: true, create_id: 'json_class'}
      json = Oj.dump([trigger, regexp], opts)
      GC.stress = false
      abort(json[-300..]) unless json.include?(regexp.class.name)
    RUBY

    %w[object custom].each do |mode|
      out, status = Open3.capture2e(RbConfig.ruby, '-I', ext, '-I', lib, '-e', script, mode)
      assert_predicate(status, :success?, "#{mode}: #{out}")
    end
  end
end
