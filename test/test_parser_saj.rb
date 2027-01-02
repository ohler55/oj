#!/usr/bin/env ruby
# frozen_string_literal: true

$LOAD_PATH << __dir__

require 'helper'
require 'saj_handlers'
require 'tempfile'

$json = %|{
  "array": [
    {
      "num"   : 3,
      "string": "message",
      "hash"  : {
        "h2"  : {
          "a" : [ 1, 2, 3 ]
        }
      }
    }
  ],
  "boolean" : true
}|

class LocSaj
  attr_accessor :calls

  def initialize
    @calls = []
  end

  def hash_start(key, line, column)
    @calls << [:hash_start, key, line, column]
  end

  def hash_end(key, line, column)
    @calls << [:hash_end, key, line, column]
  end

  def array_start(key, line, column)
    @calls << [:array_start, key, line, column]
  end

  def array_end(key, line, column)
    @calls << [:array_end, key, line, column]
  end

  def add_value(value, key, line, column)
    @calls << [:add_value, value, key, line, column]
  end

end # LocSaj

class HashEndSaj
  attr_reader :keys

  def initialize
    @keys = []
  end

  def hash_start(_key)
  end

  def hash_end(key)
    @keys << key unless key.nil?
  end

  def array_start(_key)
  end

  def array_end(_key)
  end

  def add_value(_value, _key)
  end
end # HashEndSaj

