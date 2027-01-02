# frozen_string_literal: true

$LOAD_PATH << __dir__

require 'helper'
require 'stringio'
require 'tempfile'

class ParserSafeTest < Minitest::Test
  def test_invalid_max_array_size_option
    error = assert_raises(ArgumentError) { Oj::Parser.safe(max_array_size: :foo) }

    assert_equal('Incorrect value provided for `max_array_size`', error.message)
  end

  def test_json_array_with_fewer_items
    parser = Oj::Parser.safe(max_array_size: 2)
    result = parser.parse('[1, 2]')

    assert_equal(result, [1, 2])
  end

  def test_json_array_with_too_many_items
    parser = Oj::Parser.safe(max_array_size: 2)

    error = assert_raises(Oj::Parser::ArraySizeError) { parser.parse('[1, 2, 3]') }

    assert_equal('Too many array items!', error.message)
  end

  def test_invalid_max_hash_size_option
    error = assert_raises(ArgumentError) { Oj::Parser.safe(max_hash_size: :foo) }

    assert_equal('Incorrect value provided for `max_hash_size`', error.message)
  end

  def test_json_object_with_fewer_members
    parser = Oj::Parser.safe(max_hash_size: 2)
    result = parser.parse('{ "foo": 1, "bar": 2 }')

    assert_equal(result, { 'foo' => 1, 'bar' => 2 })
  end

  def test_json_object_with_escaped_or_non_ascii_keys
    parser = Oj::Parser.safe(max_hash_size: 2)
    assert_equal({ 'a' => 'x', 'é' => 2 }, parser.parse('{"a":"x","é":2}'))

    parser = Oj::Parser.safe(max_total_elements: 5)
    assert_equal({ 'a' => 'x', 'b' => 2 }, parser.parse(%{{"a":"x","\\u0062":2}}))
  end

  def test_json_object_with_too_many_members
    parser = Oj::Parser.safe(max_hash_size: 2)

    error = assert_raises(Oj::Parser::HashSizeError) { parser.parse('{ "foo": 1, "bar": 2, "zoo": 3 }') }

    assert_equal('Too many object items!', error.message)
  end

  def test_invalid_max_depth_option
    error = assert_raises(ArgumentError) { Oj::Parser.safe(max_depth: :foo) }

    assert_equal('Incorrect value provided for `max_depth`', error.message)
  end

  def test_shallow_json_document
    parser = Oj::Parser.safe(max_depth: 2)
    result = parser.parse('[[]]')

    assert_equal(result, [[]])
  end

  def test_deep_json_document
    parser = Oj::Parser.safe(max_depth: 2)

    error = assert_raises(Oj::Parser::DepthError) { parser.parse('[[[]]]') }

    assert_equal('JSON is too deep!', error.message)
  end

  def test_max_depth_zero_rejects_top_level_containers
    parser = Oj::Parser.safe(max_depth: 0)

    ['{}', '{"a":1}', '[]', '[1]'].each do |json|
      error = assert_raises(Oj::Parser::DepthError) { parser.parse(json) }

      assert_equal('JSON is too deep!', error.message)
    end

    assert_equal(1, parser.parse('1'))
    assert_equal('a', parser.parse('"a"'))
    assert_equal(true, parser.parse('true'))
    assert_equal(false, parser.parse('false'))
    assert_nil(parser.parse('null'))
  end

  def test_max_depth_negative_rejects_top_level_containers
    parser = Oj::Parser.safe(max_depth: -1)

    ['{}', '{"a":1}', '[]', '[1]'].each do |json|
      error = assert_raises(Oj::Parser::DepthError) { parser.parse(json) }

      assert_equal('JSON is too deep!', error.message)
    end

    assert_equal(1, parser.parse('1'))
  end

  def test_max_depth_one_allows_flat_containers_only
    parser = Oj::Parser.safe(max_depth: 1)

    assert_equal({}, parser.parse('{}'))
    assert_equal({ 'a' => 1 }, parser.parse('{"a":1}'))
    assert_equal([], parser.parse('[]'))
    assert_equal([1], parser.parse('[1]'))
    assert_raises(Oj::Parser::DepthError) { parser.parse('{"a":{}}') }
    assert_raises(Oj::Parser::DepthError) { parser.parse('[[]]') }
  end

  def test_max_depth_zero_enforced_across_entry_points
    parser = Oj::Parser.safe(max_depth: 0)

    ['{"a":1}', '[1]'].each do |json|
      assert_raises(Oj::Parser::DepthError) { parser.load(StringIO.new(json)) }

      Tempfile.create(['oj-safe-depth', '.json']) do |f|
        f.write(json)
        f.flush
        assert_raises(Oj::Parser::DepthError) { parser.file(f.path) }
      end
    end
  end

  def test_max_depth_zero_survives_setting_an_option
    parser = Oj::Parser.safe(max_depth: 0)
    parser.decimal = :float
    assert_raises(Oj::Parser::DepthError) { parser.parse('{"a":1.5}') }
    assert_raises(Oj::Parser::DepthError) { parser.parse('[1.5]') }

    parser.create_id = '^'
    assert_raises(Oj::Parser::DepthError) { parser.parse('{"a":"b"}') }

    parser.omit_null = true
    assert_raises(Oj::Parser::DepthError) { parser.parse('{"a":null}') }
  end

  def test_top_level_depth_check_does_not_check_container_size
    assert_equal([], Oj::Parser.safe(max_depth: 1, max_array_size: 0).parse('[]'))
    assert_equal({}, Oj::Parser.safe(max_depth: 1, max_hash_size: 0).parse('{}'))
  end

  def test_invalid_max_total_elements_option
    error = assert_raises(ArgumentError) { Oj::Parser.safe(max_total_elements: :foo) }

    assert_equal('Incorrect value provided for `max_total_elements`', error.message)
  end

  def test_json_with_fewer_elements
    parser = Oj::Parser.safe(max_total_elements: 3)
    result = parser.parse('{ "foo": "bar" }')

    assert_equal(result, { 'foo' => 'bar' })
  end

  def test_json_with_too_many_elements
    parser = Oj::Parser.safe(max_total_elements: 3)

    error = assert_raises(Oj::Parser::TotalElementsError) { parser.parse('{ "foo": [1] }') }

    assert_equal('Too many elements!', error.message)
  end

  # The limits are kept in a long int and Qnil, the value that stood for
  # unset, is 4 as a number, so a limit of exactly 4 was ignored.
  def test_limit_of_four_is_still_a_limit
    assert_raises(Oj::Parser::ArraySizeError) do
      Oj::Parser.safe(max_array_size: 4).parse('[1, 2, 3, 4, 5]')
    end
    assert_raises(Oj::Parser::HashSizeError) do
      Oj::Parser.safe(max_hash_size: 4).parse('{ "a": 1, "b": 2, "c": 3, "d": 4, "e": 5 }')
    end
    assert_raises(Oj::Parser::DepthError) do
      Oj::Parser.safe(max_depth: 4).parse('[[[[[1]]]]]')
    end
    assert_raises(Oj::Parser::TotalElementsError) do
      Oj::Parser.safe(max_total_elements: 4).parse('[1, 2, 3, 4, 5]')
    end
  end

  def test_no_limit_when_not_given
    parser = Oj::Parser.safe

    assert_equal([1, 2, 3, 4, 5], parser.parse('[1, 2, 3, 4, 5]'))
  end

  # The limits are applied by wrapping the parser function table, and the
  # option setters of the usual parser write to the same slots, so setting an
  # option used to take the counting back out for that kind of value.
  def test_limits_survive_setting_an_option
    floats = "[#{(['1.5'] * 100).join(',')}]"
    parser = Oj::Parser.safe(max_array_size: 10)
    parser.decimal = :float
    assert_raises(Oj::Parser::ArraySizeError) { parser.parse(floats) }
    assert_equal(Float, parser.parse('[1.234567890123456789]').first.class)

    strings = "{#{(0...100).map { |i| %("k#{i}":"v") }.join(',')}}"
    parser = Oj::Parser.safe(max_hash_size: 10)
    parser.create_id = '^'
    assert_raises(Oj::Parser::HashSizeError) { parser.parse(strings) }

    nulls = "{#{(0...100).map { |i| %("k#{i}":null) }.join(',')}}"
    parser = Oj::Parser.safe(max_total_elements: 10)
    parser.omit_null = true
    assert_raises(Oj::Parser::TotalElementsError) { parser.parse(nulls) }
  end

  # Only values inside an array or an object were counted, so any number of
  # values at the top level went around the limit. The first top level value
  # is still not counted.
  def test_top_level_values_count_as_elements
    parser = Oj::Parser.safe(max_total_elements: 3)

    assert_equal([1, 2, 3], parser.parse('1 2 3'))
    assert_equal([[1], 2], parser.parse('[1] 2'))
    ['1 2 3 4', '[] [] [] []', '{} {} {} {}', 'null true false "a"', '1 2 3 1.5', '1 2 3 12345678901234567890123',
     '[1] [2]'].each do |json|
      assert_raises(Oj::Parser::TotalElementsError, json) { parser.parse(json) }
      assert_raises(Oj::Parser::TotalElementsError, json) { parser.load(StringIO.new(json)) }
    end

    out = []
    assert_raises(Oj::Parser::TotalElementsError) { parser.parse('{} {} {} {}') { |h| out << h } }
    assert_equal([{}, {}, {}], out)
  end

  # A single document is counted as it was before.
  def test_single_top_level_value_is_not_counted
    parser = Oj::Parser.safe(max_total_elements: 0, max_array_size: 0)

    assert_equal(1, parser.parse('1'))
    assert_equal('a', parser.parse('"a"'))
    assert_nil(parser.parse('null'))
    assert_equal([], parser.parse('[]'))
    assert_equal({}, parser.parse('{}'))
    assert_raises(Oj::Parser::TotalElementsError) { Oj::Parser.safe(max_total_elements: 0).parse('[1]') }
    assert_equal([1, 2], Oj::Parser.safe(max_total_elements: 3).parse('[1, 2]'))
  end

  # More than one value at the top level is returned in an Array.
  def test_top_level_values_are_limited_by_max_array_size
    parser = Oj::Parser.safe(max_array_size: 2)

    assert_equal([1, 2], parser.parse('1 2'))
    assert_equal([[1, 2], { 'a' => 1 }], parser.parse('[1, 2] {"a": 1}'))
    ['1 2 3', '[] [] []', '{} {} {}', 'null true false', '1 2 "a"', '1 2 1.5', '1 2 12345678901234567890123'].each do |json|
      assert_raises(Oj::Parser::ArraySizeError, json) { parser.parse(json) }
      assert_raises(Oj::Parser::ArraySizeError, json) { parser.load(StringIO.new(json)) }
    end
    assert_raises(Oj::Parser::ArraySizeError) { Oj::Parser.safe(max_array_size: 0).parse('1 2') }

    # An object given to a block is not kept for the result.
    out = []
    parser.parse('{"a":1} {"a":2} {"a":3}') { |h| out << h }

    assert_equal([{ 'a' => 1 }, { 'a' => 2 }, { 'a' => 3 }], out)
  end

  # decimal is reported by looking at the top level add_float and add_big
  # slots, which are two of the slots the limits are applied through.
  def test_top_level_limits_survive_setting_decimal
    parser = Oj::Parser.safe(max_total_elements: 2)

    assert_equal(:auto, parser.decimal)
    assert_equal(BigDecimal, parser.parse('1.234567890123456789').class)

    %i[float bigdecimal ruby auto].each do |decimal|
      parser.decimal = decimal

      assert_equal(decimal, parser.decimal)
      assert_raises(Oj::Parser::TotalElementsError) { parser.parse('1.5 2.5 3.5') }
      assert_raises(Oj::Parser::TotalElementsError) { parser.parse('1.5 2.5 1.234567890123456789') }
      assert_equal(decimal, parser.decimal)
    end
    parser.decimal = :float

    assert_equal(Float, parser.parse('1.234567890123456789').class)
  end

  # omit_null is reported by looking at the add_null slot, which is one of the
  # slots the limits are applied through.
  def test_omit_null_reports_itself
    parser = Oj::Parser.safe(max_hash_size: 10)
    refute(parser.omit_null)

    parser.omit_null = true
    assert(parser.omit_null)
    assert_empty(parser.parse('{"a":null,"b":null}'))

    parser.omit_null = false
    refute(parser.omit_null)
    assert_equal({'a' => nil, 'b' => nil}, parser.parse('{"a":null,"b":null}'))
  end
end
