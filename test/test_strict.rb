#!/usr/bin/env ruby
# frozen_string_literal: true

$LOAD_PATH << __dir__
@oj_dir = File.dirname(File.expand_path(__dir__))
%w(lib ext).each do |dir|
  $LOAD_PATH << File.join(@oj_dir, dir)
end

require 'minitest'
require 'minitest/autorun'
require 'stringio'
require 'date'
require 'bigdecimal'
require 'tempfile'
require 'oj'

class StrictJuice < Minitest::Test

  module TestModule
  end

  class Jeez
    attr_accessor :x, :y

    def initialize(x, y)
      @x = x
      @y = y
    end
  end

  class Pairs
    def initialize
      @pairs = []
    end

    def []=(key, value)
      @pairs << [key, value]
    end

    def to_a
      @pairs.map { |k, v| [k, v.is_a?(Pairs) ? v.to_a : v] }
    end
  end

  class RaisingPairs
    def []=(_key, _value)
      raise ArgumentError, 'rejected'
    end
  end

  class OneReadIO
    def initialize(data)
      @data = data
    end

    def read(_size)
      raise IOError, 'closed' if @data.nil?

      data = @data
      @data = nil
      data
    end
  end

  def setup
    @default_options = Oj.default_options
    # in strict mode other options other than the number formats are not used.
    Oj.default_options = { :mode => :strict }
  end

  def teardown
    Oj.default_options = @default_options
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

  # A fraction with more digits than fit in an int64_t used to overflow and
  # give a wrong value with the :fast option.
  def test_float_parse_fast_long_fraction
    ['0.' + ('1234567890' * 4), "1.#{'0' * 70}1", '-12.5000000000000000000000001e3', "0.#{'0' * 18}1"].each do |json|
      assert_equal(json.to_f, Oj.load(json, mode: :strict, bigdecimal_load: :fast), json)
      assert_equal(json.to_f, Oj.load(StringIO.new(json), mode: :strict, bigdecimal_load: :fast), json)
    end
  end

  def test_invalid_float
    err = assert_raises(Oj::ParseError) { Oj.load("64ecb72d29191067f91ff95b") }
    assert_match(/not a number/, err.message)
  end

  def test_nan_dump
    assert_equal('null', Oj.dump(0/0.0, :nan => :null))
    assert_equal('3.3e14159265358979323846', Oj.dump(0/0.0, :nan => :huge))
    begin
      Oj.dump(0/0.0, :nan => :word)
    rescue Exception
      assert(true)
      return
    end
    assert(false, '*** expected an exception')
  end

  def test_infinity_dump
    assert_equal('null', Oj.dump(1/0.0, :nan => :null))
    assert_equal('3.0e14159265358979323846', Oj.dump(1/0.0, :nan => :huge))
    begin
      Oj.dump(1/0.0, :nan => :word)
    rescue Exception
      assert(true)
      return
    end
    assert(false, '*** expected an exception')
  end

  def test_neg_infinity_dump
    assert_equal('null', Oj.dump(-1/0.0, :nan => :null))
    assert_equal('-3.0e14159265358979323846', Oj.dump(-1/0.0, :nan => :huge))
    begin
      Oj.dump(-1/0.0, :nan => :word)
    rescue Exception
      assert(true)
      return
    end
    assert(false, '*** expected an exception')
  end

  # A non-finite BigDecimal has to be handled like a non-finite Float. The bare
  # words Infinity, -Infinity, and NaN are not JSON and a strict mode load
  # rejects them, so the strict mode dump must not write them out.
  def test_bigdecimal_nonfinite_dump
    ['Infinity', '-Infinity', 'NaN'].each do |s|
      err = assert_raises(TypeError) { Oj.dump(BigDecimal(s)) }

      assert_equal("Failed to dump BigDecimal Object to JSON in strict mode.\n", err.message)
      assert_raises(TypeError) { Oj.dump([BigDecimal(s)]) }
      assert_raises(TypeError) { Oj.dump({ :v => BigDecimal(s) }) }
    end
  end

  def test_bigdecimal_nan_dump
    assert_equal('null', Oj.dump(BigDecimal('NaN'), :nan => :null))
    assert_equal('3.3e14159265358979323846', Oj.dump(BigDecimal('NaN'), :nan => :huge))
    err = assert_raises(TypeError) { Oj.dump(BigDecimal('NaN'), :nan => :word) }

    assert_equal("Failed to dump BigDecimal Object to JSON in strict mode.\n", err.message)
  end

  def test_bigdecimal_infinity_dump
    assert_equal('null', Oj.dump(BigDecimal('Infinity'), :nan => :null))
    assert_equal('3.0e14159265358979323846', Oj.dump(BigDecimal('Infinity'), :nan => :huge))
    err = assert_raises(TypeError) { Oj.dump(BigDecimal('Infinity'), :nan => :word) }

    assert_equal("Failed to dump BigDecimal Object to JSON in strict mode.\n", err.message)
  end

  def test_bigdecimal_neg_infinity_dump
    assert_equal('null', Oj.dump(BigDecimal('-Infinity'), :nan => :null))
    assert_equal('-3.0e14159265358979323846', Oj.dump(BigDecimal('-Infinity'), :nan => :huge))
    err = assert_raises(TypeError) { Oj.dump(BigDecimal('-Infinity'), :nan => :word) }

    assert_equal("Failed to dump BigDecimal Object to JSON in strict mode.\n", err.message)
  end

  def test_string
    dump_and_load('', false)
    dump_and_load('abc', false)
    dump_and_load("abc\ndef", false)
    dump_and_load("a\u0041", false)
  end

  def test_encode
    opts = Oj.default_options
    Oj.default_options = { :ascii_only => false }
    dump_and_load('ぴーたー', false)
    Oj.default_options = { :ascii_only => true }
    json = Oj.dump('ぴーたー')
    assert_equal(%{"\\u3074\\u30fc\\u305f\\u30fc"}, json)
    dump_and_load('ぴーたー', false)
    Oj.default_options = opts
  end

  def test_unicode
    # hits the 3 normal ranges and one extended surrogate pair
    json = %{"\\u019f\\u05e9\\u3074\\ud834\\udd1e"}
    obj = Oj.load(json)
    json2 = Oj.dump(obj, :ascii_only => true)
    assert_equal(json, json2)
  end

  def test_surrogate_pair_validation
    ['"\\ud800\\ud800"', '"\\ud800\\u0041"', '"\\uD888\\u1234"', '"\\udc00\\udc00"'].each do |json|
      assert_raises(Oj::ParseError, json) { Oj.load(json, mode: :strict) }
    end
    assert_equal("\u{10000}", Oj.load('"\\ud800\\udc00"', mode: :strict))
    assert_equal("\u{10FFFF}", Oj.load('"\\udbff\\udfff"', mode: :strict))
  end

  def test_unicode_long
    # tests buffer overflow
    json = %{"\\u019f\\u05e9\\u3074\\ud834\\udd1e #{'x' * 2000}"}
    obj = Oj.load(json)
    json2 = Oj.dump(obj, :ascii_only => true)
    assert_equal(json, json2)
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

  # The to_s of a BigDecimal element can change the array that is being dumped.
  # The dump has to follow the array as it is now and still write valid JSON.
  def test_array_changed_during_dump
    a      = nil
    change = nil
    obj    = BigDecimal('1.5')
    BigDecimal.alias_method(:oj_test_to_s, :to_s)
    BigDecimal.define_method(:to_s) do |*args|
      change.call
      oj_test_to_s(*args)
    end
    [2, 2000].each do |n|
      tail = Array.new(n) { |i| "s#{i}" }
      [
        [-> { a.clear }, [1.5]],
        [-> { a.pop(n - 1) }, [1.5, 's0']],
        [-> { a.push(true) if a.size == n + 1 }, [1.5, *tail, true]],
      ].each do |c, expect|
        [0, 2].each do |indent|
          a      = [obj, *tail]
          change = c
          json   = Oj.dump(a, mode: :strict, indent: indent)
          assert_equal(expect, Oj.load(json, mode: :strict), "#{n} elements, indent #{indent}")
        end
      end
    end
  ensure
    BigDecimal.remove_method(:to_s)
    BigDecimal.alias_method(:to_s, :oj_test_to_s)
    BigDecimal.remove_method(:oj_test_to_s)
  end

  def test_deep_nest
    begin
      n = 10_000
      Oj.strict_load(('[' * n) + (']' * n))
    rescue Exception => e
      refute(e.message)
    end
  end

  # Hash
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
    json = %{{"a\\nb":true,"c\\td":false}}
    obj = Oj.strict_load(json)
    assert_equal({"a\nb" => true, "c\td" => false}, obj)
  end

  def test_non_str_hash
    begin
      Oj.dump({ 1 => true, 0 => false })
    rescue Exception
      assert(true)
      return
    end
    assert(false, '*** expected an exception')
  end

  def test_bignum_object
    dump_and_load(7 ** 55, false)
  end

  # BigDecimal
  def test_bigdecimal_strict
    Oj.default_options = { :bigdecimal_load => true}
    dump_and_load(BigDecimal('3.14159265358979323846'), false)
  end

  def test_bigdecimal_load
    orig = BigDecimal('80.51')
    json = Oj.dump(orig, :mode => :strict, :bigdecimal_as_decimal => true)
    bg = Oj.load(json, :mode => :strict, :bigdecimal_load => true)
    assert_equal(BigDecimal, bg.class)
    assert_equal(orig, bg)
  end

  def test_json_object
    obj = Jeez.new(true, 58)
    begin
      Oj.dump(obj)
    rescue Exception
      assert(true)
      return
    end
    assert(false, '*** expected an exception')
  end

  def test_range
    begin
      Oj.dump(1..7)
    rescue Exception
      assert(true)
      return
    end
    assert(false, '*** expected an exception')
  end

  # Stream IO
  def test_io_string
    json = %{{
  "x":true,
  "y":58,
  "z": [1,2,3]
}
}
    input = StringIO.new(json)
    obj = Oj.strict_load(input)
    assert_equal({ 'x' => true, 'y' => 58, 'z' => [1, 2, 3]}, obj)
  end

  def test_safe_load_stringio_string_nil
    input = StringIO.new('{}')
    def input.string
      nil
    end
    assert_raises(TypeError) { Oj.safe_load(input) }
  end

  def test_safe_load_unseekable_file
    skip 'needs /proc/self/status' unless File.exist?('/proc/self/status')
    File.open('/proc/self/status') do |f|
      assert_raises(IOError) { Oj.safe_load(f) }
    end
  end

  def test_io_file
    filename = File.join(__dir__, 'open_file_test.json')
    File.write(filename, %{{
  "x":true,
  "y":58,
  "z": [1,2,3]
}
})
    f = File.new(filename)
    obj = Oj.strict_load(f)
    f.close()
    assert_equal({ 'x' => true, 'y' => 58, 'z' => [1, 2, 3]}, obj)
  end

  # An object that only responds to read() exercises the io_cb() reader path.
  def test_io_read_object
    json = %{{"x":true,"y":58,"z":[1,2,3]}}
    reader = Object.new
    reader.instance_variable_set(:@data, json.dup)
    def reader.read(len = nil)
      return nil if @data.empty?
      len ? @data.slice!(0, len) : @data.slice!(0, @data.length)
    end
    obj = Oj.strict_load(reader)
    assert_equal({ 'x' => true, 'y' => 58, 'z' => [1, 2, 3]}, obj)
  end

  # An IO whose read() returns more than the requested number of bytes used to
  # overflow the fixed-size reader buffer (SIGSEGV). It must raise cleanly.
  def test_io_read_over_length
    bad = Object.new
    def bad.read(_len = nil)
      'A' * 100_000
    end
    assert_raises(IOError) { Oj.strict_load(bad) }
  end

  def test_symbol
    json = Oj.dump(:abc)
    assert_equal('"abc"', json)
  end

  def test_time
    t = Time.local(2012, 1, 5, 23, 58, 7)
    begin
      Oj.dump(t)
    rescue Exception
      assert(true)
      return
    end
    assert(false, '*** expected an exception')
  end

  def test_class
    begin
      Oj.dump(StrictJuice)
    rescue Exception
      assert(true)
      return
    end
    assert(false, '*** expected an exception')
  end

  def test_module
    begin
      Oj.dump(TestModule)
    rescue Exception
      assert(true)
      return
    end
    assert(false, '*** expected an exception')
  end

  # symbol_keys option
  def test_symbol_keys
    json = %{{
  "x":true,
  "y":58,
  "z": [1,2,3]
}
}
    obj = Oj.strict_load(json, :symbol_keys => true)
    assert_equal({ :x => true, :y => 58, :z => [1, 2, 3]}, obj)
  end

  def test_symbol_keys_invalid_utf8
    skip 'TruffleRuby aborts when a Symbol is made from a broken String' if 'truffleruby' == RUBY_ENGINE
    assert_raises(EncodingError) { Oj.load(%({"\xFFab":1}).b, mode: :strict, symbol_keys: true) }
  end

  def test_symbol_keys_safe
    json = %{{
  "x":true,
  "y":58,
  "z": [1,2,3]
}
}
    obj = Oj.safe_load(json)
    assert_equal({ 'x' => true, 'y' => 58, 'z' => [1, 2, 3]}, obj)
  end

  # comments
  def test_comment_slash
    json = %{{
  "x":true,//three
  "y":58,
  "z": [1,2,
3 // six
]}
}
    obj = Oj.strict_load(json)
    assert_equal({ 'x' => true, 'y' => 58, 'z' => [1, 2, 3]}, obj)
  end

  def test_comment_c
    json = %{{
  "x"/*one*/:/*two*/true,
  "y":58,
  "z": [1,2,3]}
}
    obj = Oj.strict_load(json)
    assert_equal({ 'x' => true, 'y' => 58, 'z' => [1, 2, 3]}, obj)
  end

  def test_comment
    json = %{{
  "x"/*one*/:/*two*/true,//three
  "y":58/*four*/,
  "z": [1,2/*five*/,
3 // six
]
}
}
    obj = Oj.strict_load(json)
    assert_equal({ 'x' => true, 'y' => 58, 'z' => [1, 2, 3]}, obj)
  end

  def test_double
    json = %{{ "x": 1}{ "y": 2}}
    results = []
    Oj.load(json, :mode => :strict) { |x| results << x }

    assert_equal([{ 'x' => 1 }, { 'y' => 2 }], results)
  end

  def test_invalid_decimal_dot_start
    assert_raises(Oj::ParseError) {
      Oj.load('.123', mode: :strict)
    }
    assert_raises(Oj::ParseError) {
      Oj.load('-.123', mode: :strict)
    }
  end

  def test_invalid_decimal_dot_end
    json = '123.'
    assert_raises(Oj::ParseError) {
      Oj.load(json, mode: :strict)
    }
  end

  def test_invalid_integer_part
    %w(-01 01 00 -00 012 -012 - -e5 -.5 .5).each do |num|
      [num, "[#{num}]", %{{"a":#{num}}}, " #{num}"].each do |json|
        assert_raises(Oj::ParseError, "#{json.inspect}") {
          Oj.load(json, mode: :strict)
        }
        assert_raises(Oj::ParseError, "#{json.inspect} from an IO") {
          Oj.load(StringIO.new(json), mode: :strict)
        }
      end
    end
    assert_equal([0, -0, 0.5, -0.5, 10, 0.0, 105.0, -3], Oj.load('[0,-0,0.5,-0.5,10,0e0,1.05e2,-3]', mode: :strict))
    assert_equal([0, 10], Oj.load(StringIO.new('[0,10]'), mode: :strict))
  end

  def test_invalid_sign_and_fraction
    %w(+1 ++1234 +0 -+1 1. -2. 0.e1 2.e3 2.e+3 2.e-3 1.E5).each do |num|
      [num, "[#{num}]", %{{"a":#{num}}}, " #{num}"].each do |json|
        assert_raises(Oj::ParseError, "#{json.inspect}") {
          Oj.load(json, mode: :strict)
        }
        assert_raises(Oj::ParseError, "#{json.inspect} from an IO") {
          Oj.load(StringIO.new(json), mode: :strict)
        }
      end
    end
    Tempfile.create('oj_number') do |f|
      f.write('[+1]')
      f.flush
      assert_raises(Oj::ParseError) {
        Oj.load_file(f.path, mode: :strict)
      }
      f.truncate(0)
      f.rewind
      f.write('[1.]')
      f.flush
      assert_raises(Oj::ParseError) {
        Oj.load_file(f.path, mode: :strict)
      }
    end
    assert_equal([1.5, 20.0, -0.25, 2000.0, 0.02], Oj.load('[1.5,2.0e1,-0.25,2.0e3,2e-2]', mode: :strict))
    assert_equal([1.5, 20.0, 2000.0], Oj.load(StringIO.new('[1.5,2.0e1,2.0e3]'), mode: :strict))
  end

  # With bigdecimal_load: :fast these were loaded as if the exponent was 0.
  def test_exponent_without_digits
    ['1e', '1E', '1e+', '-1.5e-', '0e', "#{'9' * 30}e"].each do |num|
      [num, "[#{num}]", "[#{num},2]", "[#{num} 1]", %({"a":#{num}})].each do |json|
        [:auto, :fast, :float, :bigdecimal].each do |load|
          err = assert_raises(Oj::ParseError, "#{json} with #{load}") {
            Oj.load(json, mode: :strict, bigdecimal_load: load)
          }
          assert_match(/not a number/, err.message)
          err = assert_raises(Oj::ParseError, "#{json} with #{load} from an IO") {
            Oj.load(StringIO.new(json), mode: :strict, bigdecimal_load: load)
          }
          assert_match(/not a number/, err.message)
        end
      end
    end
    json = '[1e2,1E+2,1.5e-1,0e0,1e02]'
    [:auto, :fast, :float].each do |load|
      assert_equal([100.0, 100.0, 0.15, 0.0, 100.0], Oj.load(json, mode: :strict, bigdecimal_load: load))
      assert_equal([100.0, 100.0, 0.15, 0.0, 100.0], Oj.load(StringIO.new(json), mode: :strict, bigdecimal_load: load))
    end
  end

  def test_exponent_without_digits_in_other_modes
    ['[1e]', StringIO.new('[1e]')].each do |json|
      err = assert_raises(Oj::ParseError) { Oj.load(json, mode: :object, bigdecimal_load: :float) }
      assert_equal('Invalid float', err.message)
    end
  end

  def test_form_feed_is_not_whitespace
    ["\f1", "1\f", "[\f1]", "[1\f]", "[1\f,2]", %{{\f"a":1}}, %{{"a"\f:1}}, %{{"a":\f1}}, %{{"a":1\f}}].each do |json|
      assert_raises(Oj::ParseError, "#{json.inspect}") {
        Oj.load(json, mode: :strict)
      }
      assert_raises(Oj::ParseError, "#{json.inspect} from an IO") {
        Oj.load(StringIO.new(json), mode: :strict)
      }
    end
    assert_equal([1, 2], Oj.load(" [\t1,\r\n2 ] ", mode: :strict))
    assert_equal([1, 2], Oj.load(StringIO.new(" [\t1,\r\n2 ] "), mode: :strict))
  end

  def test_nul_after_document
    ["123\0", "[1]\0", %{{"a":1}\0}, %{"a"\0}, "true\0", "[1]\0 [2]", "\0 1", "1\0\0"].each do |json|
      assert_raises(Oj::ParseError, "#{json.inspect}") {
        Oj.load(json, mode: :strict)
      }
      assert_raises(Oj::ParseError, "#{json.inspect} from an IO") {
        Oj.load(StringIO.new(json), mode: :strict)
      }
    end
    assert_equal(123, Oj.load('123', mode: :strict))
    assert_equal(123, Oj.load(StringIO.new('123'), mode: :strict))
  end

  def test_nul_inside_document
    ["123\0 ", "[1\0]", "[1\0,2]"].each do |json|
      assert_raises(Oj::ParseError, "#{json.inspect}") {
        Oj.load(json, mode: :strict)
      }
      assert_raises(Oj::ParseError, "#{json.inspect} from an IO") {
        Oj.load(StringIO.new(json), mode: :strict)
      }
    end
  end

  def test_nul_from_pipe_and_file
    ["123\0", "123\0 ", "[1\0]", "[1]\0"].each do |json|
      IO.pipe do |r, w|
        w.write(json)
        w.close
        assert_raises(Oj::ParseError, "#{json.inspect} from a pipe") {
          Oj.load(r, mode: :strict)
        }
      end
      Tempfile.create('oj_nul') do |f|
        f.binmode
        f.write(json)
        f.close
        assert_raises(Oj::ParseError, "#{json.inspect} from a file") {
          Oj.load_file(f.path, mode: :strict)
        }
      end
    end
    IO.pipe do |r, w|
      w.write('[1,2]')
      w.close
      assert_equal([1, 2], Oj.load(r, mode: :strict))
    end
  end

  def test_form_feed_ends_line_comment
    json = "[1, // c\f2]"
    assert_equal([1, 2], Oj.load(json, mode: :strict))
    assert_equal([1, 2], Oj.load(StringIO.new(json), mode: :strict))
  end

  def test_nul_error_column
    err = assert_raises(Oj::ParseError) { Oj.load("[1]\0", mode: :strict) }
    assert_match(/\(after \) at line 1, column 4\b/, err.message)
    err = assert_raises(Oj::ParseError) { Oj.load(StringIO.new("[1]\0"), mode: :strict) }
    assert_match(/\(after \) at line 1, column 4\b/, err.message)
  end

  def test_form_feed_and_nul_in_other_modes
    assert_equal([1], Oj.load("[1\f]", mode: :object))
    assert_equal([1], Oj.load(StringIO.new("[1\f]"), mode: :object))
    assert_equal([1], Oj.load("[1]\0", mode: :object))
    assert_equal([1], Oj.load(StringIO.new("[1]\0"), mode: :object))
  end

  def test_io_returning_empty_string_at_eof
    reader = Class.new do
      def initialize(str)
        @io = StringIO.new(str)
      end

      def read(len)
        @io.read(len) || ''
      end
    end
    partial = Class.new(reader) do
      undef_method :read

      def readpartial(len)
        @io.read(len) || ''
      end
    end
    assert_equal([1], Oj.load(reader.new('[1]'), mode: :strict))
    assert_equal([1], Oj.load(partial.new('[1]'), mode: :strict))
    assert_raises(Oj::ParseError) { Oj.load(reader.new("[1]\0"), mode: :strict) }
  end

  def test_unescaped_control_characters
    (1..0x1f).each do |ord|
      long = "#{'x' * 21}#{ord.chr}#{'y' * 21}"
      [%{"a#{ord.chr}b"}, %{"#{long}"}, %{"\\n#{long}"}, %{{"a#{ord.chr}":1}}].each do |json|
        assert_raises(Oj::ParseError, "0x#{ord.to_s(16)} in #{json.inspect}") {
          Oj.load(json, mode: :strict)
        }
        assert_raises(Oj::ParseError, "0x#{ord.to_s(16)} in #{json.inspect} from an IO") {
          Oj.load(StringIO.new(json), mode: :strict)
        }
      end
    end
    assert_equal("a\u0001\tb", Oj.load('"a\\u0001\\tb"', mode: :strict))
  end

  def test_invalid_decimal_plus
    json = '+12'
    assert_raises(Oj::ParseError) {
      Oj.load(json, mode: :strict)
    }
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

  # snprintf() reports the length the output would have needed, and that was
  # used as the number of bytes to copy out of a 64 byte stack buffer. The
  # dumped String stops at the NUL the truncation left, but to_file writes the
  # whole length and so wrote the stack bytes that followed it.
  def test_float_format_wider_than_the_buffer
    json = Oj.dump([1.5, 2, 3], :mode => :strict, :float_format => '%.99f')
    assert_equal([1.5, 2, 3], Oj.load(json))

    Tempfile.create('strict_float_format.json') do |f|
      f.close

      Oj.to_file(f.path, [1.5, 2, 3], :mode => :strict, :float_format => '%.99f')
      written = File.binread(f.path)
      assert_nil(written.index("\0"), 'wrote past the end of the float buffer')
      assert_equal(json, written)
    end
  end

  # The format is handed to snprintf() with one double and nothing else, so a
  # directive asking for anything more took it from whatever was left in the
  # argument registers. %s read it as a pointer, %n wrote through it, and %p
  # and %x printed it.
  def test_float_format_directives
    ['%0.15g', '%.3f', '%e', '%E', '%g', '%G', '%a', '%A', '%lf', '%+f', '% f', '%#f',
     '%-9f', '%09f', '%.f', '%99f', '%9999f', 'x%fy', '%f%%', '%%f', '', 'plain'].each do |fmt|
      Oj.dump(1.5, :mode => :strict, :float_format => fmt)
    end

    ['%s', '%n', '%p', '%d', '%i', '%x', '%c', '%hn', '%Lf', '%1$f', '%*f', '%f%f', '%', "%\0f"].each do |fmt|
      assert_raises(ArgumentError, fmt) { Oj.dump(1.5, :mode => :strict, :float_format => fmt) }
    end
  end

  # :float_precision of 0 leaves :float_format empty, and Oj.default_options is
  # commonly saved and put back.
  def test_float_format_default_options_round_trip
    Oj.default_options = {:float_precision => 0}
    assert_equal('', Oj.default_options[:float_format])
    Oj.default_options = Oj.default_options

    Oj.default_options = {:float_precision => 16}
    assert_equal('%0.16g', Oj.default_options[:float_format])
    Oj.default_options = Oj.default_options
  end

  def test_cached_keys_with_nul
    [false, true].each do |symbol_keys|
      300.times do |i|
        suffix = format('%06d', i)
        key    = "k\u0000#{suffix}"
        doc    = Oj.load(%({"k\\u0000#{suffix}":1}), :mode => :strict, :cache_keys => true, :symbol_keys => symbol_keys)
        assert_equal([symbol_keys ? key.to_sym : key], doc.keys)
      end
    end
  end

  def test_cached_strings_with_nul
    300.times do |i|
      suffix = format('%03d', i)
      assert_equal(["a\u0000#{suffix}"], Oj.load(%(["a\\u0000#{suffix}"]), :mode => :strict, :cache_str => 6))
    end
  end

  def test_nested_arrays_with_string_indent
    deep = 1
    pair = 1
    40.times do
      deep = [deep]
      pair = [pair, 1]
      [deep, pair].each do |obj|
        assert_equal(obj, Oj.load(Oj.dump(obj, mode: :strict, indent: "\t" * 8), mode: :strict))
      end
    end
  end

  def test_hash_class_not_a_hash
    json = '{"a":1,"b":"x","c":{"d":true}}'
    expect = [['a', 1], ['b', 'x'], ['c', [['d', true]]]]
    assert_equal(expect, Oj.load(json, mode: :strict, hash_class: Pairs).to_a)
    assert_equal(expect, Oj.load(json, mode: :null, hash_class: Pairs).to_a)
    assert_equal(expect, Oj.load(StringIO.new(json), mode: :strict, hash_class: Pairs).to_a)
    assert_raises(NoMethodError) { Oj.load(json, mode: :strict, hash_class: Class.new) }

    Oj.default_options = { hash_class: Pairs }
    assert_equal(expect, Oj.safe_load(json).to_a)
  end

  # An escaped string over 1 KiB is unescaped in a heap buffer.
  def test_raise_after_long_escaped_string
    json = %({"k":"\\n#{'a' * 2000}"})
    assert_raises(ArgumentError) { Oj.load(json, mode: :strict, hash_class: RaisingPairs) }
    assert_raises(ArgumentError) { Oj.load(OneReadIO.new(json), mode: :strict, hash_class: RaisingPairs) }
    assert_raises(IOError) { Oj.load(OneReadIO.new(json[0, 1500]), mode: :strict) }
  end

  def test_lone_surrogate_raises_with_ascii_escape
    lone_surrogates.each do |name, str|
      assert_raises(EncodingError, "lone #{name} surrogate with :ascii") do
        Oj.dump(str, :mode => :strict, :escape_mode => :ascii)
      end
    end
  end

  def test_lone_surrogate_raises_with_xss_safe_escape
    lone_surrogates.each do |name, str|
      assert_raises(EncodingError, "lone #{name} surrogate with :xss_safe") do
        Oj.dump(str, :mode => :strict, :escape_mode => :xss_safe)
      end
    end
  end

  def test_astral_pair_still_escapes_and_round_trips
    json = Oj.dump("\u{1F600}", :mode => :strict, :escape_mode => :ascii)

    assert_equal(%{"\\ud83d\\ude00"}, json)
    assert_equal("\u{1F600}", Oj.strict_load(json))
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
        Oj.dump(str, :mode => :strict, :escape_mode => :ascii)
      end
    end
  end

  def test_overlong_scalars_raise_with_xss_safe_escape
    invalid_unicode_scalars.each do |name, str|
      assert_raises(EncodingError, "#{name} with :xss_safe") do
        Oj.dump(str, :mode => :strict, :escape_mode => :xss_safe)
      end
    end
  end

  def test_boundary_scalars_still_escape_and_round_trip
    boundary_scalars.each do |str, escaped|
      [:ascii, :xss_safe].each do |esc|
        json = Oj.dump(str, :mode => :strict, :escape_mode => esc)

        assert_equal(%{"#{escaped}"}, json)
        assert_equal(str, Oj.strict_load(json))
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

  def test_invalid_unicode_raises_with_unicode_xss_escape
    invalid_unicode_scalars.merge(lone_surrogates).each do |name, str|
      assert_raises(EncodingError, "#{name} as a value") do
        Oj.dump(str, :mode => :strict, :escape_mode => :unicode_xss)
      end
      assert_raises(EncodingError, "#{name} as a key") do
        Oj.dump({ str => 1 }, :mode => :strict, :escape_mode => :unicode_xss)
      end
    end
  end

  def test_valid_unicode_is_unchanged_with_unicode_xss_escape
    valid_unicode_scalars.each do |str|
      json = Oj.dump(str, :mode => :strict, :escape_mode => :unicode_xss)

      assert_equal(%|"#{str}"|, json)
      assert_equal(str, Oj.strict_load(json))
      assert_equal(%|{"#{str}":1}|, Oj.dump({ str => 1 }, :mode => :strict, :escape_mode => :unicode_xss))
    end
  end

  # The first and last code point of each UTF-8 length and both sides of the
  # surrogate range.
  def valid_unicode_scalars
    ["\u007F", "\u0080", "\u07FF", "\u0800", "\uD7FF", "\uE000", "\uFFFF", "\u{10000}", "\u{10FFFF}"]
  end

  def test_strict_load_ignores_default_mode
    orig = Oj.default_options
    [:object, :null, :compat, :wab, :custom, :rails].each do |mode|
      Oj.default_options = { :mode => mode }
      err_class = (mode == :compat || mode == :rails) ? EncodingError : Oj::ParseError
      assert_raises(err_class, "strict_load('+1') with default mode #{mode}") { Oj.strict_load('+1') }
      assert_raises(err_class, "strict_load('1.') with default mode #{mode}") { Oj.strict_load('1.') }
      assert_raises(err_class, "strict_load('\"\\x41\"') with default mode #{mode}") { Oj.strict_load('"\x41"') }
    end

    Oj.default_options = { :mode => :compat }
    assert_instance_of(Float, Oj.strict_load('0.12345678901234567890'))
    assert_raises(Oj::ParseError) { Oj.strict_load('+1', :mode => :strict) }
  ensure
    Oj.default_options = orig
  end

  def test_strict_load_preserves_error_with_empty_string_false
    err = assert_raises(Oj::ParseError) { Oj.strict_load('+1', :empty_string => false) }
    assert_match(/not a number/, err.message)
    refute_match(/Empty input/, err.message)

    err2 = assert_raises(Oj::ParseError) { Oj.load('+1', :mode => :strict, :empty_string => false) }
    assert_match(/not a number/, err2.message)
    refute_match(/Empty input/, err2.message)
  end

  def dump_and_load(obj, trace=false)
    json = Oj.dump(obj, :indent => 2)
    puts json if trace
    loaded = Oj.strict_load(json)
    if obj.nil?
      assert_nil(loaded)
    else
      assert_equal(obj, loaded)
    end
    loaded
  end

end
