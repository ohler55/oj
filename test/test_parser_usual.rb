#!/usr/bin/env ruby
# frozen_string_literal: true

$LOAD_PATH << __dir__

require 'helper'
require 'tempfile'

class UsualTest < Minitest::Test

  # The parser is allocated before the mode and the options are looked at, and
  # it used to be handed to the GC only after, so every one of these raises left
  # the parser and whatever its delegate had allocated behind. rake
  # test:valgrind is what catches that.
  def test_new_with_arguments_it_does_not_take
    20.times do
      assert_raises(ArgumentError) { Oj::Parser.new(:nope) }
      assert_raises(ArgumentError) { Oj::Parser.new(1) }
      assert_raises(ArgumentError) { Oj::Parser.new(:usual, nope: 1) }
      assert_raises(TypeError) { Oj::Parser.new(:usual, create_id: 12) }
      assert_raises(TypeError) { Oj::Parser.new(:usual, capacity: :nope) }
    end
  end

  # :object is still in the accepted-mode list but has no delegate yet. The arm
  # used to be empty, so construction succeeded with start left NULL and the
  # first parse segfaulted.
  def test_object_mode_raises_instead_of_segfaulting
    [:object, 'object'].each do |mode|
      error = assert_raises(ArgumentError) { Oj::Parser.new(mode).parse('{}') }

      assert_equal(':object mode is not yet implemented', error.message)
    end
  end

  def test_nil
    parser = Oj::Parser.new(:usual)

    error = assert_raises(EncodingError) { parser.parse('nil') }
    assert_match(/expected null/i, error.message)
  end

  def test_incomplete_null
    parser = Oj::Parser.new(:usual)

    error = assert_raises(EncodingError) { parser.parse('nul') }
    assert_match(/expected null/i, error.message)
  end

  def test_incomplete_false
    parser = Oj::Parser.new(:usual)

    error = assert_raises(EncodingError) { parser.parse('fal') }
    assert_match(/expected false/i, error.message)
  end

  def test_incomplete_true
    parser = Oj::Parser.new(:usual)

    error = assert_raises(EncodingError) { parser.parse('tru') }
    assert_match(/expected true/i, error.message)
  end

  def test_incomplete_number
    parser = Oj::Parser.new(:usual)

    ['-', '1.', '-1.', '1e', '1E', '1e+', '1e-', '1.5e', '1.5e-',
     '12345678901234567890.', '12345678901234567890e', '12345678901234567890e+'].each { |s|
      error = assert_raises(EncodingError, s) { parser.parse(s) }
      assert_match(/incomplete number/i, error.message, s)
    }
    assert_equal(-1, parser.parse('-1'))
    assert_equal(1.5, parser.parse('1.5'))
    assert_equal(1.5e-1, parser.parse('1.5e-1'))
    assert_equal(BigDecimal('12345678901234567890e+5'), parser.parse('12345678901234567890e+5'))
  end

  def test_unclosed_string
    parser = Oj::Parser.new(:usual)

    error = assert_raises(EncodingError) { parser.parse('"foo') }
    assert_match(/quoted string not terminated/i, error.message)
  end

  def test_unclosed_object_key
    parser = Oj::Parser.new(:usual)

    error = assert_raises(EncodingError) { parser.parse('{"foo') }
    assert_match(/quoted string not terminated/i, error.message)
  end

  def test_truncated_inputs_match_across_parse_load_and_file
    cases = [
      ['"abc', /quoted string not terminated/i],
      ['{"a', /quoted string not terminated/i],
      ['{"a":"b', /quoted string not terminated/i],
      ['"\\', /quoted string not terminated/i],
      ['"\\u00', /quoted string not terminated/i],
      ['"\\ud83d', /quoted string not terminated/i],
      ['"\\ud83d\\', /quoted string not terminated/i],
      [['22c3'].pack('H*'), /quoted string not terminated/i],
      ['"a" "b', /quoted string not terminated/i],
      ['tru', /expected true/i],
      ['fal', /expected false/i],
      ['nul', /expected null/i],
      ['-', /incomplete number/i],
      ['1.', /incomplete number/i],
      ['1e+', /incomplete number/i],
      ['{"a":tru', /expected true/i],
    ]

    cases.each do |json, pattern|
      error = assert_raises(EncodingError, json.inspect) { Oj::Parser.new(:usual).parse(json.dup) }
      assert_match(pattern, error.message, "parse #{json.inspect}")

      error = assert_raises(EncodingError, json.inspect) { Oj::Parser.new(:usual).load(StringIO.new(json)) }
      assert_match(pattern, error.message, "load #{json.inspect}")

      Tempfile.create('usual_truncated.json') do |f|
        f.binmode
        f.write(json)
        f.close
        error = assert_raises(EncodingError, json.inspect) { Oj::Parser.new(:usual).file(f.path) }
        assert_match(pattern, error.message, "file #{json.inspect}")
      end
    end
  end

  def test_load_string_split_across_reads
    [
      [['"ab', 'c"'], 'abc'],
      [['"ab\\', 'n"'], "ab\n"],
      [['"\\u00', '41"'], 'A'],
      [[['22c3'].pack('H*'), ['a922'].pack('H*')], 'é'],
    ].each do |parts, expected|
      chunks = parts.dup
      reader = Object.new
      reader.define_singleton_method(:eof?) { chunks.empty? }
      reader.define_singleton_method(:readpartial) { |_size, buf| buf.replace(chunks.shift) }
      assert_equal(expected, Oj::Parser.new(:usual).load(reader))
    end
  end

  # A number at the top level was added at the end of each block read, so a
  # number split across two reads was cut at the end of the first read.
  def test_top_level_number_split_across_reads
    reader_for = lambda do |parts|
      chunks = parts.dup
      reader = Object.new
      reader.define_singleton_method(:eof?) { chunks.empty? }
      reader.define_singleton_method(:readpartial) { |_size, buf| buf.replace(chunks.shift) }
      reader
    end
    parser = Oj::Parser.new(:usual)

    [
      [%w[12 34], 1234],
      [['-12', '.5e3'], -12_500.0],
      [%w[12345678901 234567890123], BigDecimal('12345678901234567890123')],
      [['12 3', '45 ', '6'], [12, 345, 6]],
      [['12', ' 34'], [12, 34]],
      [%w[1 2 3], 123],
    ].each do |parts, expected|
      assert_equal(expected, parser.load(reader_for.call(parts)), parts.inspect)
      assert_equal(expected, parser.parse(parts.join), parts.inspect)
    end
    error = assert_raises(EncodingError) { parser.load(reader_for.call(['12', '.'])) }
    assert_match(/incomplete number/i, error.message)

    # Files are read in blocks of 16384 bytes.
    Tempfile.create(['usual', '.json']) do |f|
      f.write((' ' * 16_382) + '123456')
      f.close

      assert_equal(123_456, parser.file(f.path))
    end
  end

  # The parse loop stops at a NUL byte, so what came after one was not read.
  def test_nul_byte
    [Oj::Parser.new(:usual), Oj::Parser.new(:validate), Oj::Parser.new(:saj)].each do |parser|
      ["[1,2]\0{\"more\":true}", "[1,2]\0", "\0[1,2]", "[1,\0 2]", "12\0", "1\0 2"].each do |json|
        error = assert_raises(EncodingError, json.inspect) { parser.parse(json.dup) }
        assert_match(/unexpected NUL byte/i, error.message, json.inspect)

        error = assert_raises(EncodingError, json.inspect) { parser.load(StringIO.new(json.dup)) }
        assert_match(/unexpected NUL byte/i, error.message, json.inspect)

        Tempfile.create('usual_nul.json') do |f|
          f.binmode
          f.write(json)
          f.close
          error = assert_raises(EncodingError, json.inspect) { parser.file(f.path) }
          assert_match(/unexpected NUL byte/i, error.message, json.inspect)
        end
      end
      assert_raises(EncodingError) { parser.parse("\"a\0b\"") }
      assert_raises(EncodingError) { parser.parse("{\"a\0\":1}") }
    end
    # An escaped NUL in a string is still fine.
    assert_equal(["a\u0000b"], Oj::Parser.new(:usual).parse('["a\\u0000b"]'))
  end

  def test_not_closed_top_level_object
    parser = Oj::Parser.new(:usual)

    assert_raises(EncodingError) { parser.parse('{') }
  end

  def test_not_closed_top_level_array
    parser = Oj::Parser.new(:usual)

    assert_raises(EncodingError) { parser.parse('[') }
  end

  def test_missing_object_value
    parser = Oj::Parser.new(:usual)

    assert_raises(EncodingError) { parser.parse('{"a":}') }
    assert_raises(EncodingError) { parser.parse('{"a":1,"b":}') }
    assert_raises(EncodingError) { parser.parse('[{"a" : }]') }
    assert_equal({}, parser.parse('{}'))
    assert_equal([], parser.parse('[]'))
    assert_equal({ 'a' => {} }, parser.parse('{"a":{}}'))
  end

  def test_escaped_surrogate_pair
    parser = Oj::Parser.new(:usual)

    assert_equal("\u{1F600}", parser.parse('"\\uD83D\\uDE00"'))
    assert_equal("a\u{1F600}b", parser.parse('"a\\ud83d\\ude00b"'))
    assert_equal({ "\u{1F600}" => 1 }, parser.parse('{"\\uD83D\\uDE00":1}'))
    assert_equal("\u00e9\u{10437}", parser.parse('"\\u00e9\\uD801\\uDC37"'))
    assert_predicate(parser.parse('"\\uD83D\\uDE00"'), :valid_encoding?)
  end

  # A surrogate escape that is not half of a pair used to give a String that
  # is not valid UTF-8.
  def test_escaped_lone_surrogate
    usual    = Oj::Parser.new(:usual)
    validate = Oj::Parser.new(:validate)

    [
      '\\ud800',
      '\\udc00',
      '\\ud800A',
      '\\ud800\\n',
      '\\ud800\\u0041',
      '\\ud800\\ud800',
      '\\udc00\\ud800',
      '\\udc00\\udc00',
      '\\ud800\\ue000',
      "\xED\xA0\xBD\\ude00",
    ].each do |str|
      [%(["#{str}"]), %({"#{str}":1})].each do |json|
        e = assert_raises(EncodingError, json) { usual.parse(json) }
        assert_match(/invalid escaped character/, e.message)
        assert_raises(EncodingError, json) { validate.parse(json) }
      end
    end
    assert_equal(["\u{1F600}"], usual.parse('["\\ud83d\\ude00"]'))
    assert_equal(["\u{D7FF}\u{E000}"], usual.parse('["\\ud7ff\\ue000"]'))
  end

  def test_escaped_surrogate_pair_split_by_reads
    load = lambda do |*parts|
      reader = Object.new
      reader.define_singleton_method(:eof?) { parts.empty? }
      reader.define_singleton_method(:readpartial) { |_size, buf| buf.replace(parts.shift) }
      Oj::Parser.new(:usual).load(reader)
    end

    assert_equal(["\u{1F600}"], load.call('["\\ud83d', '\\ude00"]'))
    assert_equal(["\u{1F600}"], load.call('["\\ud8', '3d\\', 'ude', '00"]'))
    assert_raises(EncodingError) { load.call('["\\ud83d', 'a"]') }
    assert_raises(EncodingError) { load.call('["\\ud83d\\', 'n"]') }
    assert_raises(EncodingError) { load.call('["\\ud83d\\u', '0041"]') }
  end

  def test_value_after_number_and_space
    parser = Oj::Parser.new(:usual)

    assert_raises(EncodingError) { parser.parse('[1 2]') }
    assert_raises(EncodingError) { parser.parse('[1 2,3]') }
    assert_raises(EncodingError) { parser.parse("[1\n2]") }
    assert_equal([1, 2], parser.parse("[1 ,2\n]"))
    assert_equal(1, parser.parse('1 '))
    assert_equal([1, 2, 3], parser.parse("1 2\n3"))
  end

  def test_zero_with_exponent
    parser = Oj::Parser.new(:usual)

    ['0e1', '0E1', '0e+1', '0e-1', '0e0', '0e01'].each { |s|
      assert_equal(0.0, parser.parse(s), s)
    }
    assert_equal([0.0, 1], parser.parse('[0e1,1]'))
    assert_equal({ 'a' => 0.0 }, parser.parse('{"a":0E-2}'))
    assert_raises(EncodingError) { parser.parse('[0e]') }
    assert_raises(EncodingError) { parser.parse('[0e+,1]') }
  end

  def test_primitive
    p = Oj::Parser.new(:usual)
    [
      ['true', true],
      ['false', false],
      ['123', 123],
      ['1.25', 1.25],
      ['"abc"', 'abc'],
    ].each { |x|
      doc = p.parse(x[0])
      assert_equal(x[1], doc)
    }
  end

  def test_big
    p = Oj::Parser.new(:usual)
    doc = p.parse('12345678901234567890123456789')
    assert_equal(BigDecimal, doc.class)
    doc = p.parse('1234567890.1234567890123456789')
    assert_equal(BigDecimal, doc.class)
  end

  def test_big_negative_integer
    p = Oj::Parser.new(:usual)
    ['-12345678901234567890', '-9223372036854775809', '-1234567890123456789012345'].each { |s|
      assert_equal(BigDecimal(s), p.parse(s), s)
    }
    assert_equal([BigDecimal('-12345678901234567890'), 1], p.parse('[-12345678901234567890,1]'))
  end

  def test_big_integer_part_with_fraction
    p = Oj::Parser.new(:usual)
    ['123456789012345678.5', '-123456789012345678.5', '1234567890123456.75', '123456789012345680.0'].each { |s|
      assert_equal(BigDecimal(s), p.parse(s), s)
    }
  end

  def test_fraction_digits_past_the_limit
    skip 'too slow under valgrind' if ENV['RUBY_MEMCHECK_RUNNING']
    skip 'needs over 2GB on TruffleRuby' unless 'ruby' == RUBY_ENGINE

    zeros = '0' * 16_384
    parts = ['[0.', *([zeros] * 131_072), '12345678901234567890]']
    reader = Object.new
    reader.define_singleton_method(:eof?) { parts.empty? }
    reader.define_singleton_method(:readpartial) { |_size, buf| buf.replace(parts.shift) }
    e = assert_raises(EncodingError) { Oj::Parser.new(:usual).load(reader) }
    assert_match(/too many fraction digits/, e.message)
  end

  # The exponent is an int16_t, and it used to be narrowed before it was
  # compared against MAX_EXP, so a wrapped value passed the bound and the
  # digits after the wrap chose the result.
  def test_exponent_past_the_limit
    p = Oj::Parser.new(:usual)
    [
      ['1e327683', BigDecimal('1e327683')],
      ['1e32768', BigDecimal('1e32768')],
      ['1e-327683', BigDecimal('1e-327683')],
      ['1e-32768', BigDecimal('1e-32768')],
      ['1e4933', BigDecimal('1e4933')],
    ].each do |json, expected|
      doc = p.parse(json)
      assert_equal(BigDecimal, doc.class, json)
      assert_equal(expected, doc, json)
    end
  end

  def test_array
    p = Oj::Parser.new(:usual)
    [
      ['[]', []],
      ['[false]', [false]],
      ['[true,false]', [true, false]],
      ['[[]]', [[]]],
      ['[true,[],false]', [true, [], false]],
      ['[true,[true],false]', [true, [true], false]],
    ].each { |x|
      doc = p.parse(x[0])
      assert_equal(x[1], doc)
    }
  end

  def test_hash
    p = Oj::Parser.new(:usual)
    [
      ['{}', {}],
      ['{"a": null}', {'a' => nil}],
      ['{"t": true, "f": false, "s": "abc"}', {'t' => true, 'f' => false, 's' => 'abc'}],
      ['{"a": {}}', {'a' => {}}],
      ['{"a": {"b": 2}}', {'a' => {'b' => 2}}],
      ['{"a": [true]}', {'a' => [true]}],
    ].each { |x|
      doc = p.parse(x[0])
      assert_equal(x[1], doc)
    }
  end

  def test_symbol_keys
    p = Oj::Parser.new(:usual)
    refute(p.symbol_keys)
    p.symbol_keys = true
    doc = p.parse('{"a": true, "b": false}')
    assert_equal({a: true, b: false}, doc)
  end

  def test_symbol_keys_set_again
    p = Oj::Parser.new(:usual)
    3.times do
      p.symbol_keys = true
      assert_equal({a: true}, p.parse('{"a": true}'))
    end
  end

  def test_strings
    p = Oj::Parser.new(:usual)
    doc = p.parse('{"ぴ": "", "ぴ ": "x", "c": "ぴーたー", "d": " ぴーたー "}')
    assert_equal({'ぴ' => '', 'ぴ ' => 'x', 'c' => 'ぴーたー', 'd' => ' ぴーたー '}, doc)
  end

  def test_capacity
    p = Oj::Parser.new(:usual, capacity: 1000)
    assert_equal(4096, p.capacity)
    p.capacity = 5000
    assert_equal(5000, p.capacity)
  end

  def test_decimal
    p = Oj::Parser.new(:usual)
    assert_equal(:auto, p.decimal)
    doc = p.parse('1.234567890123456789')
    assert_equal(BigDecimal, doc.class)
    assert_equal('0.1234567890123456789e1', doc.to_s)
    doc = p.parse('1.25')
    assert_equal(Float, doc.class)

    p.decimal = :float
    assert_equal(:float, p.decimal)
    doc = p.parse('1.234567890123456789')
    assert_equal(Float, doc.class)

    p.decimal = :bigdecimal
    assert_equal(:bigdecimal, p.decimal)
    doc = p.parse('1.234567890123456789')
    assert_equal(BigDecimal, doc.class)
    doc = p.parse('1.25')
    assert_equal(BigDecimal, doc.class)
    assert_equal('0.125e1', doc.to_s)

    p.decimal = :ruby
    assert_equal(:ruby, p.decimal)
    doc = p.parse('1.234567890123456789')
    assert_equal(Float, doc.class)
  end

  # With decimal: :bigdecimal a short number used to be rounded to a Float and
  # then to 6 digits before the BigDecimal was made.
  def test_decimal_bigdecimal_precision
    p = Oj::Parser.new(:usual, decimal: :bigdecimal)
    %w[1234567.89 -1234567.89 1.23456789012 0.000001234567 19.99 12.5E-3 1e5 1.5e400 1.5e-400 1.5e4932 0.00000000000000000001e-4932 -0.0].each do |s|
      [p.parse(s), p.parse("[#{s}]")[0], p.parse(%|{"a":#{s}}|)['a']].each do |doc|
        assert_equal(BigDecimal, doc.class, s)
        assert_equal(BigDecimal(s), doc, s)
        assert_equal(BigDecimal(s).sign, doc.sign, s)
      end
    end
  end

  # The exponent used to be an int, so a number with about 2**31 zeros after
  # the decimal point loaded as a huge number.
  def test_decimal_bigdecimal_many_fraction_zeros
    skip 'too slow under valgrind' if ENV['RUBY_MEMCHECK_RUNNING']
    skip 'needs over 2GB on TruffleRuby' unless 'ruby' == RUBY_ENGINE

    zeros = '0' * 16_384
    parts = ['[0.', *([zeros] * 131_072), '5]']
    reader = Object.new
    reader.define_singleton_method(:eof?) { parts.empty? }
    reader.define_singleton_method(:readpartial) { |_size, buf| buf.replace(parts.shift) }
    doc = Oj::Parser.new(:usual, decimal: :bigdecimal).load(reader)
    assert_equal(BigDecimal('5e-2147483649'), doc[0])
  end

  def test_multi_parse
    p = Oj::Parser.new(:usual)
    out = []
    p.parse('{"a":1}{"b":{"x":2}} {"c":3}') { |j| out.push(j) }
    assert_equal([{'a'=>1}, {'b'=>{'x'=>2}},{'c'=>3}], out)
  end

  def test_multi_load
    p = Oj::Parser.new(:usual)
    out = []
    r, w = IO.pipe
    thread = Thread.new do
      ['{"a":1}', '{"b":{"x"', ':2}}{"c":', '3}'].each { |seg|
        w.write(seg)
        sleep(0.1)
      }
      w.close
    end
    p.load(r) { |j| out.push(j) }
    r.close
    thread.join
    assert_equal([{'a'=>1}, {'b'=>{'x'=>2}},{'c'=>3}], out)
  end

  def test_load_invalid
    p = Oj::Parser.new(:usual)
    assert_raises(EncodingError) { p.load(StringIO.new('[1,]')) }
    assert_equal([1], p.load(StringIO.new('[1]')))
  end

  def test_load_keeps_eof_error_from_a_callback
    p = Oj::Parser.new(:usual, create_id: '^')
    CallsBack.callback = -> { raise EOFError }
    assert_raises(EOFError) { p.load(StringIO.new('[{"^":"UsualTest::CallsBack"},2]')) }
    assert_equal([1], p.load(StringIO.new('[1]')))
  ensure
    CallsBack.callback = nil
  end

  def test_load_from_a_reader_without_eof
    reader_for = lambda do |json, eof|
      io = StringIO.new(json)
      reader = Object.new
      reader.define_singleton_method(:readpartial) { |n, buf| io.readpartial(n, buf) }
      reader.define_singleton_method(:eof?, &eof)
      reader
    end
    p = Oj::Parser.new(:usual)
    assert_equal({ 'a' => 1 }, p.load(reader_for.call('{"a":1}', -> { false })))
    assert_raises(EncodingError) { p.load(reader_for.call('[1,2', -> { false })) }
    assert_equal([1], p.load(reader_for.call('[1]', -> { raise EOFError })))
  end

  def test_omit_null
    p = Oj::Parser.new(:usual)
    p.omit_null = true
    doc = p.parse('{"a":true,"b":null}')
    assert_equal({'a'=>true}, doc)
    doc = p.parse('{"a":"x","é":null,"éb":null}')
    assert_equal({'a'=>'x'}, doc)

    p.omit_null = false
    doc = p.parse('{"a":true,"b":null}')
    assert_equal({'a'=>true, 'b'=>nil}, doc)
  end

  class MyArray < Array
  end

  def test_array_class
    p = Oj::Parser.new(:usual)
    p.array_class = MyArray
    assert_equal(MyArray, p.array_class)
    doc = p.parse('[true]')
    assert_equal(MyArray, doc.class)
  end

  class MyHash < Hash
  end

  def test_hash_class
    p = Oj::Parser.new(:usual)
    p.hash_class = MyHash
    assert_equal(MyHash, p.hash_class)
    doc = p.parse('{"a":true}')
    assert_equal(MyHash, doc.class)
  end

  def test_hash_class_set_once_per_key
    recording = Class.new(Hash) do
      attr_reader :calls

      def []=(key, value)
        (@calls ||= []) << [key, value]
        super
      end
    end
    p = Oj::Parser.new(:usual, hash_class: recording)
    doc = p.parse(%{{"x":"a","café":1,"éa":2,"k\\n":3}})
    assert_equal([['x', 'a'], ['café', 1], ['éa', 2], ["k\n", 3]], doc.calls)
  end

  def test_long_keys_freed_after_a_failed_parse
    key = 'k' * 40
    raising = Class.new(Hash) do
      def []=(*)
        raise ArgumentError
      end
    end
    p = Oj::Parser.new(:usual, hash_class: raising)
    assert_raises(ArgumentError) { p.parse(%({"#{key}":1,"#{key}2":2})) }
    p = Oj::Parser.new(:usual)
    assert_raises(EncodingError) { p.parse(%({"#{key}":1,)) }
    assert_equal({ key => 1 }, p.parse(%({"#{key}":1})))
    p = Oj::Parser.new(:usual, create_id: '^')
    json = %({"^":"UsualTest::CallsBack","#{key}":1})
    assert_instance_of(CallsBack, p.parse(json))
    CallsBack.callback = -> { raise ArgumentError }
    assert_raises(ArgumentError) { p.parse(json) }
  ensure
    CallsBack.callback = nil
  end

  def test_long_symbol_keys_freed_after_a_failed_parse
    skip 'TruffleRuby aborts when a Symbol is made from a broken String' if 'truffleruby' == RUBY_ENGINE
    key = 'k' * 40
    p = Oj::Parser.new(:usual, symbol_keys: true)
    assert_raises(EncodingError) { p.parse(%({"#{key}":1,"#{key}\xED\xA0\x80":2})) }
  end

  def test_empty
    p = Oj::Parser.new(:usual)
    p.raise_on_empty = false
    doc = p.parse('  ')
    assert_nil(doc)

    p.raise_on_empty = true
    assert_raises(Oj::ParseError) { p.parse('  ') }
  end

  class MyClass
    attr_accessor :a
    attr_accessor :b

    def to_s
      "#{self.class}{a: #{@a} b: #{b}}"
    end
  end

  class MyClass2 < MyClass
    def self.json_create(arg)
      obj = new
      obj.a = arg['a']
      obj.b = arg['b']
      obj
    end
  end

  class CallsBack
    class << self
      attr_accessor :callback
    end

    def self.json_create(_arg)
      callback&.call
      new
    end
  end

  def test_create_id
    p = Oj::Parser.new(:usual)
    p.create_id = '^'
    doc = p.parse('{"a":true}')
    assert_equal(Hash, doc.class)
    doc = p.parse('{"a":true,"^":"UsualTest::MyClass","b":false}')
    assert_equal('UsualTest::MyClass{a: true b: false}', doc.to_s)

    doc = p.parse('{"a":true,"^":"UsualTest::MyClass2","b":false}')
    assert_equal('UsualTest::MyClass2{a: true b: false}', doc.to_s)

    p.hash_class = MyHash
    assert_equal(MyHash, p.hash_class)
    doc = p.parse('{"a":true}')
    assert_equal(MyHash, doc.class)

    doc = p.parse('{"a":true,"^":"UsualTest::MyClass","b":false}')
    assert_equal('UsualTest::MyClass{a: true b: false}', doc.to_s)

    p.create_id = 'class'
    doc = p.parse('{"a":true,"class":"UsualTest::MyClass","b":false}')
    assert_equal('UsualTest::MyClass{a: true b: false}', doc.to_s)
  end

  def test_escaped_create_id_without_a_class_name
    p = Oj::Parser.new(:usual, create_id: '^')
    doc = p.parse(%{{"a":"UsualTest::MyClass","\\u005e":null}})
    assert_equal({ 'a' => 'UsualTest::MyClass', '^' => nil }, doc)
  end

  def test_option_change_while_parsing
    p = Oj::Parser.new(:usual, create_id: '^', symbol_keys: true)
    json = '{"^":"UsualTest::CallsBack","a":1}'
    [
      -> { p.symbol_keys = false },
      -> { p.public_send("symbol_keys=\0x", false) },
      -> { p.just_one = true },
    ].each do |change|
      CallsBack.callback = change
      e = assert_raises(RuntimeError) { p.parse(json) }
      assert_equal("can't change Oj::Parser options while it is in use", e.message)
    end
    CallsBack.callback = nil
    assert_instance_of(CallsBack, p.parse(json))
    p.symbol_keys = false
    refute(p.symbol_keys)
  ensure
    CallsBack.callback = nil
  end

  def test_parse_while_parsing
    p = Oj::Parser.new(:usual, create_id: '^')
    json = '{"^":"UsualTest::CallsBack","a":1}'
    Tempfile.create(['usual', '.json']) do |f|
      f.write(json)
      f.close
      parses = [-> { p.parse(json) }, -> { p.load(StringIO.new(json)) }, -> { p.file(f.path) }]
      parses.each do |outer|
        parses.each do |inner|
          CallsBack.callback = inner
          e = assert_raises(RuntimeError) { outer.call }
          assert_equal("can't parse with an Oj::Parser that is in use", e.message)
        end
      end
      CallsBack.callback = nil
      parses.each { |parse| assert_instance_of(CallsBack, parse.call) }
    end
  ensure
    CallsBack.callback = nil
  end

  def test_busy_while_converting_the_input
    p = Oj::Parser.new(:usual)
    json = Object.new
    def json.to_str
      Fiber.yield
      '[1]'
    end
    f = Fiber.new { p.parse(json) }
    f.resume
    e = assert_raises(RuntimeError) { p.parse('[2]') }
    assert_equal("can't parse with an Oj::Parser that is in use", e.message)
    assert_equal([1], f.resume)
    assert_equal([2], p.parse('[2]'))
  end

  def test_busy_while_setting_an_option
    p = Oj::Parser.new(:usual)
    capacity = Object.new
    def capacity.to_int
      Fiber.yield
      5000
    end
    f = Fiber.new { p.capacity = capacity }
    f.resume
    e = assert_raises(RuntimeError) { p.parse('[2]') }
    assert_equal("can't parse with an Oj::Parser that is in use", e.message)
    f.resume
    assert_equal(5000, p.capacity)
    assert_equal([2], p.parse('[2]'))
  end

  def test_usable_after_a_conversion_raises
    p = Oj::Parser.new(:usual)
    bad = Object.new
    def bad.to_str
      raise ArgumentError
    end

    def bad.to_int
      raise ArgumentError
    end
    assert_raises(ArgumentError) { p.parse(bad) }
    assert_raises(ArgumentError) { p.file(bad) }
    assert_raises(ArgumentError) { p.capacity = bad }
    assert_equal([2], p.parse('[2]'))
  end

  # The delegate keeps its own copy of create_id, and setting it again replaced
  # that copy without freeing the previous one. Setting it to nil dropped it as
  # well. rake test:valgrind is what catches the leak.
  def test_create_id_set_again
    p = Oj::Parser.new(:usual)

    100.times do |i|
      p.create_id = "id#{i}"
      assert_equal("id#{i}", p.create_id)

      p.create_id = nil
      assert_nil(p.create_id)
    end

    p.create_id = '^'
    doc = p.parse('{"a":true,"^":"UsualTest::MyClass","b":false}')
    assert_equal('UsualTest::MyClass{a: true b: false}', doc.to_s)
  end

  def test_missing_class
    p = Oj::Parser.new(:usual, create_id: '^')
    json = '{"a":true,"^":"Auto","b":false}'
    doc = p.parse(json)
    assert_equal(Hash, doc.class)

    p.missing_class = :auto
    doc = p.parse(json)
    # Auto should be defined after parsing
    assert_equal(Auto, doc.class)
  end

  # A Symbol used to be made from each name in a class path before the name was
  # looked up. Such a Symbol is never freed, so every class name in a document
  # that was not defined took up memory for good.
  def test_missing_class_makes_no_symbols
    skip 'TruffleRuby makes a Symbol to look up a class name' if 'truffleruby' == RUBY_ENGINE

    [false, true].each do |class_cache|
      p = Oj::Parser.new(:usual, create_id: '^')
      p.class_cache = class_cache
      p.missing_class = :ignore
      before = Symbol.all_symbols.size
      2000.times do |i|
        name = "NoSuch#{class_cache ? 'Cached' : 'Class'}#{i}"
        p.parse(%({"^":"#{name}","a":1}))
        p.parse(%({"^":"UsualTest::#{name}","a":1}))
        p.parse(%({"^":"#{name}::MyClass","a":1}))
      end
      assert_operator(Symbol.all_symbols.size - before, :<, 100)
      assert_equal({ '^' => 'NoSuchClass', 'a' => 1 }, p.parse('{"^":"NoSuchClass","a":1}'))
      assert_instance_of(MyClass, p.parse('{"^":"UsualTest::MyClass","a":1}'))
      assert_instance_of(MyClass, p.parse('{"^":"Object::UsualTest::MyClass","a":1}'))
      assert_instance_of(Object, p.parse('{"^":"Object","a":1}'))
    end
  end

  # The names are built at run time so that no Symbol exists for them until the
  # class is defined.
  def test_missing_class_defined_later
    name = %w[Defined After A Miss].join
    json = %({"^":"UsualTest::#{name}","a":1})
    p = Oj::Parser.new(:usual, create_id: '^')
    assert_instance_of(Hash, p.parse(json))
    UsualTest.const_set(name, Class.new)
    assert_equal("UsualTest::#{name}", p.parse(json).class.name)

    name = "UsualTest::Auto#{name}::Leaf#{name}"
    p.missing_class = :auto
    assert_equal(name, p.parse(%({"^":"#{name}","a":1})).class.name)
  end

  # The lookup is made with the name as UTF-8. It used to be made as US-ASCII,
  # which raised an EncodingError for any name that was not all ASCII.
  def test_create_id_non_ascii_class_name
    UsualTest.const_set('Ünï', Class.new) unless UsualTest.const_defined?('Ünï', false)
    p = Oj::Parser.new(:usual, create_id: '^')
    assert_equal('UsualTest::Ünï', p.parse('{"^":"UsualTest::Ünï","a":1}').class.name)
    assert_equal({ '^' => 'UsualTest::Ünknown', 'a' => 1 }, p.parse('{"^":"UsualTest::Ünknown","a":1}'))

    json = '{"^":"UsualTest::Äuto::Öne","a":1}'
    p.missing_class = :auto
    assert_equal('UsualTest::Äuto::Öne', p.parse(json).class.name)
    p = Oj::Parser.new(:usual, create_id: '^')
    assert_same(UsualTest.const_get('Äuto').const_get('Öne'), p.parse(json).class)
  end

  def test_create_id_invalid_utf8_class_name
    p = Oj::Parser.new(:usual, create_id: '^')
    assert_equal({ '^' => "Z\xC0\x80", 'a' => 1 }, p.parse(%({"^":"Z\xC0\x80","a":1})))
  end

  def test_long_attribute_names
    p = Oj::Parser.new(:usual, create_id: '^')
    [300, 2000].each do |len|
      name = 'a' * len
      assert_equal(1, p.parse(%({"^":"Object","#{name}":1})).instance_variable_get(:"@#{name}"))
      assert_raises(EncodingError) { p.parse(%({"^":"Object","\xED\xA0\x80#{name}":1})) }
    end
  end

  def test_class_cache
    p = Oj::Parser.new(:usual)
    p.create_id = '^'
    p.class_cache = true
    p.missing_class = :auto
    json = '{"a":true,"^":"Auto2","b":false}'
    doc = p.parse(json)
    assert_equal(Auto2, doc.class)

    doc = p.parse(json)
    assert_equal(Auto2, doc.class)
  end

  def test_create_id_through_a_constant_that_is_not_a_module
    names = ['Math::PI::X', 'Object::RUBY_VERSION::X', 'Math::PI']
    [false, true].each do |class_cache|
      [:ignore, :auto].each do |missing_class|
        p = Oj::Parser.new(:usual, create_id: '^', missing_class: missing_class, class_cache: class_cache)
        names.each do |name|
          assert_equal({'^' => name, 'a' => 1}, p.parse(%({"^":"#{name}","a":1})))
        end
      end
      p = Oj::Parser.new(:usual, create_id: '^', missing_class: :raise, class_cache: class_cache)
      names.each do |name|
        assert_raises(LoadError) { p.parse(%({"^":"#{name}","a":1})) }
      end
    end
  end

  def test_class_cache_compaction
    json = '{"a":true,"^":"UsualTest::MyClass","b":false}'
    [:ignore, :raise, :auto].each do |missing_class|
      p = Oj::Parser.new(:usual, create_id: '^', class_cache: true, missing_class: missing_class)
      assert_equal(MyClass, p.parse(json).class)
      verify_gc_compaction
      assert_equal(MyClass, p.parse(json).class)
    end
  end

  # The class cache used to be built to define missing classes no matter what
  # missing_class was. Only setting missing_class after class_cache fixed that,
  # so the result depended on the order of the options.
  def test_class_cache_missing_class_option_order
    n = 0
    [nil, :ignore, :raise, :auto].each do |missing_class|
      opts = { create_id: '^', class_cache: true }
      opts[:missing_class] = missing_class unless missing_class.nil?
      opts.keys.permutation.each do |order|
        by_new = Oj::Parser.new(:usual, order.to_h { |k| [k, opts[k]] })
        by_set = Oj::Parser.new(:usual)
        order.each { |k| by_set.send("#{k}=", opts[k]) }
        [by_new, by_set].each do |p|
          n += 1
          ["UsualOrder#{n}", "UsualOrder#{n}Mod::Inner"].each do |name|
            json = %({"^":"#{name}","a":1})
            2.times do
              case missing_class
              when :auto
                assert_equal(name, p.parse(json).class.name, order.inspect)
                assert(Object.const_defined?(name), order.inspect)
              when :raise
                assert_raises(LoadError, order.inspect) { p.parse(json) }
                refute(Object.const_defined?(name), order.inspect)
              else
                assert_equal({ '^' => name, 'a' => 1 }, p.parse(json), order.inspect)
                refute(Object.const_defined?(name), order.inspect)
              end
            end
          end
        end
      end
    end
  end

  def test_class_cache_set_again
    [:ignore, :raise].each do |missing_class|
      name = "UsualAgain#{missing_class}"
      json = %({"^":"#{name}","a":1})
      p = Oj::Parser.new(:usual, create_id: '^', missing_class: missing_class)
      [true, false, true].each do |class_cache|
        p.class_cache = class_cache
        if :raise == missing_class
          assert_raises(LoadError) { p.parse(json) }
        else
          assert_equal(Hash, p.parse(json).class)
        end
        refute(Object.const_defined?(name))
      end
    end
  end

  # A name that was looked up and not found must not hide the change when
  # missing_class is set to something else later.
  def test_class_cache_missing_class_set_again
    [false, true].each do |class_cache|
      name = "UsualChange#{class_cache}"
      json = %({"^":"#{name}","a":1})
      p = Oj::Parser.new(:usual, create_id: '^', class_cache: class_cache)

      assert_equal(Hash, p.parse(json).class)
      p.missing_class = :raise
      assert_raises(LoadError) { p.parse(json) }
      p.missing_class = :ignore
      assert_equal(Hash, p.parse(json).class)
      refute(Object.const_defined?(name))

      p.missing_class = :auto
      assert_equal(name, p.parse(json).class.name)
      assert(Object.const_defined?(name))

      # The class exists now so it is found whatever missing_class is, and
      # other names are still not defined.
      [:ignore, :raise].each do |missing_class|
        p.missing_class = missing_class
        assert_equal(name, p.parse(json).class.name)
      end
      assert_raises(LoadError) { p.parse(%({"^":"#{name}Other","a":1})) }
      refute(Object.const_defined?("#{name}Other"))
    end
  end

  # A name that is not found is not kept in the class cache, so a class that is
  # defined after the first lookup is found.
  def test_class_cache_class_defined_later
    [:ignore, :raise].each do |missing_class|
      name = "UsualLater#{missing_class}"
      json = %({"^":"#{name}","a":1})
      p = Oj::Parser.new(:usual, create_id: '^', missing_class: missing_class, class_cache: true)

      if :raise == missing_class
        assert_raises(LoadError) { p.parse(json) }
      else
        assert_equal(Hash, p.parse(json).class)
      end
      Object.const_set(name, Class.new)
      assert_equal(name, p.parse(json).class.name)
    end
  end

  def test_default_parser
    doc = Oj::Parser.usual.parse('{"a":true,"b":null}')
    assert_equal({'a'=>true, 'b'=>nil}, doc)
  end

  def test_parse_non_string
    p = Oj::Parser.new(:usual)
    [[1, 2, 3], { 'a' => 1 }, Object.new].each do |input|
      assert_raises(TypeError) { p.parse(input) }
      refute_predicate(input, :frozen?)
    end

    input = Object.new
    def input.to_str
      +'{"a":1}'
    end
    assert_equal({ 'a' => 1 }, p.parse(input))
    refute_predicate(input, :frozen?)
  end

  def test_cached_keys_with_nul
    [false, true].each do |symbol_keys|
      p = Oj::Parser.new(:usual)
      p.symbol_keys = true if symbol_keys
      p.cache_keys  = true
      300.times do |i|
        suffix = format('%06d', i)
        key    = "k\u0000#{suffix}"
        assert_equal([symbol_keys ? key.to_sym : key], p.parse(%({"k\\u0000#{suffix}":1})).keys)
      end
    end
  end

  def test_cached_strings_with_nul
    p = Oj::Parser.new(:usual, cache_strings: 6)
    300.times do |i|
      suffix = format('%03d', i)
      assert_equal(["a\u0000#{suffix}"], p.parse(%(["a\\u0000#{suffix}"])))
    end
  end

  def test_cached_keys_reused_after_gc
    p = Oj::Parser.new(:usual)
    %w[k n].each do |prefix|
      json = '{' + (1..300).map { |i| %("#{prefix}#{i}":#{i}) }.join(',') + '}'
      assert_equal((1..300).to_h { |i| ["#{prefix}#{i}", i] }, p.parse(json))
      6.times { GC.start }
    end
  end
end
