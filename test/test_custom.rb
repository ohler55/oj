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
require 'stringio'
require 'date'
require 'bigdecimal'
require 'oj'

class CustomJuice < Minitest::Test

  module TestModule
  end

  class RangeSub < Range
  end

  class Nest
    def initialize(v)
      @v = v
    end
  end

  class NestStruct < Struct.new(:v)
  end

  class Rex
    attr_accessor :s

    def self.json_create(s)
      new(s)
    end

    def initialize(s)
      @s = s
    end
  end # Rex

  class Jeez
    attr_accessor :x, :y, :_z

    def initialize(x, y)
      @x = x
      @y = y
      @_z = x.to_s
    end

    def ==(o)
      self.class == o.class && @x == o.x && @y = o.y
    end

    def to_json(*_args)
      %|{"xx":#{@x},"yy":#{y}}|
    end

    def raw_json(_depth, _indent)
      %|{"xxx":#{@x},"yyy":#{y}}|
    end

    def as_json(*_args)
      {'a' => @x, :b => @y }
    end

    def to_hash
      {'b' => @x, 'n' => @y }
    end
  end

  class AsJson
    attr_accessor :x, :y

    def initialize(x, y)
      @x = x
      @y = y
    end

    def ==(o)
      self.class == o.class && @x == o.x && @y = o.y
    end

    def as_json(*_args)
      {'a' => @x, :b => @y }
    end
  end

  class ArrayWrapper
    def initialize
      @data = []
    end

    def <<(v)
      @data << v
      self
    end

    def to_a
      @data.map { |v| v.is_a?(ArrayWrapper) ? v.to_a : v }
    end
  end

  class ArraySub < Array
    attr_reader :pushed

    def <<(v)
      (@pushed ||= []) << v
      super
    end
  end

  class AsRails
    attr_accessor :x, :y

    def initialize(x, y)
      @x = x
      @y = y
    end

    def ==(o)
      self.class == o.class && @x == o.x && @y = o.y
    end

    def as_json(*_args)
      a = @x
      a = a.as_json if a.respond_to?('as_json')
      b = @y
      b = b.as_json if b.respond_to?('as_json')
      {'a' => a, :b => b }
    end
  end

  class OddCompact
    def compacted
      GC.verify_compaction_references(expand_heap: true, toward: :empty)
      1
    end

    define_method('c' * 298) do
      GC.verify_compaction_references(expand_heap: true, toward: :empty)
      2
    end
  end

  class OddPath
    attr_reader :x

    def initialize(x)
      @x = x
    end
  end

  class Plain
    def initialize
      @x = 1
    end
  end

  class Other
    def initialize
      @y = 2
    end
  end

  # Replaces default options while a dump is in progress.
  class SetsDefaults
    def initialize(opts)
      @opts = opts
    end

    def to_hash
      Oj.default_options = @opts
      {'set' => true}
    end
  end

  # Lets another thread run while a dump is in progress, as any to_hash that
  # does I/O would.
  class WaitsForThread
    def initialize(go, done)
      @go = go
      @done = done
    end

    def to_hash
      @go.push(true)
      @done.pop
      {'waited' => true}
    end
  end

  class SetsCreateId
    def self.json_create(_h)
      Oj.default_options = {:create_id => 'k' * 40}
      new
    end
  end

  class SetsMatchString
    def self.json_create(_s)
      Oj.default_options = {:match_string => {'^b' => SetsMatchString}}
      new
    end
  end

  def setup
    @default_options = Oj.default_options
    Oj.default_options = { :mode => :custom }
  end

  def teardown
    Oj.default_options = @default_options
    # Oj.default_options does not report :match_string so restoring the saved
    # options leaves any regexps a test set in place. Clear them explicitly.
    Oj.default_options = {:match_string => {}}
  end

  def test_nil
    dump_and_load(nil, false)
  end

  def test_true
    dump_and_load(true, false)
  end

  def test_false
    dump_and_load(false, false)
  end

  def test_fixnum
    dump_and_load(0, false)
    dump_and_load(12_345, false)
    dump_and_load(-54_321, false)
    dump_and_load(1, false)
  end

  def test_float
    dump_and_load(0.0, false)
    dump_and_load(12_345.6789, false)
    dump_and_load(70.35, false)
    dump_and_load(-54_321.012, false)
    dump_and_load(1.7775, false)
    dump_and_load(2.5024, false)
    dump_and_load(2.48e16, false)
    dump_and_load(2.48e100 * 1.0e10, false)
    dump_and_load(-2.48e100 * 1.0e10, false)
  end

  def test_float_parse
    f = Oj.load('12.123456789012345678', mode: :custom, bigdecimal_load: :float)
    assert_equal(Float, f.class)
  end

  def test_float_parse_fast
    f = Oj.load('12.123456789012345678', mode: :custom, bigdecimal_load: :fast)
    assert_equal(Float, f.class)
    assert(12.12345678901234 <= f && f < 12.12345678901236)
  end

  def test_nan_dump
    assert_equal('null', Oj.dump(0/0.0, :nan => :null))
    assert_equal('3.3e14159265358979323846', Oj.dump(0/0.0, :nan => :huge))
    assert_equal('NaN', Oj.dump(0/0.0, :nan => :word))
    begin
      Oj.dump(0/0.0, :nan => :raise)
    rescue Exception
      assert(true)
      return
    end
    assert(false, '*** expected an exception')
  end

  def test_infinity_dump
    assert_equal('null', Oj.dump(1/0.0, :nan => :null))
    assert_equal('3.0e14159265358979323846', Oj.dump(1/0.0, :nan => :huge))
    assert_equal('Infinity', Oj.dump(1/0.0, :nan => :word))
    begin
      Oj.dump(1/0.0, :nan => :raise)
    rescue Exception
      assert(true)
      return
    end
    assert(false, '*** expected an exception')
  end

  def test_neg_infinity_dump
    assert_equal('null', Oj.dump(-1/0.0, :nan => :null))
    assert_equal('-3.0e14159265358979323846', Oj.dump(-1/0.0, :nan => :huge))
    assert_equal('-Infinity', Oj.dump(-1/0.0, :nan => :word))
    begin
      Oj.dump(-1/0.0, :nan => :raise)
    rescue Exception
      assert(true)
      return
    end
    assert(false, '*** expected an exception')
  end

  def test_custom_auto_infinity_dump
    assert_equal('null', Oj.dump(Float::INFINITY, mode: :custom))
    assert_equal('null', Oj.dump(Float::INFINITY, mode: :custom, nan: :auto))
    assert_nil(Oj.load(Oj.dump(Float::INFINITY, mode: :custom), mode: :custom))
  end

  def test_custom_auto_neg_infinity_dump
    assert_equal('null', Oj.dump(-Float::INFINITY, mode: :custom))
    assert_equal('null', Oj.dump(-Float::INFINITY, mode: :custom, nan: :auto))
    assert_nil(Oj.load(Oj.dump(-Float::INFINITY, mode: :custom), mode: :custom))
  end

  def test_custom_auto_nan_dump
    assert_equal('null', Oj.dump(Float::NAN, mode: :custom))
    assert_equal('null', Oj.dump(Float::NAN, mode: :custom, nan: :auto))
    assert_nil(Oj.load(Oj.dump(Float::NAN, mode: :custom), mode: :custom))
  end

  def test_custom_auto_nan_dump_in_array
    json = Oj.dump([Float::INFINITY, -Float::INFINITY, Float::NAN], mode: :custom)
    assert_equal('[null,null,null]', json)
    assert_equal([nil, nil, nil], Oj.load(json, mode: :custom))
  end

  def test_custom_nan_option_dump
    assert_equal('null', Oj.dump(Float::INFINITY, mode: :custom, nan: :null))
    assert_equal('null', Oj.dump(-Float::INFINITY, mode: :custom, nan: :null))
    assert_equal('null', Oj.dump(Float::NAN, mode: :custom, nan: :null))

    assert_equal('3.0e14159265358979323846', Oj.dump(Float::INFINITY, mode: :custom, nan: :huge))
    assert_equal('-3.0e14159265358979323846', Oj.dump(-Float::INFINITY, mode: :custom, nan: :huge))
    assert_equal('3.3e14159265358979323846', Oj.dump(Float::NAN, mode: :custom, nan: :huge))

    assert_equal('Infinity', Oj.dump(Float::INFINITY, mode: :custom, nan: :word))
    assert_equal('-Infinity', Oj.dump(-Float::INFINITY, mode: :custom, nan: :word))
    assert_equal('NaN', Oj.dump(Float::NAN, mode: :custom, nan: :word))

    assert_raises(TypeError) { Oj.dump(Float::INFINITY, mode: :custom, nan: :raise) }
    assert_raises(TypeError) { Oj.dump(-Float::INFINITY, mode: :custom, nan: :raise) }
    assert_raises(TypeError) { Oj.dump(Float::NAN, mode: :custom, nan: :raise) }
  end

  def test_custom_bigdecimal_nan_auto_dump
    assert_equal('null', Oj.dump(BigDecimal('NaN'), mode: :custom))
    assert_equal('null', Oj.dump(BigDecimal('NaN'), mode: :custom, nan: :auto))
    assert_nil(Oj.load(Oj.dump(BigDecimal('NaN'), mode: :custom), mode: :custom))
  end

  def test_custom_bigdecimal_nan_null_dump
    assert_equal('null', Oj.dump(BigDecimal('NaN'), mode: :custom, nan: :null))
    assert_nil(Oj.load(Oj.dump(BigDecimal('NaN'), mode: :custom, nan: :null), mode: :custom))
  end

  def test_custom_bigdecimal_nan_word_dump
    assert_equal('NaN', Oj.dump(BigDecimal('NaN'), mode: :custom, nan: :word))
  end

  def test_custom_bigdecimal_nan_huge_dump
    assert_equal('3.3e14159265358979323846', Oj.dump(BigDecimal('NaN'), mode: :custom, nan: :huge))
  end

  def test_custom_bigdecimal_nan_raise_dump
    assert_raises(TypeError) { Oj.dump(BigDecimal('NaN'), mode: :custom, nan: :raise) }
  end

  def test_custom_bigdecimal_auto_infinity_dump
    assert_equal('null', Oj.dump(BigDecimal('Infinity'), mode: :custom))
    assert_equal('null', Oj.dump(BigDecimal('-Infinity'), mode: :custom))
    assert_equal('null', Oj.dump(BigDecimal('Infinity'), mode: :custom, nan: :auto))
    assert_equal('null', Oj.dump(BigDecimal('-Infinity'), mode: :custom, nan: :auto))
    assert_nil(Oj.load(Oj.dump(BigDecimal('Infinity'), mode: :custom), mode: :custom))
    assert_nil(Oj.load(Oj.dump(BigDecimal('-Infinity'), mode: :custom), mode: :custom))
  end

  def test_custom_bigdecimal_nonfinite_dump_in_array
    json = Oj.dump([BigDecimal('NaN'), BigDecimal('Infinity'), BigDecimal('-Infinity')], mode: :custom)
    assert_equal('[null,null,null]', json)
    assert_equal([nil, nil, nil], Oj.load(json, mode: :custom))
  end

  # Guards: explicit nan: settings for BigDecimal +/-Infinity in custom mode.
  # These already behaved correctly before the NaN fix and must keep doing so.
  def test_custom_bigdecimal_infinity_null_dump
    assert_equal('null', Oj.dump(BigDecimal('Infinity'), mode: :custom, nan: :null))
    assert_equal('null', Oj.dump(BigDecimal('-Infinity'), mode: :custom, nan: :null))
    assert_nil(Oj.load(Oj.dump(BigDecimal('Infinity'), mode: :custom, nan: :null), mode: :custom))
    assert_nil(Oj.load(Oj.dump(BigDecimal('-Infinity'), mode: :custom, nan: :null), mode: :custom))
  end

  def test_custom_bigdecimal_infinity_word_dump
    assert_equal('Infinity', Oj.dump(BigDecimal('Infinity'), mode: :custom, nan: :word))
    assert_equal('-Infinity', Oj.dump(BigDecimal('-Infinity'), mode: :custom, nan: :word))
    assert_equal(Float::INFINITY, Oj.load(Oj.dump(BigDecimal('Infinity'), mode: :custom, nan: :word), mode: :custom))
    assert_equal(-Float::INFINITY, Oj.load(Oj.dump(BigDecimal('-Infinity'), mode: :custom, nan: :word), mode: :custom))
  end

  def test_custom_bigdecimal_infinity_huge_dump
    assert_equal('3.0e14159265358979323846', Oj.dump(BigDecimal('Infinity'), mode: :custom, nan: :huge))
    assert_equal('-3.0e14159265358979323846', Oj.dump(BigDecimal('-Infinity'), mode: :custom, nan: :huge))
    assert_equal(Float::INFINITY, Oj.load(Oj.dump(BigDecimal('Infinity'), mode: :custom, nan: :huge), mode: :custom))
    assert_equal(-Float::INFINITY, Oj.load(Oj.dump(BigDecimal('-Infinity'), mode: :custom, nan: :huge), mode: :custom))
  end

  def test_custom_bigdecimal_infinity_raise_dump
    assert_raises(TypeError) { Oj.dump(BigDecimal('Infinity'), mode: :custom, nan: :raise) }
    assert_raises(TypeError) { Oj.dump(BigDecimal('-Infinity'), mode: :custom, nan: :raise) }
  end

  def test_string
    dump_and_load('', false)
    dump_and_load('abc', false)
    dump_and_load("abc\ndef", false)
    dump_and_load("a\u0041", false)
  end

  def test_string_ascii
    json = Oj.dump('ぴーたー', :escape_mode => :ascii)
    assert_equal(%{"\\u3074\\u30fc\\u305f\\u30fc"}, json)
    dump_and_load('ぴーたー', false, :escape_mode => :ascii)
  end

  def test_string_json
    json = Oj.dump('ぴーたー', :escape_mode => :json)
    assert_equal(%{"ぴーたー"}, json)
    dump_and_load('ぴーたー', false, :escape_mode => :json)
  end

  def test_array
    dump_and_load([], false)
    dump_and_load([true, false], false)
    dump_and_load(['a', 1, nil], false)
    dump_and_load([[nil]], false)
    dump_and_load([[nil], 58], false)
  end

  def test_array_deep
    dump_and_load([1, [2, [3, [4, [5, [6, [7, [8, [9, [10, [11, [12, [13, [14, [15, [16, [17, [18, [19, [20]]]]]]]]]]]]]]]]]]]], false)
  end

  # The as_json of an element can change the array that is being dumped. The
  # dump has to follow the array as it is now and still write valid JSON.
  def test_array_changed_during_dump
    a      = nil
    change = nil
    obj    = Object.new
    obj.define_singleton_method(:as_json) do |*|
      change.call
      1
    end
    [2, 2000].each do |n|
      tail = Array.new(n) { |i| "s#{i}" }
      [
        [-> { a.clear }, [1]],
        [-> { a.pop(n - 1) }, [1, 's0']],
        [-> { a.push(true) if a.size == n + 1 }, [1, *tail, true]],
      ].each do |c, expect|
        [0, 2].each do |indent|
          a      = [obj, *tail]
          change = c
          json   = Oj.dump(a, mode: :custom, use_as_json: true, indent: indent)
          assert_equal(expect, Oj.load(json, mode: :strict), "#{n} elements, indent #{indent}")
        end
      end
    end
  end

  def test_array_class_not_an_array
    obj = Oj.load('[1,"x",[2.5,null],true,{"a":false}]', mode: :custom, array_class: ArrayWrapper)
    assert_instance_of(ArrayWrapper, obj)
    assert_equal([1, 'x', [2.5, nil], true, { 'a' => false }], obj.to_a)
  end

  def test_array_class_subclass
    obj = Oj.load('[1,"x",[2],null]', mode: :custom, array_class: ArraySub)
    assert_equal([1, 'x', [2], nil], obj.pushed)
  end

  def test_deep_nest
    begin
      n = 10_000
      Oj.strict_load(('[' * n) + (']' * n))
    rescue Exception => e
      refute(e.message)
    end
  end

  def test_hash
    dump_and_load({}, false)
    dump_and_load({ 'true' => true, 'false' => false}, false)
    dump_and_load({ 'true' => true, 'array' => [], 'hash' => { }}, false)
  end

  def test_hash_deep
    dump_and_load({'1' => {
                      '2' => {
                        '3' => {
                          '4' => {
                            '5' => {
                              '6' => {
                                '7' => {
                                  '8' => {
                                    '9' => {
                                      '10' => {
                                        '11' => {
                                          '12' => {
                                            '13' => {
                                              '14' => {
                                                '15' => {
                                                  '16' => {
                                                    '17' => {
                                                      '18' => {
                                                        '19' => {
                                                          '20' => {}}}}}}}}}}}}}}}}}}}}}, false)
  end

  def test_hash_escaped_key
    json = %{{"a\nb":true,"c\td":false}}
    obj = Oj.load(json)
    assert_equal({"a\nb" => true, "c\td" => false}, obj)
  end

  def test_hash_non_string_key
    assert_equal(%|{"1":true}|, Oj.dump({ 1 => true }, :indent => 0))
  end

  def test_bignum_object
    dump_and_load(7 ** 55, false)
  end

  def test_bigdecimal
    assert_equal('0.314159265358979323846e1', Oj.dump(BigDecimal('3.14159265358979323846'), bigdecimal_as_decimal: true).downcase())
    assert_equal('"0.314159265358979323846e1"', Oj.dump(BigDecimal('3.14159265358979323846'), bigdecimal_as_decimal: false).downcase())
    dump_and_load(BigDecimal('3.14159265358979323846'), false, :bigdecimal_load => true)
  end

  def test_object
    obj = Jeez.new(true, 58)
    json = Oj.dump(obj, create_id: '^o', use_to_json: false, use_as_json: false, use_to_hash: false)
    assert_equal(%|{"x":true,"y":58,"_z":"true"}|, json)
    json = Oj.dump(obj, create_id: '^o', use_to_json: false, use_as_json: false, use_to_hash: false, ignore_under: true)
    assert_equal(%|{"x":true,"y":58}|, json)
    dump_and_load(obj, false, :create_id => '^o', :create_additions => true)
  end

  def test_object_to_json
    obj = Jeez.new(true, 58)
    json = Oj.dump(obj, :use_to_json => true, :use_as_json => false, :use_to_hash => false)
    assert_equal(%|{"xx":true,"yy":58}|, json)
  end

  def test_object_to_json_not_a_string
    [1, nil].each do |value|
      obj = Object.new
      obj.define_singleton_method(:to_json) { |*| value }
      assert_raises(TypeError) { Oj.dump(obj, use_to_json: true) }
    end

    str_like = Object.new
    def str_like.to_str
      '"s"'
    end
    obj = Object.new
    obj.define_singleton_method(:to_json) { |*| str_like }
    assert_equal('"s"', Oj.dump(obj, use_to_json: true))
  end

  def test_object_as_json
    obj = Jeez.new(true, 58)
    json = Oj.dump(obj, :use_to_json => false, :use_as_json => true, :use_to_hash => false)
    assert_equal(%|{"a":true,"b":58}|, json)
  end

  def test_object_to_hash
    obj = Jeez.new(true, 58)
    json = Oj.dump(obj, :use_to_json => false, :use_as_json => false, :use_to_hash => true)
    assert_equal(%|{"b":true,"n":58}|, json)
  end

  def test_object_raw_json
    obj = Jeez.new(true, 58)
    json = Oj.dump(obj, :use_to_json => true, :use_as_json => false, :use_raw_json => true, :use_to_hash => false)
    assert_equal(%|{"xxx":true,"yyy":58}|, json)
  end

  def test_object_raw_json_not_a_string
    str_like = Object.new
    def str_like.to_str
      '{"a":1}'
    end
    [:custom, :compat, :rails].each do |mode|
      [1, nil].each do |value|
        obj = Object.new
        obj.define_singleton_method(:raw_json) { |*| value }
        assert_raises(TypeError, "#{mode} #{value.inspect}") { Oj.dump([obj], mode: mode, use_raw_json: true) }
      end

      obj = Object.new
      obj.define_singleton_method(:raw_json) { |*| str_like }
      assert_equal('[{"a":1}]', Oj.dump([obj], mode: mode, use_raw_json: true), mode)
    end
  end

  def test_odd_attribute_name_after_compaction
    unless defined?(GC.verify_compaction_references) == 'method' &&
           Gem::Version.new(RUBY_VERSION) >= Gem::Version.new('3.2.0') &&
           RbConfig::CONFIG['host_os'] !~ /(mingw|mswin)/
      skip 'GC compaction is not supported here'
    end

    dotted = "itself.#{'c' * 298}"
    Oj.register_odd(OddCompact, OddCompact, :new, :compacted, dotted.to_sym)
    assert_equal(%({"compacted":1,"#{dotted}":2}), Oj.dump(OddCompact.new, mode: :custom))
  end

  def test_odd_long_dotted_attribute
    name = 'a' * 300
    Oj.register_odd(OddPath, OddPath, :new, :"x.#{name}")
    inner = Object.new
    inner.define_singleton_method(name) { 1 }
    assert_equal(%|{"x.#{name}":1}|, Oj.dump(OddPath.new(inner), mode: :custom))
    broken = Object.new
    broken.define_singleton_method(name) { raise ArgumentError }
    assert_raises(ArgumentError) { Oj.dump(OddPath.new(broken), mode: :custom) }
  end

  def test_raw_json_negative_indent
    [:custom, :compat, :rails].each do |mode|
      indent = nil
      obj = Object.new
      obj.define_singleton_method(:raw_json) do |_depth, i|
        indent = i
        '{}'
      end
      assert_equal('[{}]', Oj.dump([obj], mode: mode, use_raw_json: true, indent: -1), mode)
      assert_equal(-1, indent, mode)
    end
  end

  def test_raw_json_stringwriter
    obj = Oj::StringWriter.new(:indent => 0)
    obj.push_array()
    obj.pop()
    json = Oj.dump(obj, :use_raw_json => true)
    assert_equal(%|[]|, json)
  end

  # Only the newline added by the last pop is left out. Every other byte
  # of the writer is kept.
  def test_raw_json_stringwriter_last_byte
    builds = [
      lambda { |w| w.push_value(12_345) },
      lambda { |w| w.push_array; w.push_value(1); w.pop },
      lambda { |w| w.push_object; w.push_value(1, 'a'); w.pop },
      lambda { |w| w.push_object; w.push_value('v', 'k') },
      lambda { |w| w.push_array; w.push_value(1) },
      lambda { |w| w.push_array; w.pop; w.reset },
      lambda { |w| w.push_array; w.pop; w.reset; w.push_value(77) },
      lambda { |_w| },
    ]
    [:custom, :compat, :rails].each do |mode|
      [-1, 0, 2].each do |indent|
        builds.each_with_index do |build, i|
          w = Oj::StringWriter.new(mode: :custom, indent: indent)
          build.call(w)
          msg = "#{mode} indent #{indent} build #{i}"
          assert_equal("[#{w.to_s.chomp}]", Oj.dump([w], mode: mode, use_raw_json: true), msg)
          assert_equal(w.to_s.chomp, Oj.dump(w, mode: mode, use_raw_json: true), msg)
        end
      end
    end
    w = Oj::StringWriter.new(mode: :custom)
    w.push_value(12_345)
    assert_equal('{"w":12345}', Oj.dump({ 'w' => w }, mode: :custom, use_raw_json: true))
  end

  def test_empty_output_with_indent
    raw = Object.new
    raw.define_singleton_method(:raw_json) { |*| '' }
    [:custom, :compat, :rails].each do |mode|
      assert_equal('', Oj.dump(raw, mode: mode, use_raw_json: true, indent: 2), mode)
    end
    obj = Object.new
    obj.define_singleton_method(:to_json) { |*| '' }
    assert_equal('', Oj.dump(obj, mode: :compat, use_to_json: true, indent: 2))
  end

  def test_as_raw_json_stringwriter
    obj = Oj::StringWriter.new(:indent => 0)
    obj.push_array()
    obj.push_value(3)
    obj.pop()
    j = AsJson.new(1, obj)

    json = Oj.dump(j, use_raw_json: true, use_as_json: true, indent: 2)
    assert_equal(%|{
  "a":1,
  "b":[3]
}
|, json)

    json = Oj.dump(j, use_raw_json: false, use_as_json: true, indent: 2)
    assert_equal(%|{
  "a":1,
  "b":{}
}
|, json)
  end

  def test_rails_as_raw_json_stringwriter
    obj = Oj::StringWriter.new(:indent => 0)
    obj.push_array()
    obj.push_value(3)
    obj.pop()
    j = AsRails.new(1, obj)
    json = Oj.dump(j, mode: :rails, use_raw_json: true, indent: 2)
    assert_equal(%|{
  "a":1,
  "b":{}
}
|, json)

    Oj::Rails.optimize
    json = Oj.dump(j, mode: :rails, use_raw_json: true, indent: 2)
    Oj::Rails.deoptimize
    assert_equal(%|{
  "a":1,
  "b":[3]
}
|, json)
  end

  def test_symbol
    json = Oj.dump(:abc)
    assert_equal('"abc"', json)
  end

  def test_class
    assert_equal(%|"CustomJuice"|, Oj.dump(CustomJuice))
  end

  def test_module
    assert_equal(%|"CustomJuice::TestModule"|, Oj.dump(TestModule))
  end

  def test_symbol_keys
    json = %|{
  "x":true,
  "y":58,
  "z": [1,2,3]
}
|
    obj = Oj.load(json, :symbol_keys => true)
    assert_equal({ :x => true, :y => 58, :z => [1, 2, 3]}, obj)
  end

  def test_double
    json = %{{ "x": 1}{ "y": 2}}
    results = []
    Oj.load(json, :mode => :strict) { |x| results << x }

    assert_equal([{ 'x' => 1 }, { 'y' => 2 }], results)
  end

  def test_circular_hash
    h = { 'a' => 7 }
    h['b'] = h
    json = Oj.dump(h, :indent => 2, :circular => true)
    assert_equal(%|{
  "a":7,
  "b":null
}
|, json)
  end

  def test_omit_nil
    json = Oj.dump({'x' => {'a' => 1, 'b' => nil }, 'y' => nil}, :omit_nil => true)
    assert_equal(%|{"x":{"a":1}}|, json)
  end

  def test_omit_null_byte
    json = Oj.dump({ "fo\x00o" => "b\x00ar" }, :omit_null_byte => true)
    assert_equal(%|{"foo":"bar"}|, json)
  end

  def test_complex
    obj = Complex(2, 9)
    dump_and_load(obj, false, :create_id => '^o', :create_additions => true)
  end

  def test_rational
    obj = Rational(2, 9)
    dump_and_load(obj, false, :create_id => '^o', :create_additions => true)
  end

  def test_rational_bignum
    obj = Rational(2**100, 3**100)
    dump_and_load(obj, false, :create_id => '^o', :create_additions => true)
  end

  def test_rational_integer_range
    opts = { mode: :custom, create_id: '^o', create_additions: true, integer_range: (-10..10) }
    [Rational(29, 5), Rational(2, 15), Rational(-2**100, 3**100)].each do |obj|
      assert_equal(obj, Oj.load(Oj.dump(obj, opts), opts))
    end
  end

  # Date.json_create and others are only defined with the json additions, and
  # they raise different errors.
  def test_rational_load_not_integers
    ['', ',"numerator":1', ',"numerator":1,"denominator":"x"', ',"numerator":1.5,"denominator":2'].each do |attrs|
      json = %|{"json_class":"Rational"#{attrs}}|
      assert_raises(NameError, TypeError, ArgumentError, json) { Oj.load(json, mode: :custom, create_additions: true) }
    end
  end

  def test_load_builtin_not_a_hash
    %w[Complex Date DateTime Range Rational Regexp].each do |name|
      json = %|{"^o":"Process::Tms","^o":"#{name}"}|
      assert_raises(NameError, TypeError, json) { Oj.load(json, mode: :custom, create_id: '^o', create_additions: true) }

      json = %|{"json_class":"#{name}"}|
      assert_raises(NameError, TypeError, json) do
        Oj.load(json, mode: :custom, create_additions: true, hash_class: Process::Tms)
      end
    end
  end

  def test_load_time_not_a_hash
    json = '{"json_class":"Time","time":1.5}'
    obj  = Oj.load(json, mode: :custom, create_additions: true, hash_class: Process::Tms)
    assert_instance_of(Process::Tms, obj)
  end

  def test_range
    obj = 3..8
    dump_and_load(obj, false, :create_id => '^o', :create_additions => true)
  end

  def test_date
    obj = Date.new(2017, 1, 5)
    dump_and_load(obj, false, :create_id => '^o', :create_additions => true)
  end

  def test_date_unix
    obj = Date.new(2017, 1, 5)
    json = Oj.dump(obj, :indent => 2, time_format: :unix)
    assert_equal('1483574400.000000000', json)
  end

  def test_date_unix_zone
    obj = Date.new(2017, 1, 5)
    json = Oj.dump(obj, :indent => 2, time_format: :unix_zone)
    assert_equal('1483574400.000000000', json)
  end

  def test_date_ruby
    obj = Date.new(2017, 1, 5)
    json = Oj.dump(obj, :indent => 2, time_format: :ruby)
    assert_equal('"2017-01-05"', json)
  end

  def test_date_xmlschema
    obj = Date.new(2017, 1, 5)
    json = Oj.dump(obj, :indent => 2, time_format: :xmlschema)
    assert_equal('"2017-01-05"', json)
  end

  def test_datetime
    obj = DateTime.new(2017, 1, 5, 10, 20, 30)
    dump_and_load(obj, false, :create_id => '^o', :create_additions => true)
  end

  def test_datetime_unix
    obj = DateTime.new(2017, 1, 5, 10, 20, 30, '-0500')
    json = Oj.dump(obj, :indent => 2, time_format: :unix)
    assert_equal('1483629630.000000000', json)
  end

  def test_datetime_unix_zone
    obj = DateTime.new(2017, 1, 5, 10, 20, 30, '-0500')
    json = Oj.dump(obj, :indent => 2, time_format: :unix_zone)
    assert_equal('1483629630.000000000e-18000', json)
  end

  def test_datetime_ruby
    obj = DateTime.new(2017, 1, 5, 10, 20, 30, '-0500')
    json = Oj.dump(obj, :indent => 2, time_format: :ruby)
    assert_equal('"2017-01-05T10:20:30-05:00"', json)
  end

  def test_datetime_xmlschema
    obj = DateTime.new(2017, 1, 5, 10, 20, 30, '-0500')
    json = Oj.dump(obj, :indent => 2, time_format: :xmlschema)
    assert_equal('"2017-01-05T10:20:30-05:00"', json)
  end

  def test_regexp
    # this notation must be used to get an == match later
    obj = /(?ix-m:^yes$)/
    dump_and_load(obj, false, :create_id => '^o', :create_additions => true)
  end

  # not included in the new json gem
  # def test_openstruct
  #   obj = OpenStruct.new(:a => 1, 'b' => 2)
  #   dump_and_load(obj, false, :create_id => '^o', :create_additions => true)
  # end

  def test_time
    obj = Time.now()
    # These two forms should be able to recreate the time precisely,
    # so we check they can load a dumped version and recreate the
    # original object correctly.
    dump_and_load(obj, false, :time_format => :unix, :create_id => '^o', :create_additions => true)
    dump_and_load(obj, false, :time_format => :unix_zone, :create_id => '^o', :create_additions => true)
    # These two forms will lose precision while dumping as they don't
    # preserve full precision. We check that a dumped version is equal
    # to that version loaded and dumped a second time, but don't check
    # that the loaded Ruby object is still the same as the original.
    dump_load_dump(obj, false, :time_format => :xmlschema, :create_id => '^o', :create_additions => true)
    dump_load_dump(obj, false, :time_format => :xmlschema, :create_id => '^o', :create_additions => true, second_precision: 3)
    dump_load_dump(obj, false, :time_format => :ruby, :create_id => '^o', :create_additions => true)
  end

  # More than 9 digits after the decimal point used to overflow and give the
  # wrong nanoseconds.
  def test_time_long_fraction
    opts = { :mode => :custom, :create_id => '^o', :create_additions => true }
    ['123456789012', '1' * 70].each do |frac|
      json = %|{"^o":"Time","time":1400000000.#{frac}}|
      t = Oj.load(json, opts)
      assert_equal([1_400_000_000, frac[0, 9].to_i], [t.to_i, t.nsec], json)
      t = Oj.load(StringIO.new(json), opts)
      assert_equal([1_400_000_000, frac[0, 9].to_i], [t.to_i, t.nsec], json)
    end
  end

  # A :match_string option builds a chain of compiled regexps for the call that
  # the call must free. Nothing is kept alive here so that a leak checker sees
  # the chain as lost.

  def test_match_string
    obj = Oj.load('"zzz"', :create_additions => true, :match_string => {/^z/ => Rex})
    assert_equal(Rex, obj.class)
    assert_equal('zzz', obj.s)
  end

  def test_match_string_io
    obj = Oj.load(StringIO.new('"zzz"'), :create_additions => true, :match_string => {/^z/ => Rex})
    assert_equal(Rex, obj.class)
  end

  # The chain is built before the call knows it is not needed, and building it
  # can raise part way through. The String keys are compiled with malloc.

  def test_match_string_dump
    assert_equal('[1]', Oj.dump([1], :match_string => {'^z' => Rex}))
  end

  def test_match_string_to_stream
    io = StringIO.new
    Oj.to_stream(io, [1], :match_string => {'^z' => Rex})
    assert_equal('[1]', io.string.strip)
  end

  def test_match_string_nil_input
    assert_nil(Oj.load(nil, :nilnil => true, :match_string => {'^z' => Rex}))
  end

  def test_match_string_value_not_a_class
    assert_raises(ArgumentError) { Oj.load('"zzz"', :match_string => {'^z' => Rex, '^a' => 1}) }
  end

  # The class of an object being built is kept on the value stack. Once a
  # document goes past 64 levels the stack is on the heap, where the class was
  # not marked, so a compaction in a child json_create moved it. The class
  # cache would pin it. This runs in its own process because with Ruby 3.2
  # each GC.verify_compaction_references(expand_heap: true) doubles the heap.
  def test_json_class_after_deep_nesting_and_compaction
    unless defined?(GC.verify_compaction_references) == 'method' &&
           Gem::Version.new(RUBY_VERSION) >= Gem::Version.new('3.2.0') &&
           RbConfig::CONFIG['host_os'] !~ /(mingw|mswin)/
      skip 'GC compaction is not supported here'
    end

    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      require 'oj'
      require 'stringio'
      class Parent
        def self.json_create(_h)
          new
        end
      end
      class Child
        def self.json_create(_h)
          GC.verify_compaction_references(expand_heap: true, toward: :empty)
          new
        end
      end
      class Reader
        def initialize(json)
          @io = StringIO.new(json)
        end

        def read(*args)
          @io.read(*args)
        end
      end
      child = '{"json_class":"Child"}'
      deep = ('[' * 100) + '{"json_class":"Parent","x":' + child + '}' + (']' * 100)
      after_deep = '{"a":' + ('[' * 100) + (']' * 100) + ',"json_class":"Parent","x":' + child + '}'
      [deep, after_deep].each do |json|
        [json, Reader.new(json)].each do |input|
          obj = Oj.load(input, mode: :custom, create_additions: true, class_cache: false)
          obj = obj[0] while obj.is_a?(Array)
          print obj.class, ' '
        end
      end
    RUBY
    assert_predicate(status, :success?, err)
    assert_equal('Parent Parent Parent Parent ', out)
  end

  # The regexps of a call are its own but the ones the defaults hold are only
  # aliased by a call, so a call must not free them.
  def test_match_string_leaves_default
    Oj.default_options = {:mode => :custom, :create_additions => true, :match_string => {/^a/ => Rex}}
    Oj.load('"zzz"', :match_string => {/^z/ => Rex})

    assert_equal(Rex, Oj.load('"aaa"').class, 'the default regexps were freed by the call')
    assert_equal(String, Oj.load('"zzz"').class, 'the regexps of the call leaked into the defaults')
  end

  # Setting :match_string replaces the regexps of the defaults instead of adding
  # to them, so the previous ones are freed. Matching must still work after that.
  def test_match_string_default_replaced
    Oj.default_options = {:mode => :custom, :create_additions => true, :match_string => {/^a/ => Rex}}
    Oj.default_options = {:match_string => {/^b/ => Rex}}

    assert_equal(Rex, Oj.load('"bbb"').class)
    assert_equal(String, Oj.load('"aaa"').class)
  end

  # A dump or a load works on a copy of the default options that points at the
  # buffers of the :create_id, :ignore, :only, and :except defaults and at the
  # regexps of the :match_string default. Replacing one of them during the call
  # freed what the call was still reading, and the call then freed the buffer
  # again when it ended. A call must go on with the options it started with.
  # Each replacement here is as large as what it replaces, as the allocator
  # then hands out the freed memory again right away.
  def test_default_ignore_replaced_in_to_hash
    Oj.default_options = {:ignore => [Plain, Rex, Jeez]}
    setter = SetsDefaults.new(:ignore => [Other, Rex, Jeez])
    json = Oj.dump({'a' => setter, 'b' => Plain.new, 'c' => Other.new}, :use_to_hash => true)

    assert_equal(%|{"a":{"set":true},"c":{"y":2}}|, json)
  end

  def test_default_create_id_replaced_in_to_hash
    Oj.default_options = {:create_id => 'c' * 40, :create_additions => true}
    setter = SetsDefaults.new(:create_id => 'k' * 40)
    json = Oj.dump([setter, Plain.new], :use_to_hash => true)

    assert_equal(%|[{"set":true},{"#{'c' * 40}":"CustomJuice::Plain","x":1}]|, json)
  end

  def test_default_only_replaced_in_to_hash
    a = 'a' * 40
    b = 'b' * 40
    c = 'c' * 40
    Oj.default_options = {:only => [a, b]}
    setter = SetsDefaults.new(:only => [a, c])
    json = Oj.dump({a => setter, b => 2, c => 3}, :use_to_hash => true)

    # :only is applied to the Hash from to_hash as well, which leaves it empty.
    assert_equal(%|{"#{a}":{},"#{b}":2}|, json)
  end

  def test_default_except_replaced_in_to_hash
    b = 'b' * 40
    c = 'c' * 40
    Oj.default_options = {:except => [b]}
    setter = SetsDefaults.new(:except => [c])
    json = Oj.dump({'a' => setter, b => 2, c => 3}, :use_to_hash => true)

    assert_equal(%|{"a":{"set":true},"#{c}":3}|, json)
  end

  # No class has to set the defaults from inside the dump. Another thread can
  # do it while a to_hash method of the dump lets it run.
  def test_default_ignore_replaced_by_another_thread
    Oj.default_options = {:ignore => [Plain, Rex, Jeez]}
    go = Queue.new
    done = Queue.new
    setter = Thread.new do
      go.pop
      Oj.default_options = {:ignore => [Other, Rex, Jeez]}
      done.push(true)
    end
    json = Oj.dump({'a' => WaitsForThread.new(go, done), 'b' => Plain.new, 'c' => Other.new}, :use_to_hash => true)
    setter.join

    assert_equal(%|{"a":{"waited":true},"c":{"y":2}}|, json)
  end

  def test_default_create_id_replaced_in_json_create
    id = 'c' * 40
    Oj.default_options = {:create_id => id, :create_additions => true}
    objs = Oj.load(%|[{"#{id}":"CustomJuice::SetsCreateId"},{"#{id}":"CustomJuice::SetsCreateId"}]|)

    assert_equal([SetsCreateId, SetsCreateId], objs.map(&:class))
  end

  def test_default_match_string_replaced_in_json_create
    Oj.default_options = {:create_additions => true, :match_string => {'^a' => SetsMatchString}}
    objs = Oj.load('["aa","aa","bb"]')

    assert_equal([SetsMatchString, SetsMatchString, String], objs.map(&:class))
  end

  # The classes of an :ignore option given to a call are held in a buffer the
  # GC does not see, so a compaction during the dump moved them and they no
  # longer matched. This runs in its own process because with Ruby 3.2 each
  # GC.verify_compaction_references(expand_heap: true) doubles the heap.
  def test_ignore_after_compaction
    unless defined?(GC.verify_compaction_references) == 'method' &&
           Gem::Version.new(RUBY_VERSION) >= Gem::Version.new('3.2.0') &&
           RbConfig::CONFIG['host_os'] !~ /(mingw|mswin)/
      skip 'GC compaction is not supported here'
    end

    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      require 'oj'
      class Compacts
        def to_json(*)
          GC.verify_compaction_references(expand_heap: true, toward: :empty)
          '"compacted"'
        end
      end
      # The classes are not held in constants, which would pin them.
      secret = Class.new { def initialize; @password = 'hunter2'; end }
      other = Class.new { def initialize; @x = 1; end }
      data = {'a' => secret.new, 'c' => Compacts.new, 'b' => secret.new, 'o' => other.new}
      print Oj.dump(data, mode: :custom, use_to_json: true, ignore: [secret])
    RUBY
    assert_predicate(status, :success?, err)
    assert_equal('{"c":"compacted","o":{"x":1}}', out)
  end

  # The :create_id, :ignore, :only, and :except options each allocate a buffer
  # for the call. An option that raises after one of them, or input that is
  # rejected after the options were read, must not leave the buffer behind.
  # Nothing is kept alive here so that a leak checker sees the buffers as lost.
  def test_option_raising_after_a_buffer_option
    buffers = {:create_id => 'id', :ignore => [Plain], :only => ['a'], :except => ['b']}

    assert_raises(ArgumentError) { Oj.dump(1, buffers.merge(:mode => :bogus)) }
    assert_raises(TypeError) { Oj.load('1', buffers.merge(:hash_class => 5)) }
    assert_raises(TypeError) { Oj.load(nil, buffers.merge(:nilnil => false)) }
    assert_raises(TypeError) { Oj.sc_parse(Object.new, '1', buffers.merge(:hash_class => 5)) }
  end

  # oj_key_skip() sized an alloca() from the key it was given, so a long key
  # moved the stack pointer past the end of the stack. A thread gets a smaller
  # one than the main thread, which is where a request is usually served.
  def test_only_and_except_with_a_long_key
    key = 'x' * (4 * 1024 * 1024)
    hash = {'a' => 1, key => 2}

    assert_equal(%({"a":1}), Thread.new { Oj.dump(hash, :mode => :custom, :only => ['a']) }.value)
    assert_equal(%({"a":1}), Thread.new { Oj.dump(hash, :mode => :custom, :except => [key]) }.value)
  end

  # An exception that was never raised has no instance variables, so with no
  # class name written either there was nothing between the '{' and the comma
  # that separates the attributes from the message.
  def test_dump_exception_never_raised
    assert_equal(%({"~mesg":"boom","~bt":null}), Oj.dump(StandardError.new('boom'), :mode => :custom))
    assert_equal(%({"~mesg":"boom","~bt":null}), Oj.dump(Exception.new('boom'), :mode => :custom))

    err = StandardError.new('boom')
    err.instance_variable_set(:@a, 1)
    assert_equal(%({"a":1,"~mesg":"boom","~bt":null}), Oj.dump(err, :mode => :custom))

    json = Oj.dump(StandardError.new('boom'), :mode => :custom, :create_additions => true)
    assert_equal(%({"json_class":"StandardError","~mesg":"boom","~bt":null}), json)
  end

  def test_exception_backtrace_locations
    err = nil
    begin
      raise StandardError.new('boom')
    rescue StandardError => e
      err = e
    end
    refute_includes(Oj.dump(err, :mode => :custom), 'bt_locations')

    opts = {:mode => :custom, :create_id => '^o', :create_additions => true}
    json = Oj.dump(err, opts)
    refute_includes(json, 'bt_locations')

    json = json.sub('"^o":"StandardError",', '"^o":"StandardError","~bt_locations":{"^o":"Thread::Backtrace"},')
    assert_includes(json, 'Thread::Backtrace')
    loaded = Oj.load(json, opts)
    assert_equal(err, loaded)
    assert_nil(loaded.backtrace_locations)
  end

  def test_struct_without_members
    # Struct.new(nil) makes a Struct with no members on every Ruby. Struct.new
    # with no arguments needs Ruby 3.3.
    empty = Struct.new(nil).new
    assert_equal('{}', Oj.dump(empty, :mode => :custom))
    assert_equal("{}\n", Oj.dump(empty, :mode => :custom, :indent => 2))
    assert_equal('{}', Oj.dump(empty, :mode => :custom, :create_additions => true, :create_id => '^o'))
    assert_equal('[{},1]', Oj.dump([empty, 1], :mode => :custom))
    assert_equal('{"a":{},"b":1}', Oj.dump({ 'a' => empty, 'b' => 1 }, :mode => :custom))
  end

  def test_ivars_named_like_exception_internals
    obj = Object.new
    obj.instance_variable_set(:@bt, 1)
    obj.instance_variable_set(:@mesg, 2)
    obj.instance_variable_set(:@bt_locations, 3)
    json = Oj.dump(obj, :mode => :custom)
    assert_equal({ 'bt' => 1, 'mesg' => 2, 'bt_locations' => 3 }, Oj.load(json, :mode => :strict))
  end

  def test_range_subclass_exclude_end
    skip 'TruffleRuby does not dump a Range subclass as a Struct' if 'truffleruby' == RUBY_ENGINE

    assert_equal(%({"begin":1,"end":7,"excl":true}), Oj.dump(RangeSub.new(1, 7, true), :mode => :custom))
    assert_equal(%({"begin":1,"end":7,"excl":false}), Oj.dump(RangeSub.new(1, 7), :mode => :custom))
  end

  def test_nested_arrays_with_string_indent
    deep = 1
    pair = 1
    40.times do
      deep = [deep]
      pair = [pair, 1]
      [deep, pair].each do |obj|
        assert_equal(obj, Oj.load(Oj.dump(obj, mode: :custom, indent: "\t" * 8), mode: :strict))
      end
    end
  end

  def test_deeply_nested_objects_and_structs
    [Nest, NestStruct].each do |c|
      prefix, suffix = Oj.dump(c.new('@'), mode: :custom, indent: 0).split('"@"')
      (0..2000).step(5) do |n|
        obj = [1] * n
        110.times { obj = c.new(obj) }
        expected = (prefix * 110) + Oj.dump([1] * n, mode: :custom, indent: 0) + (suffix * 110)
        assert_equal(expected, Oj.dump(obj, mode: :custom, indent: 0), "#{c} #{n}")
      end
    end
  end

  def dump_and_load(obj, trace=false, options={})
    options = options.merge(:indent => 2, :mode => :custom)
    json = Oj.dump(obj, options)
    puts json if trace

    loaded = Oj.load(json, options)
    if obj.nil?
      assert_nil(loaded)
    else
      assert_equal(obj, loaded)
    end
    loaded
  end

  def dump_and_load_inspect(obj, trace=false, options={})
    options = options.merge(:indent => 2, :mode => :custom)
    json = Oj.dump(obj, options)
    puts json if trace

    loaded = Oj.load(json, options)
    if obj.nil?
      assert_nil(loaded)
    else
      assert_equal(obj.inspect, loaded.inspect)
    end
    loaded
  end

  def test_lone_surrogate_raises_with_ascii_escape
    lone_surrogates.each do |name, str|
      assert_raises(EncodingError, "lone #{name} surrogate with :ascii") do
        Oj.dump(str, :mode => :custom, :escape_mode => :ascii)
      end
    end
  end

  def test_lone_surrogate_raises_with_xss_safe_escape
    lone_surrogates.each do |name, str|
      assert_raises(EncodingError, "lone #{name} surrogate with :xss_safe") do
        Oj.dump(str, :mode => :custom, :escape_mode => :xss_safe)
      end
    end
  end

  def test_lone_surrogate_in_container_raises
    lone_surrogates.each do |name, str|
      assert_raises(EncodingError, "lone #{name} surrogate in an array") do
        Oj.dump([str], :mode => :custom, :escape_mode => :ascii)
      end
      assert_raises(EncodingError, "lone #{name} surrogate as a key") do
        Oj.dump({ str => 1 }, :mode => :custom, :escape_mode => :xss_safe)
      end
    end
  end

  def test_astral_and_replacement_chars_still_escape
    str  = "\u{1F600}\uFFFD"
    json = Oj.dump(str, :mode => :custom, :escape_mode => :ascii)

    assert_equal(%{"\\ud83d\\ude00\\ufffd"}, json)
    assert_equal(str, Oj.load(json, :mode => :custom))
  end

  def lone_surrogates
    {
      'high' => "\xED\xA0\x80".b.force_encoding('UTF-8'),
      'low'  => "\xED\xB0\x80".b.force_encoding('UTF-8')
    }
  end

  def test_overlong_scalars_raise_with_ascii_escape
    invalid_unicode_scalars.each do |name, str|
      assert_raises(EncodingError, "#{name} with :ascii") do
        Oj.dump(str, :mode => :custom, :escape_mode => :ascii)
      end
    end
  end

  def test_overlong_scalars_raise_with_xss_safe_escape
    invalid_unicode_scalars.each do |name, str|
      assert_raises(EncodingError, "#{name} with :xss_safe") do
        Oj.dump(str, :mode => :custom, :escape_mode => :xss_safe)
      end
    end
  end

  def test_overlong_scalars_in_container_raise
    invalid_unicode_scalars.each do |name, str|
      assert_raises(EncodingError, "#{name} in an array") do
        Oj.dump([str], :mode => :custom, :escape_mode => :ascii)
      end
      assert_raises(EncodingError, "#{name} as a key") do
        Oj.dump({ str => 1 }, :mode => :custom, :escape_mode => :xss_safe)
      end
    end
  end

  def test_boundary_scalars_still_escape_and_round_trip
    boundary_scalars.each do |str, escaped|
      [:ascii, :xss_safe].each do |esc|
        json = Oj.dump(str, :mode => :custom, :escape_mode => esc)

        assert_equal(%{"#{escaped}"}, json)
        assert_equal(str, Oj.load(json, :mode => :custom))
      end
    end
  end

  # Shortest encodings of code points that are below the minimum for their
  # sequence length, above U+10FFFF, or in the obsolete 5 and 6-byte forms.
  def invalid_unicode_scalars
    {
      'overlong 2-byte NUL'    => "\xC0\x80",
      'overlong 2-byte 0x7F'   => "\xC1\xBF",
      'overlong 3-byte NUL'    => "\xE0\x80\x80",
      'overlong 3-byte 0x7FF'  => "\xE0\x9F\xBF",
      'overlong 4-byte NUL'    => "\xF0\x80\x80\x80",
      'overlong 4-byte 0xFFFF' => "\xF0\x8F\xBF\xBF",
      'above range U+110000'   => "\xF4\x90\x80\x80",
      'above range U+1FFFFF'   => "\xF7\xBF\xBF\xBF",
      'obsolete 5-byte'        => "\xF8\x88\x80\x80\x80",
      'obsolete 5-byte max'    => "\xFB\xBF\xBF\xBF\xBF",
      'overlong 5-byte NUL'    => "\xF8\x80\x80\x80\x80",
      'obsolete 6-byte'        => "\xFC\x84\x80\x80\x80\x80",
      'obsolete 6-byte max'    => "\xFD\xBF\xBF\xBF\xBF\xBF",
      'overlong 6-byte NUL'    => "\xFC\x80\x80\x80\x80\x80",
      'valid then above range' => "\xF0\x9F\x98\x80\xF4\x90\x80\x80",
      'overlong then ASCII'    => "\xC0\x80A"
    }.transform_values { |str| str.b.force_encoding('UTF-8') }
  end

  def boundary_scalars
    {
      "\u0080"     => "\\u0080",
      "\u0800"     => "\\u0800",
      "\u{10000}"  => "\\ud800\\udc00",
      "\u{10FFFF}" => "\\udbff\\udfff"
    }
  end

  def dump_load_dump(obj, trace=false, options={})
    options = options.merge(:indent => 2, :mode => :custom)
    json = Oj.dump(obj, options)
    puts json if trace

    loaded = Oj.load(json, options)
    if obj.nil?
      assert_nil(loaded)
    else
      json2 = Oj.dump(loaded, options)
      assert_equal(json, json2)
    end
    loaded
  end

end