class ParserSajTest < Minitest::Test

  def test_nil
    handler = AllSaj.new()
    json = %{null}
    p = Oj::Parser.new(:saj)
    p.handler = handler
    p.parse(json)
    assert_equal([[:add_value, nil, nil]], handler.calls)
  end

  def test_true
    handler = AllSaj.new()
    json = %{true}
    p = Oj::Parser.new(:saj)
    p.handler = handler
    p.parse(json)
    assert_equal([[:add_value, true, nil]], handler.calls)
  end

  def test_false
    handler = AllSaj.new()
    json = %{false}
    p = Oj::Parser.new(:saj)
    p.handler = handler
    p.parse(json)
    assert_equal([[:add_value, false, nil]], handler.calls)
  end

  def test_string
    handler = AllSaj.new()
    json = %{"a string"}
    p = Oj::Parser.new(:saj)
    p.handler = handler
    p.parse(json)
    assert_equal([[:add_value, 'a string', nil]], handler.calls)
  end

  def test_fixnum
    handler = AllSaj.new()
    json = %{12345}
    p = Oj::Parser.new(:saj)
    p.handler = handler
    p.parse(json)
    assert_equal([[:add_value, 12_345, nil]], handler.calls)
  end

  def test_float
    handler = AllSaj.new()
    json = %{12345.6789}
    p = Oj::Parser.new(:saj)
    p.handler = handler
    p.parse(json)
    assert_equal([[:add_value, 12_345.6789, nil]], handler.calls)
  end

  def test_float_exp
    handler = AllSaj.new()
    json = %{12345.6789e7}
    p = Oj::Parser.new(:saj)
    p.handler = handler
    p.parse(json)
    assert_equal(1, handler.calls.size)
    assert_equal(:add_value, handler.calls[0][0])
    assert_equal((12_345.6789e7 * 10_000).to_i, (handler.calls[0][1] * 10_000).to_i)
  end

  def test_bignum
    handler = AllSaj.new()
    json = %{-11.899999999999999}
    p = Oj::Parser.new(:saj)
    p.handler = handler
    p.parse(json)
    assert_equal(1, handler.calls.size)
    assert_equal(:add_value, handler.calls[0][0])
    assert_equal(-118_999, (handler.calls[0][1] * 10_000).to_i)
  end

  def test_bignum_loc
    handler = LocSaj.new()
    json = <<~JSON
      {
        "width": 192.33800000000002,
        "xaxis": {
          "anchor": "y"
        }
      }
    JSON

    p = Oj::Parser.new(:saj)
    p.handler = handler
    p.parse(json)
    assert_equal(6, handler.calls.size)
    assert_equal(1_923_380, (handler.calls[1][1] * 10_000).to_i)
    handler.calls[1][1] = 1_923_380
    assert_equal([[:hash_start, nil, 1, 1],
                  [:add_value, 1_923_380, 'width', 2, 30],
                  [:hash_start, 'xaxis', 3, 12],
                  [:add_value, 'y', 'anchor', 4, 17],
                  [:hash_end, 'xaxis', 5, 3],
                  [:hash_end, nil, 6, 1]],
                 handler.calls)
  end

  def test_array_empty
    handler = AllSaj.new()
    json = %{[]}
    p = Oj::Parser.new(:saj)
    p.handler = handler
    p.parse(json)
    assert_equal([[:array_start, nil],
                  [:array_end, nil]], handler.calls)
  end

  def test_array
    handler = AllSaj.new()
    json = %{[true,false]}
    p = Oj::Parser.new(:saj)
    p.handler = handler
    p.parse(json)
    assert_equal([[:array_start, nil],
                  [:add_value, true, nil],
                  [:add_value, false, nil],
                  [:array_end, nil]], handler.calls)
  end

  def test_hash_empty
    handler = AllSaj.new()
    json = %{{}}
    p = Oj::Parser.new(:saj)
    p.handler = handler
    p.parse(json)
    assert_equal([[:hash_start, nil],
                  [:hash_end, nil]], handler.calls)
  end

  def test_hash
    handler = AllSaj.new()
    json = %{{"one":true,"two":false}}
    p = Oj::Parser.new(:saj)
    p.handler = handler
    p.parse(json)
    assert_equal([[:hash_start, nil],
                  [:add_value, true, 'one'],
                  [:add_value, false, 'two'],
                  [:hash_end, nil]], handler.calls)
  end

  def test_hash_keys_with_escapes_or_non_ascii
    handler = AllSaj.new()
    json = %{{"x":"a","café":1,"éa":2,"k\\n":3,"\\u00e9b":4}}
    p = Oj::Parser.new(:saj)
    p.handler = handler
    p.parse(json)
    assert_equal([[:hash_start, nil],
                  [:add_value, 'a', 'x'],
                  [:add_value, 1, 'café'],
                  [:add_value, 2, 'éa'],
                  [:add_value, 3, "k\n"],
                  [:add_value, 4, 'éb'],
                  [:hash_end, nil]], handler.calls)
  end

  def test_hash_key_split_across_reads
    [['{"x":"prev","ke', 'y":1}'], ['{"x":"prev","key', '":1}']].each do |parts|
      reader = Object.new
      reader.define_singleton_method(:eof?) { parts.empty? }
      reader.define_singleton_method(:readpartial) { |_size, buf| buf.replace(parts.shift) }
      handler = AllSaj.new()
      p = Oj::Parser.new(:saj)
      p.handler = handler
      p.load(reader)
      assert_equal([[:hash_start, nil],
                    [:add_value, 'prev', 'x'],
                    [:add_value, 1, 'key'],
                    [:hash_end, nil]], handler.calls)
    end
  end

  # The handler is called while the read buffer is being parsed. A reader
  # that kept the buffer must not be able to change it until that is done.
  def test_load_buffer_locked_during_callbacks
    json = "[#{Array.new(50) { %("#{'a' * 100}") }.join(',')}]"
    buf = nil
    reader = Object.new
    reader.define_singleton_method(:eof?) { !buf.nil? }
    reader.define_singleton_method(:readpartial) { |_size, b| (buf = b).replace(json) }
    handler = Object.new
    handler.define_singleton_method(:add_value) { |_value, _key| buf.clear }
    p = Oj::Parser.new(:saj)
    p.handler = handler
    e = assert_raises(RuntimeError) { p.load(reader) }
    assert_match(/locked/, e.message)
    # The buffer is unlocked again once the parse has ended.
    buf.clear
    assert_empty(buf)
  end

  def test_full
    handler = AllSaj.new()
    Oj.saj_parse(handler, $json)
    assert_equal([[:hash_start, nil],
                  [:array_start, 'array'],
                  [:hash_start, nil],
                  [:add_value, 3, 'num'],
                  [:add_value, 'message', 'string'],
                  [:hash_start, 'hash'],
                  [:hash_start, 'h2'],
                  [:array_start, 'a'],
                  [:add_value, 1, nil],
                  [:add_value, 2, nil],
                  [:add_value, 3, nil],
                  [:array_end, 'a'],
                  [:hash_end, 'h2'],
                  [:hash_end, 'hash'],
                  [:hash_end, nil],
                  [:array_end, 'array'],
                  [:add_value, true, 'boolean'],
                  [:hash_end, nil]], handler.calls)
  end

  def test_multiple
    handler = AllSaj.new()
    json = %|[true][false]|
    p = Oj::Parser.new(:saj)
    p.handler = handler
    p.parse(json)
    assert_equal([
                   [:array_start, nil],
                   [:add_value, true, nil],
                   [:array_end, nil],
                   [:array_start, nil],
                   [:add_value, false, nil],
                   [:array_end, nil],
                 ], handler.calls)
  end

  def test_io
    handler = AllSaj.new()
    json = %| [true,false]  |
    p = Oj::Parser.new(:saj)
    p.handler = handler
    p.load(StringIO.new(json))
    assert_equal([
                   [:array_start, nil],
                   [:add_value, true, nil],
                   [:add_value, false, nil],
                   [:array_end, nil],
                 ], handler.calls)
  end

  def test_file
    handler = AllSaj.new()
    p = Oj::Parser.new(:saj)
    p.handler = handler
    p.file(File.join(__dir__, 'saj_test.json'))
    assert_equal([
                   [:array_start, nil],
                   [:add_value, true, nil],
                   [:add_value, false, nil],
                   [:array_end, nil],
                 ], handler.calls)
  end

  def test_default
    handler = AllSaj.new()
    json = %|[true]|
    Oj::Parser.saj.handler = handler
    Oj::Parser.saj.parse(json)
    assert_equal([
                   [:array_start, nil],
                   [:add_value, true, nil],
                   [:array_end, nil],
                 ], handler.calls)
  end

  def test_loc
    handler = LocSaj.new()
    Oj::Parser.saj.handler = handler
    Oj::Parser.saj.parse($json)
    assert_equal([[:hash_start, nil, 1, 1],
                  [:array_start, 'array', 2, 12],
                  [:hash_start, nil, 3, 5],
                  [:add_value, 3, 'num', 4, 18],
                  [:add_value, 'message', 'string', 5, 25],
                  [:hash_start, 'hash', 6, 17],
                  [:hash_start, 'h2', 7, 17],
                  [:array_start, 'a', 8, 17],
                  [:add_value, 1, nil, 8, 20],
                  [:add_value, 2, nil, 8, 23],
                  [:add_value, 3, nil, 8, 26],
                  [:array_end, 'a', 8, 27],
                  [:hash_end, 'h2', 9, 9],
                  [:hash_end, 'hash', 10, 7],
                  [:hash_end, nil, 11, 5],
                  [:array_end, 'array', 12, 3],
                  [:add_value, true, 'boolean', 13, 18],
                  [:hash_end, nil, 14, 1]], handler.calls)
  end

  def test_partial_handler_keys
    callbacks = [:hash_start, :hash_end, :array_start, :array_end, :add_value]
    [
      [[:hash_end], '{"a":{}}', [[:hash_end, 'a'], [:hash_end, nil]]],
      [[:array_end], '{"obj":{"arr":[]}}', [[:array_end, 'arr']]],
      [[:hash_start, :array_end], '{"obj":{"arr":[]}}', [[:hash_start, nil], [:hash_start, 'obj'], [:array_end, 'arr']]],
      [[:array_start, :hash_end], '{"arr":[{"x":{}}]}',
       [[:array_start, 'arr'], [:hash_end, 'x'], [:hash_end, nil], [:hash_end, nil]]],
      [[:hash_start, :array_start, :array_end], '{"list":[{"inner":{}}]}',
       [[:hash_start, nil], [:array_start, 'list'], [:hash_start, nil], [:hash_start, 'inner'], [:array_end, 'list']]],
    ].each do |names, json, expected|
      handler = Class.new(AllSaj) { private(*(callbacks - names)) }.new
      p = Oj::Parser.new(:saj)
      p.handler = handler
      p.parse(json)
      assert_equal(expected, handler.calls, names.inspect)
    end
  end

  def test_end_only_handler_keys_survive_gc
    [10, 40].each do |len|
      keys = Array.new(3) { |i| "key#{i}".ljust(len, 'k') }
      json = "{#{keys.map { |k| %("#{k}":{"a":["x","y","z"]}) }.join(',')}}"
      handler = Class.new(AllSaj) { private(:hash_start, :array_start, :add_value) }.new
      p = Oj::Parser.new(:saj)
      p.handler = handler
      begin
        GC.stress = true
        p.parse(json)
      ensure
        GC.stress = false
      end
      assert_equal(keys + [nil], handler.calls.select { |c| :hash_end == c[0] }.map { |c| c[1] })
    end
  end

  def test_reentrant_parse_key_stack
    handler_class = Class.new(AllSaj) do
      attr_accessor :parser

      def hash_start(key)
        super
        return unless 'a' == key

        [-> { parser.parse('{"b":{}}') }, -> { parser.handler = self }].each do |call|
          call.call
        rescue RuntimeError => e
          @calls << [:rescued, e.message]
        end
      end
    end
    handler = handler_class.new
    p = Oj::Parser.new(:saj)
    handler.parser = p
    p.handler = handler
    p.parse('{"a":{"c":{}}}')
    assert_equal([[:rescued, "can't parse with an Oj::Parser that is in use"],
                  [:rescued, "can't change Oj::Parser options while it is in use"]],
                 handler.calls.select { |c| :rescued == c[0] })
    assert_equal([[:hash_end, 'c'], [:hash_end, 'a'], [:hash_end, nil]], handler.calls.select { |c| :hash_end == c[0] })
  end

  def test_big_value_file
    # Large files are parsed in blocks of 16384 bytes. Creating a file that is
    # larger than that verifies the parser is reentrant.
    Tempfile.create(['big', '.json']) do |f|
      f.write('"')
      f.write('x' * 20_000)
      f.write('"')
      f.rewind
      p = Oj::Parser.new(:saj)
      p.file(f.path)
      # If there is no error raised claim success.

      # Rewind and parse using load with the temp file treated as a reader.
      f.rewind
      p.load(f)
    end
  end

  def test_big_key_file
    # Large files are parsed in blocks of 16384 bytes. Creating a file that is
    # larger than that verifies the parser is reentrant.
    Tempfile.create(['big', '.json']) do |f|
      f.write('{"')
      f.write('x' * 20_000)
      f.write('":1}')
      f.write("\n")
      f.rewind
      p = Oj::Parser.new(:saj)

      p.file(f.path)
      # If there is no error raised claim success.

      # Rewind and parse using load with the temp file treated as a reader.
      f.rewind
      p.load(f)
    end
  end

  def test_keys_survive_gc
    [10, 40].each do |len|
      keys = Array.new(3) { |i| "key#{i}".ljust(len, 'k') }
      json = "{#{keys.map { |k| %("#{k}":{"a":["x","y","z"]}) }.join(',')}}"
      handler = HashEndSaj.new
      p = Oj::Parser.new(:saj)
      p.handler = handler
      begin
        GC.stress = true
        p.parse(json)
      ensure
        GC.stress = false
      end
      assert_equal(keys, handler.keys)
    end
  end
end
