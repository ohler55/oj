#!/usr/bin/env ruby
# frozen_string_literal: true

$LOAD_PATH << __dir__

require 'helper'
require 'saj_handlers'
require 'tempfile'

$json = %{{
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
}}

class SajTest < Minitest::Test

  def setup
    @default_options = Oj.default_options
  end

  def teardown
    Oj.default_options = @default_options
  end

  def test_nil
    handler = AllSaj.new()
    json = %{null}
    Oj.saj_parse(handler, json)
    assert_equal([[:add_value, nil, nil]], handler.calls)
  end

  def test_true
    handler = AllSaj.new()
    json = %{true}
    Oj.saj_parse(handler, json)
    assert_equal([[:add_value, true, nil]], handler.calls)
  end

  def test_false
    handler = AllSaj.new()
    json = %{false}
    Oj.saj_parse(handler, json)
    assert_equal([[:add_value, false, nil]], handler.calls)
  end

  def test_string
    handler = AllSaj.new()
    json = %{"a string"}
    Oj.saj_parse(handler, json)
    assert_equal([[:add_value, 'a string', nil]], handler.calls)
  end

  def test_fixnum
    handler = AllSaj.new()
    json = %{12345}
    Oj.saj_parse(handler, json)
    assert_equal([[:add_value, 12_345, nil]], handler.calls)
  end

  def test_float
    handler = AllSaj.new()
    json = %{12345.6789}
    Oj.saj_parse(handler, json)
    assert_equal([[:add_value, 12_345.6789, nil]], handler.calls)
  end

  def test_float_exp
    handler = AllSaj.new()
    json = %{12345.6789e7}
    Oj.saj_parse(handler, json)
    assert_equal(1, handler.calls.size)
    assert_equal(:add_value, handler.calls[0][0])
    assert_equal((12_345.6789e7 * 10_000).to_i, (handler.calls[0][1] * 10_000).to_i)
  end

  def test_float_nearest
    handler = AllSaj.new()
    json = %{[7.69,1.14,-1.36,1.39,1.57,1.59,12345.6789e7,-2.5e-3]}
    Oj.saj_parse(handler, json)
    assert_equal([[:array_start, nil],
                  [:add_value, 7.69, nil],
                  [:add_value, 1.14, nil],
                  [:add_value, -1.36, nil],
                  [:add_value, 1.39, nil],
                  [:add_value, 1.57, nil],
                  [:add_value, 1.59, nil],
                  [:add_value, 12_345.6789e7, nil],
                  [:add_value, -2.5e-3, nil],
                  [:array_end, nil]], handler.calls)
  end

  def test_float_empty_fraction
    handler = AllSaj.new()
    json = %{[1.e5,12.e3,-1.e-1]}
    Oj.saj_parse(handler, json)
    assert_equal([[:array_start, nil],
                  [:add_value, 100_000.0, nil],
                  [:add_value, 12_000.0, nil],
                  [:add_value, -0.1, nil],
                  [:array_end, nil]], handler.calls)
  end

  def test_float_no_digits_negative_zero
    handler = AllSaj.new()
    Oj.saj_parse(handler, %{[-e1]})
    assert_equal(3, handler.calls.size)
    assert_equal(:add_value, handler.calls[1][0])
    value = handler.calls[1][1]
    assert_instance_of(Float, value)
    assert_equal(-Float::INFINITY, 1.0 / value)
  end

  def test_float_without_add_value
    # Object.new has no add_value, so a call to it would raise NoMethodError.
    assert_nil(Oj.saj_parse(Object.new, %{[1.5]}))
  end

  def test_array_empty
    handler = AllSaj.new()
    json = %{[]}
    Oj.saj_parse(handler, json)
    assert_equal([[:array_start, nil],
                  [:array_end, nil]], handler.calls)
  end

  def test_array
    handler = AllSaj.new()
    json = %{[true,false]}
    Oj.saj_parse(handler, json)
    assert_equal([[:array_start, nil],
                  [:add_value, true, nil],
                  [:add_value, false, nil],
                  [:array_end, nil]], handler.calls)
  end

  def test_hash_empty
    handler = AllSaj.new()
    json = %{{}}
    Oj.saj_parse(handler, json)
    assert_equal([[:hash_start, nil],
                  [:hash_end, nil]], handler.calls)
  end

  def test_hash
    handler = AllSaj.new()
    json = %{{"one":true,"two":false}}
    Oj.saj_parse(handler, json)
    assert_equal([[:hash_start, nil],
                  [:add_value, true, 'one'],
                  [:add_value, false, 'two'],
                  [:hash_end, nil]], handler.calls)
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

  def test_file
    handler = AllSaj.new()
    filename = File.join(__dir__, 'saj_file_test.json')
    File.write(filename, $json)

    File.open(filename) do |f|
      Oj.saj_parse(handler, f)
    end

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
  ensure
    File.delete(filename) if filename && File.exist?(filename)
  end

  def test_fixnum_bad
    handler = AllSaj.new()
    json = %{12345xyz}
    Oj.saj_parse(handler, json)
    assert_equal([:add_value, 12_345, nil], handler.calls.first)
    type, message, line, column = handler.calls.last
    assert_equal([:error, 1, 6], [type, line, column])
    assert_match(%r{invalid format, extra characters at line 1, column 6 \[(?:[A-Za-z]:/)?(?:[a-z.]+/)*saj\.c:\d+\]}, message)
  end

  # The message handed to error is built in a 128 byte buffer and ends with
  # the path saj.c was compiled from. It has to be cut to fit when that path
  # is long. This is the longest of the messages.
  def test_error_message_fits_its_buffer
    handler = AllSaj.new()
    assert_raises(Oj::ParseError) { Oj.saj_parse(handler, %|{"a":1 x|) }
    type, message, line, column = handler.calls.last
    assert_equal([:error, 1, 8], [type, line, column])
    assert_operator(message.bytesize, :<, 128)
    assert_equal('invalid format, expected , or } while in an object at line 1, column 8 [', message[0, 72])
  end

  # A line comment may end on the last byte of the document. Scanning it must
  # stop on the null terminator instead of reading the byte after the buffer.
  def test_comment_at_end
    ['//', '// comment', '[1,2] // comment'].each do |json|
      handler = AllSaj.new()
      Oj.saj_parse(handler, json)
      refute_includes(handler.calls.map(&:first), :error, json)
    end
  end

  # read_quoted_value() steps over the opening quote before it checks anything,
  # so a document that ends where a key belongs has to be rejected before the
  # call rather than inside it.
  def test_key_expected_at_end
    ['{', '{ ', '[{"a":[{', '{"a":1,'].each do |json|
      err = assert_raises(Oj::ParseError, json) { Oj.saj_parse(Oj::Saj.new, json) }
      assert_match(/\Ainvalid format, expected a key at line 1, column #{json.size + 1} /, err.message, json)
    end
  end

  def test_comment_not_terminated
    ['/*', '/* comment', '[1,2] /* comment'].each do |json|
      assert_raises(Oj::ParseError, json) { Oj.saj_parse(Oj::Saj.new, json) }
    end
  end

  def test_io_not_a_string
    io = StringIO.new('{}')
    def io.string
      nil
    end
    reader = Object.new
    def reader.read
      nil
    end
    [io, reader].each do |input|
      assert_raises(TypeError) { Oj.saj_parse(Oj::Saj.new, input) }
    end
  end

  def test_io_to_str
    json = Object.new
    def json.to_str
      '{"a":1}'
    end
    io = StringIO.new('{}')
    io.define_singleton_method(:string) { json }
    reader = Object.new
    reader.define_singleton_method(:read) { json }
    [io, reader].each do |input|
      handler = AllSaj.new
      Oj.saj_parse(handler, input)
      assert_equal([[:hash_start, nil], [:add_value, 1, 'a'], [:hash_end, nil]], handler.calls)
    end
  end

  def test_io_with_null_byte
    json = %({"a":"\u0000"})
    reader = Object.new
    reader.define_singleton_method(:read) { json }
    [StringIO.new(json), reader].each do |input|
      assert_raises(ArgumentError) { Oj.saj_parse(Oj::Saj.new, input) }
    end
  end

  def test_unseekable_file
    skip 'needs /proc/self/status' unless File.exist?('/proc/self/status')
    File.open('/proc/self/status') do |f|
      assert_raises(IOError) { Oj.saj_parse(Oj::Saj.new, f) }
    end
  end

  def test_unreadable_file
    Tempfile.create(['saj', '.json']) do |t|
      t.write('[1,2,3]')
      t.flush
      File.open(t.path, File::WRONLY) do |f|
        assert_raises(IOError) { Oj.saj_parse(Oj::Saj.new, f) }
      end
    end
  end

end
