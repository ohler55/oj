#!/usr/bin/env ruby
# frozen_string_literal: true

$LOAD_PATH << File.join(__dir__, '..')

require 'helper'

Oj.mimic_JSON

class MimicLeak < Minitest::Test
  class RaisesInToJson
    def to_json(*)
      raise ArgumentError.new('raised in to_json')
    end
  end

  class RaisesInWrite
    def write(*)
      raise IOError.new('raised in write')
    end
  end

  class SetsCreateId
    def self.json_create(_h)
      JSON.create_id = 'k' * 40
      new
    end

    def to_json(*)
      JSON.create_id = 'k' * 40
      '1'
    end
  end

  # A parse or a generate works on a copy of the default options that points at
  # the create_id of the defaults. JSON.create_id= freed it while the call was
  # still reading it. The new id is as long as the one it replaces, as the
  # allocator then hands out the freed memory again right away.
  def test_create_id_replaced_in_json_create
    id = 'c' * 40
    JSON.create_id = id
    objs = JSON.parse(%|[{"#{id}":"MimicLeak::SetsCreateId"},{"#{id}":"MimicLeak::SetsCreateId"}]|,
                      create_additions: true)

    assert_equal([SetsCreateId, SetsCreateId], objs.map(&:class))
  ensure
    JSON.create_id = 'json_class'
  end

  def test_create_id_replaced_in_to_json
    id = 'c' * 40
    Oj.add_to_json(Range)
    JSON.create_id = id

    assert_equal(%|[1,{"#{id}":"Range","a":[1,2,false]}]|, JSON.generate([SetsCreateId.new, 1..2]))
  ensure
    JSON.create_id = 'json_class'
    Oj.remove_to_json(Range)
  end

  # A value that is not a String raised after the create_id was cleared.
  def test_create_id_keeps_the_id_when_the_value_is_rejected
    JSON.create_id = 'abc'

    assert_raises(TypeError) { JSON.create_id = 5 }
    assert_equal('abc', JSON.create_id)
  ensure
    JSON.create_id = 'json_class'
  end

  def test_generate_raising_in_to_json
    assert_raises(ArgumentError) { JSON.generate(['x' * 5000, RaisesInToJson.new]) }
  end

  def test_to_json_raising_in_to_json
    assert_raises(ArgumentError) { ['x' * 5000, RaisesInToJson.new].to_json }
  end

  def test_dump_raising_in_to_json
    assert_raises(ArgumentError) { JSON.dump(['x' * 5000, RaisesInToJson.new]) }
  end

  def test_dump_raising_in_write
    assert_raises(IOError) { JSON.dump(['x' * 5000], RaisesInWrite.new) }
  end

  # The options are rejected after the :match_string chain has been built.
  def test_parse_rejecting_options_after_match_string
    assert_raises(ArgumentError) do
      JSON.parse('{}', create_additions: true, symbolize_names: true, match_string: {'^z' => String})
    end
  end
end
