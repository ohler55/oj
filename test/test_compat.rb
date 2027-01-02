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
require 'weakref'
require 'open3'
require 'tempfile'
require 'oj'

class CompatJuice < Minitest::Test

  class Jeez
    attr_accessor :x, :y

    def initialize(x, y)
      @x = x
      @y = y
    end

    def eql?(o)
      self.class == o.class && @x == o.x && @y == o.y
    end
    alias == eql?

    def to_json(*_a)
      %|{"json_class":"#{self.class}","x":#{@x},"y":#{@y}}|
    end

    def self.json_create(h)
      new(h['x'], h['y'])
    end
  end # Jeez

  class Argy

    def to_json(*a)
      %|{"args":"#{a}"}|
    end
  end # Argy

  class ArgKeeper
    attr_reader :args

    def to_json(*a)
      @args = a
      '{}'
    end
  end # ArgKeeper

  class Rex
    attr_accessor :s

    def self.json_create(s)
      new(s)
    end

    def initialize(s)
      @s = s
    end
  end # Rex

  class ClassJson
    def self.to_json(*_a)
      %|"ClassJson.to_json"|
    end
  end # ClassJson

  module ModuleJson
    def self.to_json(*_a)
      %|"ModuleJson.to_json"|
    end
  end # ModuleJson

  class Stringy

    def to_s
      %|[1,2]|
    end
  end # Stringy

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
  end # ArrayWrapper

  class ArraySub < Array
    attr_reader :pushed

    def <<(v)
      (@pushed ||= []) << v
      super
    end
  end # ArraySub

  class RaisesInToJson
    def to_json(*)
      raise ArgumentError.new('raised in to_json')
    end
  end

  module One
    module Two
      module Three
        class Deep

          def eql?(o)
            self.class == o.class
          end
          alias == eql?

          def to_json(*_a)
            %|{"json_class":"#{self.class.name}"}|
          end

          def self.json_create(_h)
            new()
          end
        end # Deep
      end # Three
    end # Two
  end # One

  def setup
    @default_options = Oj.default_options
    # in compat mode other options other than the JSON gem globals and options
    # are not used.
    Oj.default_options = { :mode => :compat }
  end

  def teardown
    Oj.default_options = @default_options
    # Oj.default_options does not report :match_string so restoring the saved
    # options leaves any regexps a test set in place. Clear them explicitly.
    Oj.default_options = {:match_string => {}}
  end

  # Overwrite the machine stack before collecting. Without this a stale
  # reference left on the stack can keep an object alive and hide a missing
  # mark.
  def scrub_stack(depth = 128)
    return 0 if 0 == depth

    pad = 'x' * 64
    scrub_stack(depth - 1) + pad.size
  end

  def collect_garbage
    scrub_stack
    4.times { GC.start(full_mark: true, immediate_sweep: true) }
  end

  # A WeakRef reports whether the C level mark kept the object alive on CRuby.
  # Other engines manage the objects a C extension holds differently so the
  # tests below check that the option still works instead.
  def assert_marked(ref, msg)
    assert(ref.weakref_alive?, msg) if 'ruby' == RUBY_ENGINE
  end

  # The default options hold the classes of the :hash_class, :array_class and
  # :ignore options and the regexps of the :match_string option. Nothing else
  # refers to them so they are collected unless the defaults are marked.

  def test_default_options_marks_hash_class
    klass = Class.new(Hash)
    Oj.default_options = {:hash_class => klass}
    ref = WeakRef.new(klass)
    klass = nil
    collect_garbage

    assert_marked(ref, 'the hash_class of the defaults was collected')
    loaded = Oj.load('{"a":1}')
    assert_equal(Oj.default_options[:hash_class], loaded.class)
    assert_equal({'a' => 1}, loaded.to_h)
  end

  def test_default_options_marks_ignore
    klass = Class.new
    Oj.default_options = {:ignore => [klass]}
    ref = WeakRef.new(klass)
    klass = nil
    collect_garbage

    assert_marked(ref, 'a class of the ignore option of the defaults was collected')
    ignore = Oj.default_options[:ignore]
    assert_equal(1, ignore.size)
    assert_kind_of(Class, ignore[0])
  end

  def test_default_options_marks_match_string
    # The regexp is not kept in a local variable so the regexps of the defaults
    # are the only reference to it. Matching calls it, so if it is collected the
    # load below reads a freed object.
    Oj.default_options = {:create_additions => true, :match_string => {Regexp.new('^z') => Rex}}
    collect_garbage

    obj = Oj.load('"zzz"')
    assert_equal(Rex, obj.class, 'the regexp of the match_string option of the defaults was collected')
  end

  # The array that keeps the defaults alive also holds an object with no class.
  # Ruby code that walks the heap must not find it, so the array is hidden too.
  def test_default_options_keep_is_hidden
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      require 'oj'
      Oj.default_options = {match_string: {'^z' => String}}
      ObjectSpace.each_object(Array) { |a| a.each(&:class) }
      print 'ok'
    RUBY
    assert_predicate(status, :success?, err)
    assert_equal('ok', out)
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

  def test_fixnum_array
    data = (1..1000).to_a
    json = Oj.dump(data, mode: :compat)
    assert_equal("[#{data.join(',')}]", json)
  end

  def test_float
    dump_and_load(0.0, false)
    dump_and_load(0.56, false)
    dump_and_load(3.0, false)
    dump_and_load(12_345.6789, false)
    dump_and_load(70.35, false)
    dump_and_load(-54_321.012, false)
    dump_and_load(1.7775, false)
    dump_and_load(2.5024, false)
    dump_and_load(2.48e16, false)
    dump_and_load(2.48e100 * 1.0e10, false)
    dump_and_load(-2.48e100 * 1.0e10, false)
    dump_and_load(1_405_460_727.723866, false)
    dump_and_load(0.5773, false)
    dump_and_load(0.6768, false)
    dump_and_load(0.685, false)
    dump_and_load(0.7032, false)
    dump_and_load(0.7051, false)
    dump_and_load(0.8274, false)
    dump_and_load(0.9149, false)
    dump_and_load(64.4, false)
    dump_and_load(71.6, false)
    dump_and_load(73.4, false)
    dump_and_load(80.6, false)
    dump_and_load(-95.640172, false)
  end

  # A whole number is written in full when it fits in a long long, which is
  # how a whole number is detected. 2**63 is the first Float that does not fit.
  def test_float_whole_number_range
    [:compat, :strict, :null, :object, :custom, :rails, :wab].each do |mode|
      assert_equal('9223372036854774784.0', Oj.dump((2.0**63).prev_float, mode: mode), mode)
      assert_equal('-9223372036854775808.0', Oj.dump(-(2.0**63), mode: mode), mode)
      [2.0**63, (2.0**63).next_float, (-(2.0**63)).prev_float, 1e300, -1e300].each do |f|
        assert_match(/\A-?\d(\.\d+)?e\+\d+\z/, Oj.dump(f, mode: mode), "#{f} #{mode}")
      end
    end
  end

  # Float#to_s can be redefined to return more than fits in the 64 byte buffer
  # it is copied to. Compat and rails mode use it for every Float. The others
  # use it when the formatted Float looks like a rounding error.
  def test_float_to_s_longer_than_the_buffer
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      require 'oj'
      class Float
        def to_s
          '1' * 200
        end
      end
      print Oj.dump(1.5, mode: :compat), ' '
      print Oj.dump(0.100000000000001, mode: :strict), ' '
      print Oj::Rails.encode(1.5)
    RUBY
    assert_predicate(status, :success?, err)
    assert_equal(Array.new(3, '1' * 63).join(' '), out)
  end

  def test_string
    dump_and_load('', false)
    dump_and_load('abc', false)
    dump_and_load("abc\ndef", false)
    dump_and_load("a\u0041", false)
  end

  def test_encode
    opts = Oj.default_options
    Oj.default_options = { :ascii_only => true }
    json = Oj.dump('ぴーたー')
    assert_equal(%{"\\u3074\\u30fc\\u305f\\u30fc"}, json)
    Oj.default_options = opts
  end

  def test_dump_ascii_only_non_utf8_string
    %w[ASCII-8BIT US-ASCII Shift_JIS ISO-8859-1].each do |enc|
      s = String.new('a"b', encoding: enc)
      assert_equal(%{["a\\"b",{"a\\"b":1}]}, Oj.dump([s, { s => 1 }], mode: :compat))
    end
    assert_equal(%{["é"]}, Oj.dump(['é'.encode('ISO-8859-1')], mode: :compat))
    assert_equal(%{["ab"]}, Oj.dump(['ab'.encode('UTF-16LE')], mode: :compat))
  end

  def test_dump_ascii_only_non_utf8_string_allocations
    skip 'GC.stat does not count allocations' unless 'ruby' == RUBY_ENGINE

    %w[ASCII-8BIT ISO-8859-1].each do |enc|
      a = Array.new(1000) { String.new('abc', encoding: enc) }
      before = GC.stat(:total_allocated_objects)
      Oj.dump(a, mode: :compat)
      assert_operator(GC.stat(:total_allocated_objects) - before, :<, 100, enc)
    end
  end

  def test_dump_non_utf8_symbol
    %i[strict compat null custom rails].each do |mode|
      %w[UTF-16LE UTF-16BE UTF-32LE EUC-JP Shift_JIS].each do |enc|
        s = 'あ'.encode(enc)
        sym = s.to_sym
        assert_equal(Oj.dump(s, mode: mode), Oj.dump(sym, mode: mode), "#{mode} #{enc} val")
        assert_equal(%{"あ"}, Oj.dump(sym, mode: mode), "#{mode} #{enc} val text")
        assert_equal(Oj.dump({ s => 1 }, mode: mode), Oj.dump({ sym => 1 }, mode: mode), "#{mode} #{enc} key")
        assert_equal(%{{"あ":1}}, Oj.dump({ sym => 1 }, mode: mode), "#{mode} #{enc} key text")
      end
      sym = 'é'.encode('ISO-8859-1').to_sym
      assert_equal(%{"é"}, Oj.dump(sym, mode: mode), "#{mode} ISO-8859-1 val")
      assert_equal(%{{"é":1}}, Oj.dump({ sym => 1 }, mode: mode), "#{mode} ISO-8859-1 key")
      sym = 'ascii'.encode('UTF-16LE').to_sym
      assert_equal(%{"ascii"}, Oj.dump(sym, mode: mode), "#{mode} UTF-16LE ascii val")
      assert_equal(%{{"ascii":1}}, Oj.dump({ sym => 1 }, mode: mode), "#{mode} UTF-16LE ascii key")
    end

    # Binary (ASCII-8BIT) symbols match binary String handling in each mode.
    raw = "\xFF\xFE".b
    %i[strict compat null custom].each do |mode|
      assert_equal(Oj.dump(raw, mode: mode).b, Oj.dump(raw.to_sym, mode: mode).b, "#{mode} ASCII-8BIT")
    end
    assert_raises(EncodingError) { Oj.dump(raw.to_sym, mode: :rails) }

    # Custom mode Struct member names are Symbols and must be transcoded and escaped.
    # TruffleRuby's Struct.new raises Encoding::CompatibilityError for non-UTF-8
    # (e.g. UTF-16LE) symbol members before Oj runs.
    %w[UTF-16LE EUC-JP].each do |enc|
      cls = begin
        Struct.new('あ'.encode(enc).to_sym)
      rescue Encoding::CompatibilityError
        raise unless 'truffleruby' == RUBY_ENGINE

        next
      end
      assert_equal(%{{"あ":1}}, Oj.dump(cls.new(1), mode: :custom), "custom struct #{enc}")
    end
    cls = Struct.new(:'a"b')
    assert_equal(%{{"a\\"b":1}}, Oj.dump(cls.new(1), mode: :custom))
  end

  def test_unicode
    # hits the 3 normal ranges and one extended surrogate pair
    json = %{"\\u019f\\u05e9\\u3074\\ud834\\udd1e"}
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

  # A deeply nested array dumped in compat mode with an integer :indent used to
  # overflow the output buffer because the integer-indent branch of dump_array
  # called fill_indent() without a preceding assure_size(). Any nesting deep
  # enough that depth*indent exceeds the buffer slack corrupted the heap.
  def test_array_deep_indent
    [1, 2, 16].each do |indent|
      [50, 120, 250].each do |depth|
        nested = eval('[[' * depth + '1' + ']]' * depth)
        json   = Oj.dump(nested, :mode => :compat, :indent => indent)
        # round-trips back to the same structure and does not crash
        assert_equal(nested, Oj.compat_load(json))
      end
    end
  end

  # The to_json of an element can change the array that is being dumped. The
  # dump has to follow the array as it is now and still write valid JSON.
  def test_array_changed_during_dump
    a      = nil
    change = nil
    obj    = Object.new
    obj.define_singleton_method(:to_json) do |*|
      change.call
      '1'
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
          json   = Oj.dump(a, mode: :compat, indent: indent)
          assert_equal(expect, Oj.load(json, mode: :strict), "#{n} elements, indent #{indent}")
        end
      end
    end
  end

  def test_array_class_not_an_array
    obj = Oj.load('[1,"x",[2.5,null],true,{"a":false}]', mode: :compat, array_class: ArrayWrapper)
    assert_instance_of(ArrayWrapper, obj)
    assert_equal([1, 'x', [2.5, nil], true, { 'a' => false }], obj.to_a)
  end

  def test_array_class_subclass
    obj = Oj.load('[1,"x",[2],null]', mode: :compat, array_class: ArraySub)
    assert_equal([1, 'x', [2], nil], obj.pushed)
  end

  def test_symbol
    json = Oj.dump(:abc, :mode => :compat)
    assert_equal('"abc"', json)
  end

  def test_time_xml_schema
    t = Time.xmlschema('2012-01-05T23:58:07.123456000+09:00')
    # t = Time.local(2012, 1, 5, 23, 58, 7, 123456)
    json = Oj.dump(t, :mode => :compat)
    assert_equal(%{"2012-01-05 23:58:07 +0900"}, json)
  end

  def test_class
    json = Oj.dump(CompatJuice, :mode => :compat)
    assert_equal(%{"CompatJuice"}, json)
  end

  def test_module
    json = Oj.dump(One::Two, :mode => :compat)
    assert_equal(%{"CompatJuice::One::Two"}, json)
  end

  def test_class_to_json
    assert_equal(%|"ClassJson.to_json"|, Oj.dump(ClassJson, :mode => :compat, :use_to_json => true))
    assert_equal(%|"ModuleJson.to_json"|, Oj.dump(ModuleJson, :mode => :compat, :use_to_json => true))
    assert_equal(%|["ClassJson.to_json"]|, Oj.dump([ClassJson], :mode => :compat, :use_to_json => true))
    assert_equal(%|{"a":"ClassJson.to_json"}|, Oj.dump({ 'a' => ClassJson }, :mode => :compat, :use_to_json => true))
    # Without use_to_json a class is dumped as its name, inside an Array or Hash too.
    assert_equal(%|"CompatJuice::ClassJson"|, Oj.dump(ClassJson, :mode => :compat, :use_to_json => false))
    assert_equal(%|["CompatJuice::ClassJson"]|, Oj.dump([ClassJson], :mode => :compat, :use_to_json => false))
    assert_equal(%|{"a":"CompatJuice::ModuleJson"}|, Oj.dump({ 'a' => ModuleJson }, :mode => :compat, :use_to_json => false))
  end

  # Hash
  def test_non_str_hash
    json = Oj.dump({ 1 => true, 0 => false }, :mode => :compat)
    h = Oj.load(json, :mode => :strict)
    assert_equal({ '1' => true, '0' => false }, h)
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
    json = %{{"a\\nb":true,"c\\td":false}}
    obj = Oj.compat_load(json)
    assert_equal({"a\nb" => true, "c\td" => false}, obj)
  end

  def test_invalid_escapes_handled
    json = '{"subtext":"\"404er\” \w \k \3 \a"}'
    obj = Oj.compat_load(json)
    assert_equal({'subtext' => '"404er” w k 3 a'}, obj)
  end

  def test_unterminated_string_ending_in_backslash
    # unpack1 returns a string whose capacity equals its length, so the byte
    # after the terminator is outside the allocation and valgrind sees the read.
    json = ('{"a":"' + ('b' * 700) + '\\').unpack1('a*')
    err = assert_raises(EncodingError) { Oj.load(json, mode: :compat) }
    assert_match(/quoted string not terminated/, err.message)
  end

  # A key with an escape is copied to the heap until its value is set.
  def test_parse_error_after_an_escaped_key
    ['', ']'].each do |rest|
      assert_raises(EncodingError) { Oj.load(%({"\\n#{'k' * 100}":#{rest}), mode: :compat) }
    end
  end

  # The create_id value is copied to the heap until the object is closed.
  def test_parse_error_after_the_create_id
    ['', ']'].each do |rest|
      json = %({"json_class":"#{'C' * 100}"#{rest})
      assert_raises(EncodingError) { Oj.load(json, mode: :compat, create_additions: true) }
    end
  end

  # The second create_id frees the class name copied for the first. Without
  # that, valgrind reports the copy as lost.
  def test_json_object_duplicate_create_id
    json = %({"json_class":"#{'C' * 100}","json_class":"CompatJuice::Jeez","x":true,"y":58})
    assert_equal(Jeez.new(true, 58), Oj.load(json, mode: :compat, create_additions: true))
  end

  def test_hash_escaping
    json = Oj.to_json({'<>' => '<>'}, mode: :compat)
    assert_equal('{"<>":"<>"}', json)
  end

  def test_bignum_object
    dump_and_load(7 ** 55, false)
  end

  def test_json_object
    obj = Jeez.new(true, 58)
    json = Oj.to_json(obj)
    assert(%|{"json_class":"CompatJuice::Jeez","x":true,"y":58}| == json ||
          %|{"json_class":"CompatJuice::Jeez","y":58,"x":true}| == json)
    dump_to_json_and_load(obj, false)
  end

  def test_json_object_create_id
    Oj.default_options = { :create_id => 'kson_class', :create_additions => true}
    expected = Jeez.new(true, 58)
    json = %{{"kson_class":"CompatJuice::Jeez","x":true,"y":58}}
    obj = Oj.load(json)
    assert_equal(expected, obj)
    Oj.default_options = { :create_id => 'json_class' }
  end

  def test_bignum_compat
    json = Oj.dump(7 ** 55, :mode => :compat)
    b = Oj.load(json, :mode => :strict)
    assert_equal(30_226_801_971_775_055_948_247_051_683_954_096_612_865_741_943, b)
  end

  # BigDecimal
  def test_bigdecimal
    # BigDecimals are dumped as strings and can not be restored to the
    # original value without using an undocumented feature of the JSON gem.
    json = Oj.dump(BigDecimal('3.14159265358979323846'))
    # 2.4.0 changes the exponent to lowercase
    assert_equal('"0.314159265358979323846e1"', json.downcase)
  end

  def test_decimal_class
    big = BigDecimal('3.14159265358979323846')
    # :decimal_class is the undocumented feature.
    json = Oj.load('3.14159265358979323846', mode: :compat, decimal_class: BigDecimal)
    assert_equal(big, json)
  end

  def test_infinity
    assert_raises(Oj::ParseError) { Oj.load('Infinity', :mode => :strict) }
    x = Oj.load('Infinity', :mode => :compat)
    assert_equal('Infinity', x.to_s)
  end

  # Time
  def test_time_from_time_object
    t = Time.new(2015, 1, 5, 21, 37, 7.123456, -8 * 3600)
    expect = '"' + t.to_s + '"'
    json = Oj.dump(t)
    assert_equal(expect, json)
  end

  def test_date_compat
    orig = Date.new(2012, 6, 19)
    json = Oj.dump(orig, :mode => :compat)
    x = Oj.load(json, :mode => :compat)
    # Some Rubies implement Date as data and some as a real Object. Either are
    # okay for the test.
    if x.is_a?(String)
      assert_equal(orig.to_s, x)
    else # better be a Hash
      assert_equal({'year' => orig.year, 'month' => orig.month, 'day' => orig.day, 'start' => orig.start}, x)
    end
  end

  def test_datetime_compat
    orig = DateTime.new(2012, 6, 19, 20, 19, 27)
    json = Oj.dump(orig, :mode => :compat)
    x = Oj.load(json, :mode => :compat)
    # Some Rubies implement Date as data and some as a real Object. Either are
    # okay for the test.
    assert_equal(orig.to_s, x)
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
    obj = Oj.compat_load(input)
    assert_equal({ 'x' => true, 'y' => 58, 'z' => [1, 2, 3]}, obj)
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
    obj = Oj.compat_load(f)
    f.close()
    assert_equal({ 'x' => true, 'y' => 58, 'z' => [1, 2, 3]}, obj)
  end

  # symbol_keys option
  def test_symbol_keys
    json = %{{
  "x":true,
  "y":58,
  "z": [1,2,3]
}
}
    obj = Oj.compat_load(json, :symbol_keys => true)
    assert_equal({ :x => true, :y => 58, :z => [1, 2, 3]}, obj)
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
    obj = Oj.compat_load(json)
    assert_equal({ 'x' => true, 'y' => 58, 'z' => [1, 2, 3]}, obj)
  end

  def test_comment_c
    json = %{{
  "x"/*one*/:/*two*/true,
  "y":58,
  "z": [1,2,3]}
}
    obj = Oj.compat_load(json)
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
    obj = Oj.compat_load(json)
    assert_equal({ 'x' => true, 'y' => 58, 'z' => [1, 2, 3]}, obj)
  end

  def test_comment_only_stream_is_empty
    comment = '/* comment */'
    error = assert_raises(EncodingError) { Oj.compat_load(StringIO.new(comment)) }
    assert_match(/Empty input/, error.message)

    Tempfile.create('oj_comment') do |file|
      file.write(comment)
      file.flush
      error = assert_raises(EncodingError) { Oj.load_file(file.path, mode: :compat) }
      assert_match(/Empty input/, error.message)
    end
  end

  # If mimic_JSON has not been called then Oj.dump will call to_json on the
  # top level object only.
  def test_json_object_top
    obj = Jeez.new(true, 58)
    dump_to_json_and_load(obj, false)
  end

  # A child to_json should not be called.
  def test_json_object_child
    obj = { 'child' => Jeez.new(true, 58) }
    assert_equal('{"child":{"json_class":"CompatJuice::Jeez","x":true,"y":58}}', Oj.dump(obj))
  end

  def test_json_module_object
    obj = One::Two::Three::Deep.new()
    dump_to_json_and_load(obj, false)
  end

  def test_json_object_dump_create_id
    expected = Jeez.new(true, 58)
    json = Oj.to_json(expected)
    obj = Oj.compat_load(json, :create_additions => true)
    assert_equal(expected, obj)
  end

  def test_json_object_bad
    json = %{{"json_class":"CompatJuice::Junk","x":true}}
    begin
      Oj.compat_load(json, :create_additions => true)
    rescue Exception => e
      assert_equal('ArgumentError', e.class().name)
      return
    end
    assert(false, '*** expected an exception')
  end

  def test_json_object_create_cache
    expected = Jeez.new(true, 58)
    json = Oj.to_json(expected)
    obj = Oj.compat_load(json, :class_cache => true, :create_additions => true)
    assert_equal(expected, obj)
    obj = Oj.compat_load(json, :class_cache => false, :create_additions => true)
    assert_equal(expected, obj)
  end

  def test_json_object_create_cache_unresolved_class
    json = %{{"json_class":"CompatJuice::DefinedLater","x":true}}

    2.times do
      assert_raises(ArgumentError) { Oj.compat_load(json, :class_cache => true, :create_additions => true) }
    end
    later = Class.new do
      def self.json_create(_h)
        new
      end
    end
    CompatJuice.const_set(:DefinedLater, later)
    assert_equal(CompatJuice::DefinedLater, Oj.compat_load(json, :class_cache => true, :create_additions => true).class)
  ensure
    CompatJuice.send(:remove_const, :DefinedLater) if CompatJuice.const_defined?(:DefinedLater, false)
  end

  def test_json_object_create_id_other
    expected = Jeez.new(true, 58)
    json = Oj.to_json(expected)
    json.gsub!('json_class', '_class_')
    obj = Oj.compat_load(json, :create_id => '_class_', :create_additions => true)
    assert_equal(expected, obj)
  end

  def test_json_object_create_deep
    expected = One::Two::Three::Deep.new()
    json = Oj.to_json(expected)
    obj = Oj.compat_load(json, :create_additions => true)
    assert_equal(expected, obj)
  end

  def test_range
    json = Oj.dump(1..7)
    assert_equal('"1..7"', json)
  end

  def test_arg_passing
    json = Oj.to_json(Argy.new(), :max_nesting => 40)
    assert_match(/.*max_nesting.*40.*/, json)
  end

  # Oj.dump forwards its options hash to to_json. The json gem's generator
  # raises on keys it does not know as of json 3.0, so the options Oj acted
  # on must not reach it. Keys Oj does not know are passed through untouched.
  def test_dump_to_json_args_omit_oj_options
    keeper = ArgKeeper.new
    opts = { :mode => :compat, :use_to_json => true, :time_format => :ruby, :indent => 2, :allow_nan => true, :custom => 1 }
    Oj.dump(keeper, opts)
    assert_equal([{ :custom => 1 }], keeper.args)
    # The caller's hash is left alone.
    assert_equal({ :mode => :compat, :use_to_json => true, :time_format => :ruby, :indent => 2, :allow_nan => true, :custom => 1 }, opts)
  end

  # ActiveSupport's as_json reads :only and :except and compat mode reaches
  # it through to_json, so those two stay in even though Oj knows them.
  def test_dump_to_json_args_keep_only_and_except
    keeper = ArgKeeper.new
    Oj.dump(keeper, :mode => :compat, :use_to_json => true, :only => [:x], :except => [:y], :root => true)
    assert_equal([{ :only => [:x], :except => [:y], :root => true }], keeper.args)
  end

  def test_dump_to_json_args_same_hash_without_oj_options
    Oj.default_options = { :mode => :compat, :use_to_json => true }
    keeper = ArgKeeper.new
    opts = { :custom => 1 }
    Oj.dump(keeper, opts)
    assert_same(opts, keeper.args[0])
  end

  # Nested values are handed to to_json whether or not use_to_json is set,
  # so the options they receive have to be cleaned up as well.
  def test_dump_to_json_args_nested_without_use_to_json
    keeper = ArgKeeper.new
    Oj.dump([keeper], :mode => :compat, :time_format => :ruby, :custom => 1)
    assert_equal([{ :custom => 1 }], keeper.args)
  end

  def test_dump_to_json_args_custom_mode
    keeper = ArgKeeper.new
    Oj.dump(keeper, :mode => :custom, :use_to_json => true, :omit_nil => true, :custom => 1)
    assert_equal([{ :custom => 1 }], keeper.args)
  end

  def test_max_nesting
    assert_raises() { Oj.to_json([[[[[]]]]], :max_nesting => 3) }
    assert_raises() { Oj.dump([[[[[]]]]], :max_nesting => 3, :mode=>:compat) }

    assert_raises() { Oj.to_json([[]], :max_nesting => 1) }
    assert_equal('[[]]', Oj.to_json([[]], :max_nesting => 2))

    assert_raises() { Oj.dump([[]], :max_nesting => 1, :mode=>:compat) }
    assert_equal('[[]]', Oj.dump([[]], :max_nesting => 2, :mode=>:compat))

    assert_raises() { Oj.to_json([[3]], :max_nesting => 1) }
    assert_equal('[[3]]', Oj.to_json([[3]], :max_nesting => 2))

    assert_raises() { Oj.dump([[3]], :max_nesting => 1, :mode=>:compat) }
    assert_equal('[[3]]', Oj.dump([[3]], :max_nesting => 2, :mode=>:compat))

  end

  def test_bad_unicode
    assert_raises() { Oj.to_json("\xE4xy") }
  end

  def test_bad_unicode_e2
    assert_raises() { Oj.to_json("L\xE2m ") }
  end

  def test_bad_unicode_start
    assert_raises() { Oj.to_json("\x8abc") }
  end

  def test_parse_to_s
    s = Stringy.new
    assert_equal([1, 2], Oj.load(s, :mode => :compat))
  end

  def test_invalid_integer_part
    %w(-01 01 00 -00 012 -012 - -e5 -.5 .5).each do |num|
      [num, "[#{num}]", %{{"a":#{num}}}, " #{num}"].each do |json|
        assert_raises(EncodingError, "#{json.inspect}") {
          Oj.load(json, mode: :compat)
        }
        assert_raises(EncodingError, "#{json.inspect} from an IO") {
          Oj.load(StringIO.new(json), mode: :compat)
        }
      end
    end
    assert_equal([0, -0, 0.5, -0.5, 10, 0.0, 105.0, -3], Oj.load('[0,-0,0.5,-0.5,10,0e0,1.05e2,-3]', mode: :compat))
    assert_equal([0, 10], Oj.load(StringIO.new('[0,10]'), mode: :compat))
  end

  def test_invalid_sign_and_fraction
    %w(+1 ++1234 +0 -+1 1. -2. 0.e1 2.e3 2.e+3 2.e-3 1.E5).each do |num|
      [num, "[#{num}]", %{{"a":#{num}}}, " #{num}"].each do |json|
        assert_raises(EncodingError, "#{json.inspect}") {
          Oj.load(json, mode: :compat)
        }
        assert_raises(EncodingError, "#{json.inspect} from an IO") {
          Oj.load(StringIO.new(json), mode: :compat)
        }
      end
    end
    Tempfile.create('oj_number') do |f|
      f.write('[+1]')
      f.flush
      assert_raises(EncodingError) {
        Oj.load_file(f.path, mode: :compat)
      }
      f.truncate(0)
      f.rewind
      f.write('[1.]')
      f.flush
      assert_raises(EncodingError) {
        Oj.load_file(f.path, mode: :compat)
      }
    end
    assert_equal([1.5, 20.0, -0.25, 2000.0, 0.02], Oj.load('[1.5,2.0e1,-0.25,2.0e3,2e-2]', mode: :compat))
    assert_equal([1.5, 20.0, 2000.0], Oj.load(StringIO.new('[1.5,2.0e1,2.0e3]'), mode: :compat))
  end

  def test_form_feed_is_not_whitespace
    ["\f1", "1\f", "[\f1]", "[1\f]", "[1\f,2]", %{{\f"a":1}}, %{{"a"\f:1}}, %{{"a":\f1}}, %{{"a":1\f}}].each do |json|
      assert_raises(EncodingError, "#{json.inspect}") {
        Oj.load(json, mode: :compat)
      }
      assert_raises(EncodingError, "#{json.inspect} from an IO") {
        Oj.load(StringIO.new(json), mode: :compat)
      }
    end
    assert_equal([1, 2], Oj.load(" [\t1,\r\n2 ] ", mode: :compat))
    assert_equal([1, 2], Oj.load(StringIO.new(" [\t1,\r\n2 ] "), mode: :compat))
  end

  def test_nul_after_document
    ["123\0", "[1]\0", %{{"a":1}\0}, %{"a"\0}, "true\0", "[1]\0 [2]", "\0 1", "1\0\0"].each do |json|
      assert_raises(EncodingError, "#{json.inspect}") {
        Oj.load(json, mode: :compat)
      }
      assert_raises(EncodingError, "#{json.inspect} from an IO") {
        Oj.load(StringIO.new(json), mode: :compat)
      }
    end
    assert_equal(123, Oj.load('123', mode: :compat))
    assert_equal(123, Oj.load(StringIO.new('123'), mode: :compat))
  end

  def test_nul_inside_document
    ["123\0 ", "[1\0]", "[1\0,2]"].each do |json|
      assert_raises(EncodingError, "#{json.inspect}") {
        Oj.load(json, mode: :compat)
      }
      assert_raises(EncodingError, "#{json.inspect} from an IO") {
        Oj.load(StringIO.new(json), mode: :compat)
      }
    end
  end

  def test_nul_from_pipe_and_file
    ["123\0", "123\0 ", "[1\0]", "[1]\0"].each do |json|
      IO.pipe do |r, w|
        w.write(json)
        w.close
        assert_raises(EncodingError, "#{json.inspect} from a pipe") {
          Oj.load(r, mode: :compat)
        }
      end
      Tempfile.create('oj_nul') do |f|
        f.binmode
        f.write(json)
        f.close
        assert_raises(EncodingError, "#{json.inspect} from a file") {
          Oj.load_file(f.path, mode: :compat)
        }
      end
    end
    IO.pipe do |r, w|
      w.write('[1,2]')
      w.close
      assert_equal([1, 2], Oj.load(r, mode: :compat))
    end
  end

  def test_form_feed_ends_line_comment
    json = "[1, // c\f2]"
    assert_equal([1, 2], Oj.load(json, mode: :compat))
    assert_equal([1, 2], Oj.load(StringIO.new(json), mode: :compat))
  end

  def test_nul_error_column
    err = assert_raises(EncodingError) { Oj.load("[1]\0", mode: :compat) }
    assert_match(/\(after \) at line 1, column 4\b/, err.message)
    err = assert_raises(EncodingError) { Oj.load(StringIO.new("[1]\0"), mode: :compat) }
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
    assert_equal([1], Oj.load(reader.new('[1]'), mode: :compat))
    assert_equal([1], Oj.load(partial.new('[1]'), mode: :compat))
    assert_raises(EncodingError) { Oj.load(reader.new("[1]\0"), mode: :compat) }
  end

  def test_unescaped_control_characters
    (1..0x1f).each do |ord|
      long = "#{'x' * 21}#{ord.chr}#{'y' * 21}"
      [%{["a#{ord.chr}b"]}, %{["#{long}"]}, %{["\\n#{long}"]}, %{{"a#{ord.chr}":1}}].each do |json|
        assert_raises(EncodingError, "0x#{ord.to_s(16)} in #{json.inspect}") {
          Oj.load(json, mode: :compat)
        }
        assert_raises(EncodingError, "0x#{ord.to_s(16)} in #{json.inspect} from an IO") {
          Oj.load(StringIO.new(json), mode: :compat)
        }
      end
      # Modes other than strict and compat are left lenient.
      assert_equal("a#{ord.chr}b", Oj.load(%{"a#{ord.chr}b"}, mode: :object))
    end
    assert_equal(["a\u0001\tb"], Oj.load('["a\\u0001\\tb"]', mode: :compat))
  end

  # The json gem lets a backslash escape any other character but a control
  # character, so "\x" is "x" while a backslash followed by a tab is an error.
  def test_backslash_before_control_character
    (0..0x1f).each do |ord|
      long = "#{'x' * 21}\\#{ord.chr}#{'y' * 21}"
      [%{["\\#{ord.chr}"]}, %{["a\\#{ord.chr}b"]}, %{["\\n#{long}"]}, %{{"a\\#{ord.chr}":1}}, %{{"k":"\\#{ord.chr}"}}].each do |json|
        assert_raises(EncodingError, "0x#{ord.to_s(16)} in #{json.inspect}") {
          Oj.load(json, mode: :compat)
        }
        assert_raises(EncodingError, "0x#{ord.to_s(16)} in #{json.inspect} from an IO") {
          Oj.load(StringIO.new(json), mode: :compat)
        }
      end
    end
    Tempfile.create('backslash_ctrl') do |f|
      f.write(%{["\\\t"]})
      f.flush
      assert_raises(EncodingError) { Oj.load_file(f.path, mode: :compat) }
    end
    ['["\\ "]', '["\\x41"]', '["\\a"]', '["\\U1234"]', '["\\\'"]', "[\"\\\u00e9\"]", "[\"\\\u{1F300}\"]"].each do |json|
      expected = json[3..-3]
      assert_equal([expected], Oj.load(json, mode: :compat), json)
      assert_equal([expected], Oj.load(StringIO.new(json), mode: :compat), "#{json} from an IO")
    end
    error = assert_raises(EncodingError) { Oj.load(StringIO.new('["a\\'), mode: :compat) }
    assert_includes(error.message, 'not terminated')
  end

  def test_parse_large_string
    error = assert_raises() { Oj.load(%|{"a":"aaaaaaaaaa\0aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}|) }
    assert_includes(error.message, 'NULL byte in string')

    error = assert_raises() { Oj.load(%|{"a":"aaaaaaaaaaaaaaaaaaaa                       }|) }
    assert_includes(error.message, 'quoted string not terminated')

    json =<<~JSON
      {
        "a": "\\u3074\\u30fc\\u305f\\u30fc",
        "b": "aaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      }
    JSON
    assert_equal('ぴーたー', Oj.load(json)['a'])
  end

  def test_parse_large_escaped_string
    invalid_json = %|{"a":"aaaa\\nbbbb\\rcccc\\tddd\\feee\\bf/\\\\\\u3074\\u30fc\\u305f\\u30fc                             }|
    error = assert_raises() { Oj.load(invalid_json) }
    assert_includes(error.message, 'quoted string not terminated')

    json = '"aaaa\\nbbbb\\rcccc\\tddd\\feee\\bf/\\\\\\u3074\\u30fc\\u305f\\u30fc             "'
    assert_equal("aaaa\nbbbb\rcccc\tddd\feee\bf/\\ぴーたー             ", Oj.load(json))
  end

  def test_invalid_to_s
    obj = Object.new
    def obj.to_s
      nil
    end

    assert_raises(TypeError) { Oj.dump(obj, mode: :compat) }
  end

  # An exception that was never raised has a nil backtrace, and exception_alt()
  # handed that straight to dump_array().
  def test_exception_without_a_backtrace
    Oj.add_to_json(Exception)

    assert_equal('{"json_class":"RuntimeError","m":"boom","b":null}',
                 Oj.dump(RuntimeError.new('boom'), :mode => :compat))

    raised = begin
      raise 'raised'
    rescue StandardError => e
      e
    end
    json = Oj.dump(raised, :mode => :compat)
    assert_match(/"m":"raised"/, json)
    assert_match(/"b":\["/, json)
  ensure
    Oj.remove_to_json(Exception)
  end

  def test_exception_message_not_a_string
    Oj.add_to_json(Exception)

    custom = Object.new
    def custom.to_json(*)
      '"custom"'
    end
    [[nil, 'null'], [[1, 2], '[1,2]'], [42, '42'], [{ 'a' => 1 }, '{"a":1}'], [custom, '"custom"']].each do |message, json|
      e = RuntimeError.new('boom')
      e.define_singleton_method(:message) { message }
      assert_equal(%({"json_class":"RuntimeError","m":#{json},"b":null}), Oj.dump(e, mode: :compat))
    end

    e = RuntimeError.new('boom')
    e.define_singleton_method(:message) { [1, 2] }
    assert_raises() { Oj.dump(e, mode: :compat, max_nesting: 1) }
  ensure
    Oj.remove_to_json(Exception)
  end

  # A per call :create_id => nil freed the buffer the default options own, so
  # the default was left pointing at freed memory and the second call freed it
  # again.
  def test_create_id_nil_per_call_leaves_the_default_alone
    Oj.default_options = {:create_id => 'my_class'}

    2.times { Oj.dump({'a' => 1}, :create_id => nil) }
    assert_equal('my_class', Oj.default_options[:create_id])
  end

  def test_to_json_raising_in_to_json
    assert_raises(ArgumentError) { Oj.to_json(['x' * 5000, RaisesInToJson.new]) }
  end

  def test_dump_circular_raising_in_to_json
    assert_raises(ArgumentError) {
      Oj.dump(['x' * 5000, RaisesInToJson.new], mode: :compat, use_to_json: true, circular: true)
    }
  end

  # Clearing the create_id leaves it NULL, and a replacement of the same length
  # as the cleared one reached a strcmp() against that NULL.
  def test_create_id_set_after_being_cleared
    Oj.default_options = {:create_id => nil}
    assert_nil(Oj.default_options[:create_id])

    Oj.default_options = {:create_id => ''}
    assert_equal('', Oj.default_options[:create_id])

    Oj.default_options = {:create_id => 'back'}
    assert_equal('back', Oj.default_options[:create_id])
  end

  def test_deeply_nested_ranges
    [->(r) { Range.new(nil, r) }, ->(r) { Range.new(r, nil) }].each do |wrap|
      r = 1..2
      200.times { r = wrap.call(r) }
      json = Oj.dump(r, mode: :compat)
      (0..4000).step(5) do |k|
        assert_equal(%(["#{'x' * k}",#{json}]), Oj.dump(['x' * k, r], mode: :compat), k.to_s)
      end
    end
  end

  def test_mimic_dump_without_an_object
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      require 'oj'
      Oj.mimic_JSON
      begin
        JSON.dump
      rescue ArgumentError
        print 'ArgumentError'
      end
    RUBY
    assert_predicate(status, :success?, err)
    assert_equal('ArgumentError', out)
  end

  # JSON.dump accepts NaN and Infinity, JSON.generate, JSON() and to_json do not.
  # That goes for both the JSON::State of the json gem and the one of Oj.
  def test_mimic_dump_nan_and_infinity
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    code = <<~RUBY
      require 'oj'
      require 'stringio'
      Oj.mimic_JSON
      GC.start
      class Wrap
        def to_json(*a)
          {'v' => Float::NAN}.to_json(*a)
        end
      end
      class Spy
        attr_reader :arg
        def to_json(*a)
          @arg = a.first
          '1'
        end
      end
      def try
        yield
      rescue JSON::GeneratorError
        'GeneratorError'
      end
      values = [Float::NAN, Float::INFINITY, -Float::INFINITY]
      io = StringIO.new
      JSON.dump(values, io)
      lines = [JSON.dump(Float::NAN), JSON.dump({'a' => values}), io.string, JSON.dump([Wrap.new])]
      lines << JSON.load(JSON.dump(values)).inspect
      lines << try { JSON.generate(values) }
      lines << try { JSON(values) }
      lines << try { JSON[values] }
      lines << try { values.to_json }
      io = StringIO.new
      lines << try { JSON.dump(values, allow_nan: false) }
      lines << try { JSON.dump(values, io, allow_nan: false) }
      lines << try { JSON.dump(values, io, 5, allow_nan: false) }
      lines << try { JSON.dump([Wrap.new], allow_nan: false) }
      lines << io.string.inspect
      spy = Spy.new
      JSON.dump([spy])
      lines << spy.arg.instance_of?(JSON.state) << spy.arg.allow_nan?
      print lines.join("\n")
    RUBY
    prefixes = ['']
    # The Hash#to_json of TruffleRuby's own json does not take the State that a
    # to_json gets from Oj, whatever the values are.
    prefixes << "require 'json'\n" unless RUBY_ENGINE == 'truffleruby'
    prefixes.each do |prefix|
      out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', prefix + code)
      assert_predicate(status, :success?, err)
      assert_equal(['NaN',
                    '{"a":[NaN,Infinity,-Infinity]}',
                    '[NaN,Infinity,-Infinity]',
                    '[{"v":NaN}]',
                    '[NaN, Infinity, -Infinity]',
                    'GeneratorError',
                    'GeneratorError',
                    'GeneratorError',
                    'GeneratorError',
                    'GeneratorError',
                    'GeneratorError',
                    'GeneratorError',
                    'GeneratorError',
                    '""',
                    'true',
                    'true'], out.split("\n"))
    end
  end

  # Oj::Rails.mimic_JSON keeps the JSON() of the json gem and leaves the Oj
  # default options alone. JSON() calls JSON[obj, nil] since json 2.11.0 and
  # JSON.generate before, so JSON[obj, nil] is checked with every version.
  def test_rails_mimic_json_function
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~'RUBY')
      require 'json'
      require 'oj'
      Oj::Rails.mimic_JSON
      class Spy
        attr_reader :arg
        def to_json(*a)
          @arg = a.first
          '1'
        end
      end
      calls = [->(obj) { JSON[obj, nil] }]
      calls << ->(obj) { JSON(obj) } if Gem::Version.new('2.11.0') <= Gem::Version.new(JSON::VERSION)
      calls.each do |call|
        spy = Spy.new
        call.([spy])
        puts spy.arg.instance_of?(JSON.state)
        begin
          puts call.(["\xff"]).inspect
        rescue JSON::GeneratorError
          puts 'GeneratorError'
        end
      end
    RUBY
    assert_predicate(status, :success?, err)
    assert_equal([%w[true GeneratorError]], out.split("\n").each_slice(2).to_a.uniq)
  end

  # The json gem adds a to_json to Object. A class or module without a to_json
  # of its own is dumped as its name by Oj, so the Oj options still apply.
  def test_class_to_json_with_json_gem
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~'RUBY')
      require 'json'
      require 'oj'
      Object.const_set("\u00C9cole", Class.new)
      class Plain; end
      class RaisingToS
        def self.to_s
          raise 'to_s called'
        end
      end
      class Own
        def self.to_json(*_a)
          '"Own.to_json"'
        end
      end
      class Sub < Own; end
      module Ext
        def to_json(*_a)
          '"Ext#to_json"'
        end
      end
      class Extended
        extend Ext
      end
      class Prepended
        singleton_class.prepend(Ext)
      end
      opts = { mode: :compat, use_to_json: true }
      ecole = Object.const_get("\u00C9cole")
      lines = []
      lines << Oj.dump([ecole], **opts, escape_mode: :ascii)
      w = Oj::StringWriter.new(**opts, escape_mode: :ascii)
      w.push_value(ecole)
      lines << w.to_s.strip
      lines << Oj.dump({ 'a' => Plain }, **opts, only: [:a], except: [:b])
      lines << Oj.dump([RaisingToS], **opts)
      lines << Oj.dump([Plain, Plain, Own, Own, Sub, Extended, Prepended], **opts)
      class Module
        def to_json(*_a)
          '"Module#to_json"'
        end
      end
      lines << Oj.dump([Plain], **opts)
      print lines.join("\n")
    RUBY
    assert_predicate(status, :success?, err)
    assert_equal(['["\u00c9cole"]',
                  '"\u00c9cole"',
                  '{"a":"Plain"}',
                  '["RaisingToS"]',
                  '["Plain","Plain","Own.to_json","Own.to_json","Own.to_json","Ext#to_json","Ext#to_json"]',
                  '["Module#to_json"]'], out.split("\n"))
  end

  def test_mimic_class_to_json
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~'RUBY')
      require 'oj'
      Oj.mimic_JSON
      Object.const_set("\u00C9cole", Class.new)
      class Plain; end
      class Klass
        def self.to_json(*_a)
          '"Klass.to_json"'
        end
      end
      print [Oj.dump([Object.const_get("\u00C9cole")], ascii_only: true),
             JSON.dump(Klass),
             JSON.generate([Klass, Plain])].join("\n")
    RUBY
    assert_predicate(status, :success?, err)
    assert_equal(['["\u00c9cole"]', '"Klass.to_json"', '["Klass.to_json","Plain"]'], out.split("\n"))
  end

  # On Windows a String key of :match_string becomes a regexp that only oj
  # refers to, also while a writer parses its options. GC.stress in a new
  # process reuses the slot of a collected regexp at once, unlike a large heap.
  def test_match_string_with_string_key_survives_gc
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      require 'oj'
      class Rex
        def self.json_create(s)
          'rex:' + s
        end
      end
      GC.stress = true
      Oj::StringWriter.new(match_string: {'^a' => Rex, /^b/ => Rex, '^c' => Rex})
      objs = Array.new(10) do
        Oj.load('["zzz","aaa","zzz","aaa"]', mode: :compat, create_additions: true, match_string: {'^z' => Rex})
      end
      GC.stress = false
      print objs.uniq.inspect
    RUBY
    assert_predicate(status, :success?, err)
    assert_equal('[["rex:zzz", "aaa", "rex:zzz", "aaa"]]', out)
  end

  # A compaction in json_create moves the class and the regexps of :match_string
  # unless they are marked. This runs in its own process because with Ruby 3.2
  # each GC.verify_compaction_references(expand_heap: true) doubles the heap.
  def test_match_string_after_compaction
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
      class Create
        def self.json_create(_h)
          GC.verify_compaction_references(expand_heap: true, toward: :empty)
          new
        end
      end
      class Rex
        def self.json_create(s)
          'rex:' + s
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
      json = '[{"json_class":"Create"},"zz","a"]'
      [:compat, :custom].each do |mode|
        [:string, :io].each do |kind|
          input = -> { :io == kind ? Reader.new(json) : json }
          # The match_string hashes are made in each call. When they were made
          # before the loop, the class was not moved here.
          obj = Oj.load(input.call, mode: mode, create_additions: true, match_string: {'^z' => Rex})
          puts [mode, kind, :string, obj[0].class, *obj[1..]].join(' ')
          obj = Oj.load(input.call, mode: mode, create_additions: true, match_string: {/^z/ => Rex})
          puts [mode, kind, :regexp, obj[0].class, *obj[1..]].join(' ')
        end
      end
    RUBY
    assert_predicate(status, :success?, err)
    expected = [:compat, :custom].product([:string, :io], [:string, :regexp]).map do |mode, kind, key|
      "#{mode} #{kind} #{key} Create rex:zz a\n"
    end
    assert_equal(expected.join, out)
  end

  def test_compat_load_ignores_default_mode
    orig = Oj.default_options
    reader_class = Class.new do
      def initialize(json)
        @io = StringIO.new(json)
      end

      def read(*args)
        @io.read(*args)
      end
    end

    [:object, :strict, :null, :wab, :custom, :rails, :compat].each do |mode|
      Oj.default_options = { :mode => mode }
      assert_equal('x41', Oj.compat_load('"\x41"'), "default mode #{mode}")
      assert_equal('x41', Oj.load('"\x41"', :mode => :compat), "default mode #{mode}")

      str_err_class = (mode == :compat || mode == :rails) ? EncodingError : Oj::ParseError
      stream_err_class = (mode == :compat) ? EncodingError : Oj::ParseError

      err = assert_raises(str_err_class, "compat_load('01') with default mode #{mode}") { Oj.compat_load('01') }
      assert_match(/not a number/, err.message)
      refute_match(/Empty input/, err.message)
      if mode == :compat || mode == :rails
        assert_match(/ in '01/, err.message)
      else
        refute_match(/ in '/, err.message)
      end

      err2 = assert_raises(EncodingError, "load('01', mode: :compat) with default mode #{mode}") { Oj.load('01', :mode => :compat) }
      assert_match(/not a number/, err2.message)
      refute_match(/Empty input/, err2.message)
      assert_match(/ in '01/, err2.message)

      stream_err = assert_raises(stream_err_class, "compat_load(io '01') with default mode #{mode}") { Oj.compat_load(reader_class.new('01')) }
      assert_match(/not a number/, stream_err.message)
      refute_match(/Empty input/, stream_err.message)

      trunc_err = assert_raises(stream_err_class, "compat_load(io '{\"a\":1') with default mode #{mode}") { Oj.compat_load(reader_class.new('{"a":1')) }
      assert_match(/Hash\/Object not terminated/, trunc_err.message)
      refute_match(/Empty input/, trunc_err.message)
    end
  ensure
    Oj.default_options = orig
  end

  def test_compat_load_preserves_default_error_and_numeric_semantics
    orig = Oj.default_options
    reader_class = Class.new do
      def initialize(json)
        @io = StringIO.new(json)
      end

      def read(*args)
        @io.read(*args)
      end
    end

    Oj.default_options = { :mode => :object, :bigdecimal_load => :bigdecimal }
    assert_instance_of(BigDecimal, Oj.compat_load('1.23'))
    assert_instance_of(BigDecimal, Oj.compat_load(reader_class.new('1.23')))
    assert_instance_of(Float, Oj.load('1.23', :mode => :compat))
    assert_instance_of(Float, Oj.compat_load('1.23', :mode => :compat))

    Oj.default_options = { :mode => :object, :bigdecimal_load => :auto }
    assert_instance_of(BigDecimal, Oj.compat_load('0.12345678901234567890'))
    assert_instance_of(Float, Oj.load('0.12345678901234567890', :mode => :compat))

    secret_json = '{"secret":"hunter2",bad}'
    err = assert_raises(Oj::ParseError) { Oj.compat_load(secret_json) }
    refute_includes(err.message, 'hunter2')

    err_compat = assert_raises(EncodingError) { Oj.compat_load('01', :mode => :compat) }
    assert_match(/not a number/, err_compat.message)
    assert_match(/ in '01/, err_compat.message)
  ensure
    Oj.default_options = orig
  end

  # A to_json gets the depth it is called at in the state, for both the
  # JSON::State of the json gem and the one of Oj. The State of the caller is
  # left alone, so it can be frozen, shared by threads and used after an error.
  def test_mimic_state_depth
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    code = <<~'RUBY'
      require 'oj'
      Oj.mimic_JSON
      class SubArray < Array; end
      class Depth
        def to_json(state, *)
          state.depth.to_s
        end
      end
      class Generate
        def to_json(*args)
          JSON.generate([3], *args)
        end
      end
      class Fail
        def to_json(*)
          raise 'failed'
        end
      end
      class Slow
        def to_json(*args)
          STARTED << true
          GO.pop
          [1].to_json(*args)
        end
      end
      STARTED = Queue.new
      GO = Queue.new
      def try
        yield
      rescue StandardError => e
        e.class.name
      end
      def nest(value, levels)
        levels.times { value = [value] }
        value
      end
      state = JSON::State.new(indent: ' ', array_nl: "\n", max_nesting: 5)
      lines = []
      lines << JSON.generate([Depth.new, [Depth.new], Depth.new], state) << state.depth
      lines << JSON.generate([[Generate.new]], state) << state.depth
      lines << try { JSON.generate([[Fail.new]], state) } << state.depth
      lines << try { JSON.generate([[SubArray[[[[1]]]]]], state) } << state.depth
      lines << try { JSON.generate([[[[[[1]]]]]], state) } << state.depth
      state.depth = 2
      lines << JSON.generate([SubArray[1]], state) << state.depth
      lines << [SubArray[1]].to_json(state) << state.depth
      state.depth = 0

      thread = Thread.new { JSON.generate([[Slow.new]], state) }
      STARTED.pop
      lines << JSON.generate([1], state)
      GO << true
      lines << thread.value << state.depth
      lines << try { JSON.generate([SubArray[1]], state.freeze) }

      # Without a max_nesting each to_json has the 1000 levels of Oj.
      deep = nest(SubArray[nest(1, 600)], 600)
      [0, 1000].each do |max|
        lines << try { JSON.pretty_generate(deep, max_nesting: max).count('[') }
      end
      print lines.map(&:to_s).map(&:inspect).join("\n")
    RUBY
    prefixes = ['']
    # The json of TruffleRuby has a JSON::State that is not the State Oj uses.
    prefixes << "require 'json'\n" unless RUBY_ENGINE == 'truffleruby'
    prefixes.each do |prefix|
      out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', prefix + code)
      assert_predicate(status, :success?, err)
      assert_equal(["[\n 1,\n [\n  2\n ],\n 1\n]", '0',
                    "[\n [\n  [\n   3\n  ]\n ]\n]", '0',
                    'RuntimeError', '0',
                    'JSON::NestingError', '0',
                    'JSON::NestingError', '0',
                    "[\n   [\n    1\n   ]\n  ]", '2',
                    "[\n   [\n    1\n   ]\n  ]", '2',
                    "[\n 1\n]",
                    "[\n [\n  [\n   1\n  ]\n ]\n]", '0',
                    "[\n [\n  1\n ]\n]",
                    '1201', 'JSON::NestingError'].map(&:inspect), out.split("\n"))
    end
  end

  def test_mimic_pretty_generate_state
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    code = <<~'RUBY'
      require 'oj'
      Oj.mimic_JSON
      class SubArray < Array; end
      class SubState < JSON::State; end
      class BadState < JSON::State
        def to_hash
          nil
        end
      end
      class CircularNode
        def to_json(*a)
          {'a' => self}.to_json(*a)
        end
      end
      class DepthSetter
        def to_json(state)
          state.depth = 5
          '1'
        end
      end
      def try
        yield
      rescue StandardError => e
        e.class
      end
      opts = {indent: ' ', array_nl: "\n"}
      state = JSON::State.new(opts)
      lines = []
      [state, state.dup.freeze, SubState.new(opts)].each do |s|
        lines << JSON.pretty_generate([1, SubArray[2]], s) << s.generate([1, SubArray[2]]) << s.depth
      end
      state.depth = 1
      lines << JSON.pretty_generate([1], state) << state.generate([1]) << state.depth
      lines << JSON.pretty_generate({'a' => [1]}, JSON::State.new) << JSON::State.new.generate({'a' => [1]})
      [{max_nesting: 1}, {allow_nan: true}, {ascii_only: true}].each do |h|
        [[[1]], [0.0 / 0.0], ["\u00e9"]].each do |obj|
          lines << try { JSON.pretty_generate(obj, JSON::State.new(h)) } << try { JSON::State.new(h).generate(obj) }
        end
      end

      lines << try { JSON.pretty_generate(CircularNode.new, JSON::State.new) }
      state = JSON::State.new
      lines << JSON.pretty_generate([DepthSetter.new], state) << state.depth

      hash = {indent: '#'}.freeze
      to_hash = Object.new
      to_hash.define_singleton_method(:to_hash) { hash }
      bad_to_hash = Object.new
      bad_to_hash.define_singleton_method(:to_hash) { nil }
      [nil, false, [], hash, to_hash, true, 3, 'x', Object.new, bad_to_hash, BadState.new].each do |o|
        lines << try { JSON.pretty_generate([1], o) }
      end
      print lines.map(&:to_s).map(&:inspect).join("\n")
    RUBY
    prefixes = ['']
    # The json of TruffleRuby has a JSON::State that is not the State Oj uses.
    prefixes << "require 'json'\n" unless RUBY_ENGINE == 'truffleruby'
    prefixes.each do |prefix|
      out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', prefix + code)
      assert_predicate(status, :success?, err)
      nested = "[\n 1,\n [\n  2\n ]\n]"
      pretty = "[\n  1\n]"
      assert_equal([nested, nested, '0',
                    nested, nested, '0',
                    nested, nested, '0',
                    "[\n  1\n ]", "[\n  1\n ]", '1',
                    '{"a":[1]}', '{"a":[1]}',
                    'JSON::NestingError', 'JSON::NestingError',
                    'JSON::GeneratorError', 'JSON::GeneratorError',
                    %{["\u00e9"]}, %{["\u00e9"]},
                    '[[1]]', '[[1]]', '[NaN]', '[NaN]', %{["\u00e9"]}, %{["\u00e9"]},
                    '[[1]]', '[[1]]', 'JSON::GeneratorError', 'JSON::GeneratorError', '["\\u00e9"]', '["\\u00e9"]',
                    'JSON::NestingError', '[1]', '0',
                    pretty, pretty, pretty, "[\n#1\n]", "[\n#1\n]",
                    'TypeError', 'TypeError', 'TypeError', 'TypeError', 'TypeError', 'TypeError'].map(&:inspect), out.split("\n"))
    end
  end

  def test_mimic_dump_limit_nested_to_json
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    code = <<~'RUBY'
      require 'oj'
      Oj.mimic_JSON
      class Tree
        def initialize(n)
          @n = n
        end

        def to_json(*a)
          (@n.zero? ? [] : [Tree.new(@n - 1)]).to_json(*a)
        end
      end
      def try
        yield.class
      rescue JSON::NestingError => e
        e.class
      end
      tree = Tree.new(120)
      [[150], [nil, 150], [{max_nesting: 150}], [nil, {max_nesting: 150}], [nil, 110, {max_nesting: 150}],
       [0], [{max_nesting: 0}], [{max_nesting: nil}], [{max_nesting: false}], [150, {allow_nan: false}]].each do |args|
        puts try { JSON.dump(tree, *args) }
      end
      [[], [110], [nil, 110], [{max_nesting: 110}], [nil, 150, {max_nesting: 110}], [{allow_nan: false}]].each do |args|
        puts try { JSON.dump(tree, *args) }
      end
    RUBY
    prefixes = ['']
    # The json of TruffleRuby has a JSON::State that is not the State Oj uses.
    prefixes << "require 'json'\n" unless RUBY_ENGINE == 'truffleruby'
    prefixes.each do |prefix|
      out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', prefix + code)
      assert_predicate(status, :success?, err)
      assert_equal((['String'] * 10) + (['JSON::NestingError'] * 6), out.split("\n"))
    end
  end

  # Only with the to_json of Oj. The one of older json gems leaves the depth in
  # the state after a NestingError.
  def test_mimic_state_after_nesting_error
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~'RUBY')
      require 'oj'
      Oj.mimic_JSON
      class SubArray < Array; end
      class Rescue
        def initialize(value)
          @value = value
        end

        def to_json(*args)
          @value.to_json(*args)
        rescue JSON::NestingError
          '"too deep"'
        end
      end
      def try
        yield
      rescue JSON::NestingError
        'NestingError'
      end
      cycle = []
      cycle << cycle
      obj = [Rescue.new(cycle), SubArray[1]]
      puts try { JSON.generate(obj) }
      puts try { JSON.dump(obj) }
      puts try { JSON.generate(obj, JSON::State.new(indent: ' ')) }
      ['', ' '].each do |indent|
        state = JSON::State.new(indent: indent)
        puts try { cycle.to_json(state) }, try { [1].to_json(state) }
        puts try { Oj.dump(cycle, state) }, try { [1].to_json(state) }
      end
    RUBY
    assert_predicate(status, :success?, err)
    assert_equal(['["too deep",[1]]',
                  '["too deep",[1]]',
                  '[ "too deep", [  1 ]]',
                  'NestingError', '[1]', 'NestingError', '[1]',
                  'NestingError', '[ 1]', 'NestingError', '[ 1]'], out.split("\n"))
  end

  def test_mimic_json_load_ignores_default_mode
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      require 'oj'
      Oj.mimic_JSON
      Oj.default_options = { :mode => :object }
      puts JSON.load('"\\x41"')
      begin
        JSON.load('01')
      rescue JSON::ParserError => e
        puts e.class.name
        puts e.message
      end
      begin
        JSON.load('1e')
      rescue JSON::ParserError => e
        puts e.class.name
      end
    RUBY
    assert_predicate(status, :success?, err)
    lines = out.lines(chomp: true)
    assert_equal('x41', lines[0])
    assert_equal('JSON::ParserError', lines[1])
    assert_match(/not a number/, lines[2])
    refute_match(/Empty input/, lines[2])
    assert_equal('JSON::ParserError', lines[3])
  end

  def test_mimic_exponent_without_digits
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~'RUBY')
      require 'stringio'
      require 'bigdecimal'
      require 'oj'
      Oj.mimic_JSON
      ['1e', '1E+', '-1.5e-', "#{'9' * 30}e"].each do |num|
        [num, "[#{num}]", %({"a":#{num}})].each do |json|
          [
            -> { JSON.load(json) },
            -> { JSON.load(StringIO.new(json)) },
            -> { JSON.parse(json) },
            -> { JSON.parse!(json) },
            -> { JSON.parse(json, decimal_class: BigDecimal) }
          ].each do |load|
            p load.call
          rescue StandardError => e
            puts "#{e.class} #{e.message[0, 12]}"
          end
        end
      end
      p JSON.load('[1e2,1.5E-1]'), JSON.load(StringIO.new('[1e+2]'))
    RUBY
    assert_predicate(status, :success?, err)
    assert_equal((['JSON::ParserError not a number'] * 60) + ['[100.0, 0.15]', '[100.0]'], out.lines(chomp: true))
  end

  def test_mimic_json_load_empty_stream
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      require 'stringio'
      require 'oj'
      Oj.mimic_JSON
      p JSON.load(StringIO.new(''))
      Oj.default_options = { :mode => :object }
      p JSON.load(StringIO.new(''))
      begin
        JSON.load(StringIO.new('   '))
      rescue JSON::ParserError => e
        puts e.class.name
      end
      begin
        JSON.load(StringIO.new(''), nil, :allow_blank => false)
      rescue JSON::ParserError => e
        puts e.class.name
      end
    RUBY
    assert_predicate(status, :success?, err)
    lines = out.lines(chomp: true)
    assert_equal('nil', lines[0])
    assert_equal('nil', lines[1])
    assert_equal('JSON::ParserError', lines[2])
    assert_equal('JSON::ParserError', lines[3])
  end

  def test_mimic_json_load_safe_raises_parser_error
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      require 'stringio'
      require 'oj'
      Oj.mimic_JSON
      Oj.default_options = { :safe => true }
      ['oops', '[01]', '1e', StringIO.new('oops')].each do |src|
        begin
          JSON.load(src)
        rescue JSON::ParserError => e
          puts [e.class.name, e.message.include?(" in '")].join(' ')
        end
      end
    RUBY
    assert_predicate(status, :success?, err)
    assert_equal(['JSON::ParserError false'] * 4, out.lines(chomp: true))
  end

  def test_mimic_json_load_read_failure_raises_parser_error
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      require 'tempfile'
      require 'oj'
      Oj.mimic_JSON

      Tempfile.create('oj') do |t|
        p File.open(t.path, 'r') { |f| JSON.load(f) }
        begin
          File.open(t.path, 'w') { |f| JSON.load(f) }
        rescue JSON::ParserError => e
          puts e.class.name
        end
      end

      empty_reader = Class.new { def read(*); nil; end }
      p JSON.load(empty_reader.new)

      eof_reader = Class.new { def readpartial(*); raise EOFError; end }
      p JSON.load(eof_reader.new)

      bad_reader = Class.new { def read(*); raise TypeError, 'boom'; end }
      begin
        JSON.load(bad_reader.new)
      rescue JSON::ParserError => e
        puts e.class.name
      end

      bad_partial_reader = Class.new { def readpartial(*); raise TypeError, 'boom'; end }
      begin
        JSON.load(bad_partial_reader.new)
      rescue JSON::ParserError => e
        puts e.class.name
      end
    RUBY
    assert_predicate(status, :success?, err)
    assert_equal(
      ['nil', 'JSON::ParserError', 'nil', 'nil', 'JSON::ParserError', 'JSON::ParserError'],
      out.lines(chomp: true)
    )
  end

  def test_sparse_bom_error_message_valid_utf8
    err = assert_raises(EncodingError) { Oj.compat_load(StringIO.new("\xEF\xBB\xBF{}")) }
    assert(err.message.valid_encoding?, "expected valid encoding, got #{err.message.inspect}")
    assert_match(/\[0xef\]/, err.message)

    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, stderr, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~'RUBY')
      require 'stringio'
      require 'oj'
      Oj.mimic_JSON
      begin
        JSON.load(StringIO.new("\xEF\xBB\xBF{}"))
      rescue JSON::ParserError => e
        puts e.class.name
        puts e.message.valid_encoding?
        puts e.message
      end
    RUBY
    assert_predicate(status, :success?, stderr)
    lines = out.lines(chomp: true)
    assert_equal('JSON::ParserError', lines[0])
    assert_equal('true', lines[1])
    assert_match(/\[0xef\]/, lines[2])
  end

  def test_compat_load_does_not_swallow_exceptions
    custom_error = Class.new(StandardError)
    parse_error_sub = Class.new(Oj::ParseError)
    interrupt_reader = Class.new do
      def read(*)
        raise Interrupt, 'interrupted'
      end
    end
    custom_reader = Class.new do
      define_method(:read) do |*|
        raise custom_error, 'reader boom'
      end
    end
    parse_sub_reader = Class.new do
      define_method(:read) do |*|
        raise parse_error_sub, 'sub parse boom'
      end
    end
    boom_hash = Class.new do
      define_method(:initialize) do |*|
        raise custom_error, 'hash boom'
      end
    end
    parse_sub_hash = Class.new do
      define_method(:initialize) do |*|
        raise parse_error_sub, 'sub hash boom'
      end
    end

    assert_raises(Interrupt) { Oj.compat_load(interrupt_reader.new) }
    assert_raises(Interrupt) { Oj.load(interrupt_reader.new, :mode => :compat) }
    assert_raises(custom_error) { Oj.compat_load(custom_reader.new) }
    assert_raises(parse_error_sub) { Oj.compat_load(parse_sub_reader.new) }
    assert_raises(custom_error) { Oj.compat_load('{}', :hash_class => boom_hash) }
    assert_raises(custom_error) { Oj.load('{}', :mode => :compat, :hash_class => boom_hash) }
    assert_raises(parse_error_sub) { Oj.compat_load('{}', :hash_class => parse_sub_hash) }
  end

  def test_load_block_early_exit
    reader_class = Class.new do
      def initialize(json)
        @io = StringIO.new(json)
      end

      def read(*args)
        @io.read(*args)
      end
    end

    ['[1] [2]', StringIO.new('[1] [2]'), reader_class.new('[1] [2]')].each do |src|
      assert_equal([1], Oj.load(src, :mode => :object) { |x| break x })
    end
    ['[1] [2]', StringIO.new('[1] [2]'), reader_class.new('[1] [2]')].each do |src|
      assert_equal([1], catch(:done) { Oj.load(src, :mode => :object) { |x| throw(:done, x) } })
    end
    ['[1] [2]', StringIO.new('[1] [2]'), reader_class.new('[1] [2]')].each do |src|
      val = -> { Oj.load(src, :mode => :object) { |x| return x } }.call
      assert_equal([1], val)
    end

    Tempfile.create('oj_break') do |t|
      t.write('[1] [2]')
      t.flush
      assert_equal([1], Oj.load_file(t.path, :mode => :object) { |x| break x })
      assert_equal([1], catch(:done) { Oj.load_file(t.path, :mode => :object) { |x| throw(:done, x) } })
    end

    handler = Class.new(Oj::ScHandler) do
      def array_start
        []
      end

      def array_append(a, v)
        a << v
      end

      def add_value(value)
        throw(:done, value)
      end
    end.new
    ['[1] [2]', StringIO.new('[1] [2]'), reader_class.new('[1] [2]')].each do |src|
      assert_equal([1], catch(:done) { Oj.sc_parse(handler, src) })
    end
  end

  def dump_and_load(obj, trace=false)
    json = Oj.dump(obj)
    puts json if trace
    loaded = Oj.compat_load(json, :create_additions => true)
    if obj.nil?
      assert_nil(loaded)
    else
      assert_equal(obj, loaded)
    end
    loaded
  end

  def dump_to_json_and_load(obj, trace=false)
    json = Oj.to_json(obj, :indent => '  ')
    puts json if trace
    loaded = Oj.compat_load(json, :create_additions => true)
    if obj.nil?
      assert_nil(loaded)
    else
      assert_equal(obj, loaded)
    end
    loaded
  end

end
