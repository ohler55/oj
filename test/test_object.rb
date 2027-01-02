#!/usr/bin/env ruby
# frozen_string_literal: true

$LOAD_PATH << __dir__

require 'helper'
require 'open3'
require 'tmpdir'

# Registered as an odd class by test_odd_mod_shorter_than_the_module_name. It
# has to be at the top level for its name to be short enough for a value that
# is a prefix of it to fit in a document.
module OddMod
  def self.direct(h)
    h
  end
end

class ObjectJuice < Minitest::Test
  class Jeez
    attr_accessor :x, :y, :_z

    def initialize(x, y)
      @x = x
      @y = y
      @_z = x.to_s
    end

    def eql?(o)
      self.class == o.class && @x == o.x && @y == o.y
    end
    alias == eql?

    def to_json(*_a)
      %{{"json_class":"#{self.class}","x":#{@x},"y":#{@y}}}
    end

    def self.json_create(h)
      new(h['x'], h['y'])
    end
  end # Jeez

  class Jam
    attr_accessor :x, :y

    def initialize(x, y)
      @x = x
      @y = y
    end

    def eql?(o)
      self.class == o.class && @x == o.x && @y == o.y
    end
    alias == eql?

  end # Jam

  class Jazz < Jam

    def to_hash
      { 'json_class' => self.class.to_s, 'x' => @x, 'y' => @y }
    end

    def self.json_create(h)
      new(h['x'], h['y'])
    end
  end # Jazz

  class Orange < Jam

    def as_json
      { :json_class => self.class,
        :x => @x,
        :y => @y }
    end

    def self.json_create(h)
      new(h['x'], h['y'])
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

          def to_hash
            {'json_class' => self.class.name.to_s}
          end

          def to_json(*_a)
            %{{"json_class":"#{self.class.name}"}}
          end

          def self.json_create(_h)
            new()
          end
        end # Deep
      end # Three
    end # Two

    class Stuck2 < Struct.new(:a, :b)
    end
  end # One

  class Stuck < Struct.new(:a, :b)
  end

  class RangeSub < Range
  end

  class RangeFromZero < Range
    def initialize(last)
      super(0, last)
    end
  end

  class Nest
    def initialize(v)
      @v = v
    end
  end

  class NestStruct < Struct.new(:v)
  end

  DataSub = Data.define(:a, :b) if defined?(Data) && Data.respond_to?(:define)

  class Strung < String

    def initialize(str, safe)
      super(str)
      @safe = safe
    end

    def safe?
      @safe
    end

    def self.create(str, safe)
      new(str, safe)
    end

    def eql?(o)
      super && self.class == o.class && @safe == o.safe?
    end
    alias == eql?

    def inspect
      super + '(' + @safe + ')'
    end
  end

  class AutoStrung < String
    attr_accessor :safe

    def initialize(str, safe)
      super(str)
      @safe = safe
    end

    def eql?(o)
      self.class == o.class && super(o) && @safe == o.safe
    end
    alias == eql?
  end

  # A String subclass with nothing else on it, for the dump of its self.
  class MyStr < String
  end

  class AutoArray < Array
    attr_accessor :safe

    def initialize(a, safe)
      super(a)
      @safe = safe
    end

    def eql?(o)
      self.class == o.class && super(o) && @safe == o.safe
    end
    alias == eql?
  end

  class AutoHash < Hash
    attr_accessor :safe

    def initialize(h, safe)
      super(h)
      @safe = safe
    end

    def eql?(o)
      self.class == o.class && super(o) && @safe == o.safe
    end
    alias == eql?
  end

  class Raw
    attr_accessor :json

    def initialize(j)
      @json = j
    end

    def to_json(*_a)
      @json
    end

    def self.create(h)
      h
    end
  end # Raw

  class RawOddName
    def initialize(j)
      @json = j
    end

    define_method(:'to"json') { @json }

    def self.create(h)
      h
    end
  end # RawOddName

  module Ichi
    module Ni
      def self.direct(h)
        h
      end

      module San
        class Shi

          attr_accessor :hash

          def initialize(h)
            @hash = h
          end

          def dump
            @hash
          end

        end # Shi
      end # San
    end # Ni
  end # Ichi

  class Oddball

    attr_reader :h

    def initialize(h)
      @h = h
    end

    def self.create(h)
      new(h)
    end

    def ==(other)
      other.is_a?(Oddball) && other.h == @h
    end

  end # Oddball

  class OddCompact

    def compacted
      verify_gc_compaction
      1
    end

    define_method('c' * 298) do
      verify_gc_compaction
      2
    end

  end # OddCompact

  class OddPath

    attr_reader :x

    def initialize(x)
      @x = x
    end

  end # OddPath

  class OddFailedReg

    attr_reader :a

    def initialize(a)
      @a = a
    end

  end # OddFailedReg

  def setup
    @default_options = Oj.default_options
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
    dump_and_load(1/0.0, false)
    # NaN does not always == NaN
    json = Oj.dump(0/0.0, :mode => :object)
    assert_equal('3.3e14159265358979323846', json)
    loaded = Oj.load(json)
    assert_predicate(loaded, :nan?)
  end

  def test_string
    dump_and_load('', false)
    dump_and_load('abc', false)
    dump_and_load("abc\ndef", false)
    dump_and_load("a\u0041", false)
  end

  # The bytes of a String that was not UTF-8 used to be dumped as they were,
  # so a UTF-16LE string came out as its raw bytes instead of the text it
  # encodes. It is converted to UTF-8 now, as the other modes already did.
  def test_non_utf8_string
    s = 'あ'.encode('UTF-16LE')
    assert_equal(%{"あ"}, Oj.dump(s))
    assert_equal(%{"あ"}, Oj.dump(s, :mode => :custom))
    assert_equal('あ', Oj.load(Oj.dump(s)))
    h = {s => 1}
    assert_equal(%{{"あ":1}}, Oj.dump(h))
    assert_equal({'あ' => 1}, Oj.load(Oj.dump(h)))
    # The ':' the value is escaped for is the one the converted text starts
    # with, not the first byte: UTF-16BE starts with a NUL byte, UTF-16LE with
    # a ':' byte.
    s = ':abc'.encode('UTF-16BE')
    assert_equal(%{"\\u003aabc"}, Oj.dump(s, :mode => :object))
    assert_equal(':abc', Oj.load(Oj.dump(s, :mode => :object), :mode => :object))
  end

  # The self of a String subclass is written through dump_str_class() now, so
  # it is converted like a plain String and escaped for a leading ':'.
  def test_non_utf8_string_subclass
    s = MyStr.new('あ'.encode('UTF-16LE'))
    json = Oj.dump(s, :mode => :object)
    assert_equal(%{{"^o":"ObjectJuice::MyStr","self":"あ"}}, json)
    loaded = Oj.load(json, :mode => :object)
    assert_equal(MyStr, loaded.class)
    assert_equal('あ', loaded)
    json = Oj.dump({s => 1}, :mode => :object)
    assert_equal(%{{"あ":1}}, json)
    assert_equal({'あ' => 1}, Oj.load(json, :mode => :object))
    # An unescaped ':' in self used to make load raise TypeError.
    s = MyStr.new(':abc')
    json = Oj.dump(s, :mode => :object)
    assert_equal(%{{"^o":"ObjectJuice::MyStr","self":"\\u003aabc"}}, json)
    loaded = Oj.load(json, :mode => :object)
    assert_equal(MyStr, loaded.class)
    assert_equal(':abc', loaded)
  end

  def test_symbol
    dump_and_load(:abc, false)
    dump_and_load(':abc', false)
    dump_and_load(:":xyz", false)
  end

  def test_non_utf8_symbol
    %w[UTF-16LE UTF-16BE UTF-32LE EUC-JP Shift_JIS].each do |enc|
      sym = 'あ'.encode(enc).to_sym
      json = Oj.dump(sym, :mode => :object)
      assert_equal(%{":あ"}, json, enc)
      assert_equal(:'あ', Oj.load(json, :mode => :object), enc)
      h = {sym => 1}
      json = Oj.dump(h, :mode => :object)
      assert_equal(%{{":あ":1}}, json, enc)
      assert_equal({:'あ' => 1}, Oj.load(json, :mode => :object), enc)
    end
    sym = 'é'.encode('ISO-8859-1').to_sym
    assert_equal(%{":é"}, Oj.dump(sym, :mode => :object))
    assert_equal(:'é', Oj.load(Oj.dump(sym, :mode => :object), :mode => :object))

    %w[UTF-16LE UTF-16BE].each do |enc|
      [':abc', '^o', '^r1', '^i1', '^#1', 'ascii'].each do |text|
        sym = text.encode(enc).to_sym
        expected = text.to_sym
        json = Oj.dump(sym, :mode => :object)
        assert_equal(%{":#{text}"}, json, "#{enc} #{text}")
        assert_equal(expected, Oj.load(json, :mode => :object), "#{enc} #{text}")
        hjson = Oj.dump({sym => 1}, :mode => :object)
        assert_equal(expected, Oj.load(hjson, :mode => :object).keys.first, "#{enc} #{text} key")
      end
    end

    # Binary (ASCII-8BIT) symbols are left untouched, matching Strings.
    raw = "\xFF\xFE".b
    assert_equal(%{":\xFF\xFE"}.b, Oj.dump(raw.to_sym, :mode => :object).b)

    # Struct member names are Symbols and must also be transcoded and escaped.
    # TruffleRuby's Struct.new raises Encoding::CompatibilityError for non-UTF-8
    # (e.g. UTF-16LE) symbol members before Oj runs.
    %w[UTF-16LE EUC-JP].each do |enc|
      cls = begin
        Struct.new('あ'.encode(enc).to_sym)
      rescue Encoding::CompatibilityError
        raise unless 'truffleruby' == RUBY_ENGINE

        next
      end
      json = Oj.dump(cls.new(1), :mode => :object)
      assert_equal(%{{"^u":[["あ"],1]}}, json, enc)
      assert_equal([:'あ'], Oj.load(json, :mode => :object).members, enc)
    end
    cls = Struct.new(:'a"b')
    assert_equal(%{{"^u":[["a\\"b"],1]}}, Oj.dump(cls.new(1), :mode => :object))
  end

  # The object mode loader reads a leading ':' or '^' in a member name as a tag,
  # so anonymous Struct member names have to be escaped like other strings.
  def test_anonymous_struct_member_name_with_tag_character
    %w[UTF-8 UTF-16LE].each do |enc|
      cls = begin
        Struct.new(':foo'.encode(enc).to_sym)
      rescue Encoding::CompatibilityError
        raise unless 'truffleruby' == RUBY_ENGINE

        next
      end
      json = Oj.dump(cls.new(1), :mode => :object)
      assert_equal([:':foo'], Oj.load(json, :mode => :object).members, enc)
    end
    cls = Struct.new(:'^i1', :'^r1')
    json = Oj.dump(cls.new(1, 2), :mode => :object, :circular => true)
    assert_equal([:'^i1', :'^r1'], Oj.load(json, :mode => :object, :circular => true).members)
  end

  # The value of a ^m tag is a colon followed by the symbol name. An empty one
  # left nothing to strip the colon from and rb_intern3() was handed len - 1.
  def test_empty_symbol_tag
    assert_equal(:abc, Oj.load('{"^m":":abc"}', :mode => :object))
    assert_equal({'^m' => ''}, Oj.load('{"^m":""}', :mode => :object))
  end

  # Val.klen was a uint16_t, so a key of 65,536 bytes wrapped to zero. The key
  # came back empty and calc_hash_key() handed rb_intern3() a length of -1.
  def test_long_key
    name = 'A' * 65_536
    assert_equal({name.to_sym => 1}, Oj.load(%({":#{name}":1}), :mode => :object))
    assert_equal({name => 1}, Oj.load(%({"#{name}":1}), :mode => :object))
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

  # The message of an Exception element can change the array that is being
  # dumped. The dump has to follow the array as it is now and still write valid
  # JSON.
  def test_array_changed_during_dump
    a      = nil
    change = nil
    obj    = StandardError.new
    obj.define_singleton_method(:message) do
      change.call
      'x'
    end
    one = { '^o' => 'StandardError', '~mesg' => 'x', '~bt' => nil }
    [2, 2000].each do |n|
      tail = Array.new(n) { |i| "s#{i}" }
      [
        [-> { a.clear }, [one]],
        [-> { a.pop(n - 1) }, [one, 's0']],
        [-> { a.push(true) if a.size == n + 1 }, [one, *tail, true]],
      ].each do |c, expect|
        [0, 2].each do |indent|
          a      = [obj, *tail]
          change = c
          json   = Oj.dump(a, mode: :object, indent: indent)
          assert_equal(expect, Oj.load(json, mode: :strict), "#{n} elements, indent #{indent}")
        end
      end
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
    json = %{{"a\nb":true,"c\td":false}}
    obj = Oj.object_load(json)
    assert_equal({"a\nb" => true, "c\td" => false}, obj)
  end

  # Hash keys that look like the ^ keys object mode writes for classes, times,
  # structs and non-String keys must come back as keys.
  def test_hash_keys_starting_with_caret
    hashes = [
      {'^o' => 'Gem::Version', 'version' => '1.0'},
      {'^u' => ['Process::Tms', 1, 2, 3, 4]},
      {'a' => 1, '^#1' => [2, 3]},
      {'^#1' => [3, 4], 7 => 'v'},
      {'a' => {'^o' => 'Gem::Version', 'version' => '1.0'}},
      {'^i1' => 1, '^r1' => 2},
      {Class.new(String).new('^o') => 'Gem::Version'},
    ]
    ('!'..'~').each do |c|
      ['File', 1.5, [1, 2]].each { |v| hashes << {"^#{c}" => v, 'k' => 1} }
    end
    symbolize = ->(o) { o.is_a?(Hash) ? o.to_h { |k, v| [k.is_a?(String) ? k.to_sym : k, symbolize.(v)] } : o }
    hashes.each do |h|
      [false, true].each do |circular|
        opts = {:mode => :object, :circular => circular}
        json = Oj.dump(h, opts)
        assert_equal(h, Oj.load(json, opts), json)
        assert_equal(h, Oj.load(StringIO.new(json), opts), json)
        assert_equal(symbolize.(h), Oj.load(json, opts.merge(:symbol_keys => true)), json)
      end
      json = Oj.dump(h, :mode => :object, :indent => 2)
      assert_equal(h, Oj.load(json, :mode => :object), json)
    end
    # The ^ key is the first one written when the entry before it is omitted.
    json = Oj.dump({'x' => nil, '^o' => 'Gem::Version'}, :mode => :object, :omit_nil => true)
    assert_equal({'^o' => 'Gem::Version'}, Oj.load(json, :mode => :object), json)
    # Only the String keys oj writes in pairs for a leading ^ are symbolized.
    json = Oj.dump({BigDecimal('1') => 2}, :mode => :object, :bigdecimal_as_decimal => false)
    assert_equal({'0.1e1' => 2}, Oj.load(json, :mode => :object, :symbol_keys => true), json)
    # The NUL bytes omit_null_byte drops must not turn a key into one of oj's.
    [{"^\0o" => 'Gem::Version'}, {'a' => 1, "^\0#1" => [3, 4]}].each do |h|
      json = Oj.dump(h, :mode => :object, :omit_null_byte => true)
      assert_equal(h.transform_keys { |k| k.delete("\0") }, Oj.load(json, :mode => :object), json)
    end
    # Keys that load does not take for one of oj's are written as they are, and a
    # pair name never repeats a key that is written as is.
    json = Oj.dump({'^x' => 1, '^ss' => 'str', '^s' => 'str', '^#1' => 2}, :mode => :object)
    assert_equal('{"^x":1,"^ss":"str","\\u005e#1":["^s","str"],"\\u005e#2":["^#1",2]}', json)
    # The keys of pairs that older versions wrote are not symbolized.
    h = Oj.load('{"^#1":["^o",1],":^o":2}', :mode => :object, :symbol_keys => true)
    assert_equal({'^o' => 1, :'^o' => 2}, h)
  end

  # A key in another encoding was checked for a leading ^ before it was
  # converted, so a UTF-16LE "^o" did not look like one and was written as a
  # plain key. The conversion then wrote "^o" and load took it for one of its
  # own, building a Gem::Version from the value.
  def test_encoded_hash_keys_starting_with_caret
    %w[UTF-16LE UTF-16BE UTF-32LE].each do |enc|
      h = {'^o'.encode(enc) => 'Gem::Version', '^#1'.encode(enc) => [2, 3]}
      json = Oj.dump(h, :mode => :object)
      assert_equal({'^o' => 'Gem::Version', '^#1' => [2, 3]},
                   Oj.load(json, :mode => :object), json)
    end
    h = {'^c'.encode('UTF-16LE') => 'File'}
    json = Oj.dump(h, :mode => :object)
    assert_equal({'^c' => 'File'}, Oj.load(json, :mode => :object), json)
    h = {'a' => 1, '^#1'.encode('UTF-16LE') => [2, 3]}
    json = Oj.dump(h, :mode => :object)
    assert_equal({'a' => 1, '^#1' => [2, 3]}, Oj.load(json, :mode => :object), json)
  end

  # A path segment that resolved to something other than a class or module was
  # passed to rb_const_defined_at() as the scope for the next segment, which
  # reads whatever it is given as an RClass.
  def test_non_module_in_class_path
    [true, false].each do |cache|
      opts = {:mode => :object, :class_cache => cache}
      assert_equal({}, Oj.load('{"^o":"Float::DIG::X"}', opts))

      err = assert_raises(ArgumentError) { Oj.load('{"^o":"Float::DIG"}', opts) }
      assert_match(/is not defined/, err.message)

      assert_equal(Oj, Oj.load('{"^c":"Oj"}', opts))
    end
  end

  # A name with an escape is copied to a buffer. The byte after it there can be
  # left over from an earlier string, and a colon was read as part of the name.
  def test_class_path_ends_with_a_colon
    [true, false].each do |cache|
      left = "LeftOver#{cache}"
      name = 'bject::' + 'Object::' * 20 + 'Object:'
      json = %|["\\n#{'x' * name.size}:#{left}::", {"^o":"\\u004f#{name}"}]|
      Oj.load(json, :mode => :object, :auto_define => true, :class_cache => cache)
      refute(Object.const_defined?(left))
    end
  end

  def test_bignum_object
    dump_and_load(7 ** 55, false)
  end

  # BigDecimal
  def test_bigdecimal_object
    dump_and_load(BigDecimal('3.14159265358979323846'), false)
  end

  def test_bigdecimal_load
    orig = BigDecimal('80.51')
    json = Oj.dump(orig, :mode => :object, :bigdecimal_as_decimal => true)
    bg = Oj.load(json, :mode => :object, :bigdecimal_load => true)
    assert_equal(BigDecimal, bg.class)
    assert_equal(orig, bg)
    # Infinity is the same for Float and BigDecimal
    json = Oj.dump(BigDecimal('Infinity'), :mode => :object)
    assert_equal('Infinity', json)
    json = Oj.dump(BigDecimal('-Infinity'), :mode => :object)
    assert_equal('-Infinity', json)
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
    obj = Oj.object_load(input)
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
    obj = Oj.object_load(f)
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
    obj = Oj.object_load(json, :symbol_keys => true)
    assert_equal({ :x => true, :y => 58, :z => [1, 2, 3]}, obj)
  end

  def test_class_object
    dump_and_load(ObjectJuice, false)
  end

  def test_module_object
    dump_and_load(One, false)
  end

  def test_non_str_hash_object
    json = Oj.dump({ 1 => true, :sim => nil }, :mode => :object)
    h = Oj.load(json, :mode => :strict)
    assert_equal({'^#1' => [1, true], ':sim' => nil}, h)
    h = Oj.load(json, :mode => :object)
    assert_equal({ 1 => true, :sim => nil }, h)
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
    obj = Oj.object_load(json)
    assert_equal({ 'x' => true, 'y' => 58, 'z' => [1, 2, 3]}, obj)
  end

  def test_comment_c
    json = %{{
  "x"/*one*/:/*two*/true,
  "y":58,
  "z": [1,2,3]}
}
    obj = Oj.object_load(json)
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
    obj = Oj.object_load(json)
    assert_equal({ 'x' => true, 'y' => 58, 'z' => [1, 2, 3]}, obj)
  end

  def test_json_module_object
    obj = One::Two::Three::Deep.new()
    dump_and_load(obj, false)
  end

  def test_xml_time
    t = Time.new(2015, 1, 5, 21, 37, 7.123456789, -8 * 3600)
    # The fractional seconds are not always recreated exactly which causes a
    # mismatch so instead the seconds, nsecs, and gmt_offset are checked
    # separately along with utc.
    json = Oj.dump(t, :mode => :object, :time_format => :xmlschema)
    # puts "*** json for test_xml_time '#{json}'"
    loaded = Oj.object_load(json)
    assert_equal(t.tv_sec, loaded.tv_sec)
    if t.respond_to?(:tv_nsec)
      assert_equal(t.tv_nsec, loaded.tv_nsec)
    else
      assert_equal(t.tv_usec, loaded.tv_usec)
    end
    assert_equal(t.utc?, loaded.utc?)
    assert_equal(t.utc_offset, loaded.utc_offset)
  end

  def test_xml_time_utc
    t = Time.utc(2015, 1, 5, 21, 37, 7.123456789)
    # The fractional seconds are not always recreated exactly which causes a
    # mismatch so instead the seconds, nsecs, and gmt_offset are checked
    # separately along with utc.
    json = Oj.dump(t, :mode => :object, :time_format => :xmlschema)
    loaded = Oj.object_load(json)
    assert_equal(t.tv_sec, loaded.tv_sec)
    if t.respond_to?(:tv_nsec)
      assert_equal(t.tv_nsec, loaded.tv_nsec)
    else
      assert_equal(t.tv_usec, loaded.tv_usec)
    end
    assert_equal(t.utc?, loaded.utc?)
    assert_equal(t.utc_offset, loaded.utc_offset)
  end

  def test_ruby_time
    t = Time.new(2015, 1, 5, 21, 37, 7.123456789, -8 * 3600)
    # The fractional seconds are not always recreated exactly which causes a
    # mismatch so instead the seconds, nsecs, and gmt_offset are checked
    # separately along with utc.
    json = Oj.dump(t, :mode => :object, :time_format => :ruby)
    # puts "*** json for test_ruby_time '#{json}'"
    loaded = Oj.object_load(json)
    assert_equal(t.tv_sec, loaded.tv_sec)
    if t.respond_to?(:tv_nsec)
      assert_equal(t.tv_nsec, loaded.tv_nsec)
    else
      assert_equal(t.tv_usec, loaded.tv_usec)
    end
    assert_equal(t.utc?, loaded.utc?)
    assert_equal(t.utc_offset, loaded.utc_offset)
  end

  def test_ruby_time_12345
    t = Time.new(2015, 1, 5, 21, 37, 7.123456789, 12_345/60*60)
    # The fractional seconds are not always recreated exactly which causes a
    # mismatch so instead the seconds, nsecs, and gmt_offset are checked
    # separately along with utc.
    json = Oj.dump(t, :mode => :object, :time_format => :ruby)
    # puts "*** json for test_ruby_time '#{json}'"
    loaded = Oj.object_load(json)
    # puts "*** loaded: #{loaded}"
    assert_equal(t.tv_sec, loaded.tv_sec)
    if t.respond_to?(:tv_nsec)
      assert_equal(t.tv_nsec, loaded.tv_nsec)
    else
      assert_equal(t.tv_usec, loaded.tv_usec)
    end
    assert_equal(t.utc?, loaded.utc?)
    assert_equal(t.utc_offset, loaded.utc_offset)
  end

  def test_ruby_time_utc
    t = Time.utc(2015, 1, 5, 21, 37, 7.123456789)
    # The fractional seconds are not always recreated exactly which causes a
    # mismatch so instead the seconds, nsecs, and gmt_offset are checked
    # separately along with utc.
    json = Oj.dump(t, :mode => :object, :time_format => :ruby)
    # puts json
    loaded = Oj.object_load(json)
    assert_equal(t.tv_sec, loaded.tv_sec)
    if t.respond_to?(:tv_nsec)
      assert_equal(t.tv_nsec, loaded.tv_nsec)
    else
      assert_equal(t.tv_usec, loaded.tv_usec)
    end
    assert_equal(t.utc?, loaded.utc?)
    assert_equal(t.utc_offset, loaded.utc_offset)
  end

  def test_time_early
    t = Time.new(1954, 1, 5, 21, 37, 7.123456789, -8 * 3600)
    # The fractional seconds are not always recreated exactly which causes a
    # mismatch so instead the seconds, nsecs, and gmt_offset are checked
    # separately along with utc.
    json = Oj.dump(t, :mode => :object, :time_format => :unix_zone)
    # puts json
    loaded = Oj.object_load(json)
    assert_equal(t.tv_sec, loaded.tv_sec)
    if t.respond_to?(:tv_nsec)
      assert_equal(t.tv_nsec, loaded.tv_nsec)
    else
      assert_equal(t.tv_usec, loaded.tv_usec)
    end
    assert_equal(t.utc?, loaded.utc?)
    assert_equal(t.utc_offset, loaded.utc_offset)
  end

  # The seconds of a Time are taken from the digits read for the number, so
  # the last digit must be kept when the value still fits in an int64_t.
  def test_time_max_seconds
    skip 'TruffleRuby does not support a Time this large' if 'truffleruby' == RUBY_ENGINE

    [(2**63) - 1, -(2**63) + 1].each do |sec|
      assert_equal(sec, Oj.load(%|{"^t":#{sec}.000000000}|, mode: :object).to_i)
    end
  end

  def test_time_unix_zone
    t = Time.new(2015, 1, 5, 21, 37, 7.123456789, -8 * 3600)
    # The fractional seconds are not always recreated exactly which causes a
    # mismatch so instead the seconds, nsecs, and gmt_offset are checked
    # separately along with utc.
    json = Oj.dump(t, :mode => :object, :time_format => :unix_zone)
    # puts json
    loaded = Oj.object_load(json)
    assert_equal(t.tv_sec, loaded.tv_sec)
    if t.respond_to?(:tv_nsec)
      assert_equal(t.tv_nsec, loaded.tv_nsec)
    else
      assert_equal(t.tv_usec, loaded.tv_usec)
    end
    assert_equal(t.utc?, loaded.utc?)
    assert_equal(t.utc_offset, loaded.utc_offset)
  end

  def test_time_unix_zone_12345
    t = Time.new(2015, 1, 5, 21, 37, 7.123456789, 12_345)
    # The fractional seconds are not always recreated exactly which causes a
    # mismatch so instead the seconds, nsecs, and gmt_offset are checked
    # separately along with utc.
    json = Oj.dump(t, :mode => :object, :time_format => :unix_zone)
    # puts json
    loaded = Oj.object_load(json)
    assert_equal(t.tv_sec, loaded.tv_sec)
    if t.respond_to?(:tv_nsec)
      assert_equal(t.tv_nsec, loaded.tv_nsec)
    else
      assert_equal(t.tv_usec, loaded.tv_usec)
    end
    assert_equal(t.utc?, loaded.utc?)
    assert_equal(t.utc_offset, loaded.utc_offset)
  end

  def test_time_unix_zone_utc
    t = Time.utc(2015, 1, 5, 21, 37, 7.123456789)
    # The fractional seconds are not always recreated exactly which causes a
    # mismatch so instead the seconds, nsecs, and gmt_offset are checked
    # separately along with utc.
    json = Oj.dump(t, :mode => :object, :time_format => :unix_zone)
    # puts json
    loaded = Oj.object_load(json)
    assert_equal(t.tv_sec, loaded.tv_sec)
    if t.respond_to?(:tv_nsec)
      assert_equal(t.tv_nsec, loaded.tv_nsec)
    else
      assert_equal(t.tv_usec, loaded.tv_usec)
    end
    assert_equal(t.utc?, loaded.utc?)
    assert_equal(t.utc_offset, loaded.utc_offset)
  end

  def test_json_object
    obj = Jeez.new(true, 58)
    dump_and_load(obj, false)
  end

  def test_json_object_create_deep
    obj = One::Two::Three::Deep.new()
    dump_and_load(obj, false)
  end

  def test_json_object_bad
    json = %{{"^o":"Junk","x":true}}
    begin
      Oj.object_load(json)
    rescue Exception => e
      assert_equal('ArgumentError', e.class().name)
      return
    end
    assert(false, '*** expected an exception')
  end

  def test_json_object_not_hat_hash
    json = %{{"^#x":[1,2]}}
    h = Oj.object_load(json)
    assert_equal({1 => 2}, h)

    json = %{{"~#x":[1,2]}}
    h = Oj.object_load(json)
    assert_equal({'~#x' => [1, 2]}, h)
  end

  def test_json_struct
    obj = Stuck.new(false, 7)
    dump_and_load(obj, false)
  end

  def test_json_struct2
    obj = One::Stuck2.new(false, 7)
    dump_and_load(obj, false)
  end

  # An anonymous ^u (Struct) directive with a large member-name list used to
  # overflow a fixed 1024-entry stack buffer (VALUE args[1024]).
  def test_json_anonymous_struct_many_members
    names = (0...3000).map { |i| "\"m#{i}\"" }.join(',')
    obj   = Oj.load(%({"^u":[[#{names}],1]}), :mode => :object)
    assert_kind_of(Struct, obj)
  end

  # A ^u (Struct) directive naming a class that is not defined used to abort the
  # process with "[BUG] undef leaked to the Ruby space" because the unresolved
  # (Qundef) class was passed to rb_obj_alloc. It must raise cleanly instead.
  def test_json_struct_undefined_class
    assert_raises(ArgumentError) do
      Oj.load(%({"^u":["NoSuchStructClass99",1,2]}), :mode => :object)
    end
    assert_raises(ArgumentError) do
      Oj.load(%({"^u":["NoSuchStructClass99",1,2]}), :mode => :object, :auto_define => true)
    end
  end

  def test_json_struct_non_struct_class
    ['"Hash",1', '"Object",1', '"String"', '"Array",1'].each do |args|
      err = assert_raises(ArgumentError) do
        Oj.load(%({"^u":[#{args}]}), :mode => :object)
      end
      assert_match(/is not a Struct/, err.message)
    end
  end

  def test_json_struct_non_string_name
    ['1,2', 'null,1', '":Foo",1'].each do |args|
      err = assert_raises(ArgumentError) do
        Oj.load(%({"^u":[#{args}]}), :mode => :object)
      end
      assert_match(/Invalid struct data/, err.message)
    end
  end

  def test_json_struct_range_subclass
    skip 'TruffleRuby does not dump a Range subclass as a Struct' if 'truffleruby' == RUBY_ENGINE
    [false, true].each do |exclude_end|
      range = RangeSub.new(1, 7, exclude_end)
      obj   = Oj.load(Oj.dump(range, :mode => :object), :mode => :object)
      assert_instance_of(RangeSub, obj)
      assert_equal(range, obj)
    end
    range = RangeFromZero.new(7)
    obj   = Oj.load(Oj.dump(range, :mode => :object), :mode => :object)
    assert_instance_of(RangeFromZero, obj)
    assert_equal(range, obj)

    obj = Oj.load(Oj.dump(Class.new(Range).new(1, 7, true), :mode => :object), :mode => :object)
    assert_equal([1, 7, true], obj.to_a)
  end

  def test_json_struct_data
    skip 'Data.define requires Ruby 3.2' unless defined?(DataSub)
    skip 'TruffleRuby does not dump Data as a Struct' if 'truffleruby' == RUBY_ENGINE
    data = DataSub.new(a: 1, b: 2)
    obj  = Oj.load(Oj.dump(data, :mode => :object), :mode => :object)
    assert_equal(data, obj)
  end

  # dump_obj_attrs() wrote the closing indent, and the exception branch wrote
  # its own with a size that was never assigned, without assuring the buffer
  # first. A nested graph with a large :indent then ran past the end of it.
  def test_deep_graph_with_indent
    obj = 1
    30.times { obj = Jam.new(obj, 2) }
    assert_equal(obj, Oj.load(Oj.dump(obj, :mode => :object, :indent => 16), :mode => :object))
  end

  def test_deep_graph_with_exception_and_indent
    obj = RuntimeError.new('boom')
    40.times { obj = Jam.new(obj, 2) }
    loaded = Oj.load(Oj.dump(obj, :mode => :object, :indent => 16), :mode => :object)
    40.times { loaded = loaded.x }

    assert_equal('boom', loaded.message)
  end

  # The uncached resolver formatted the raw name pointer with %s. An escaped
  # class name is decoded into read_escaped_str's stack buffer and is not NUL
  # terminated, so the message ran past it into uninitialized stack memory.
  def test_class_name_error_stops_at_the_name
    esc  = 92.chr + 'u0043' # an escaped C, to force the decode onto the stack
    json = '{"^o":"NoSu' + esc + 'hClass"}'

    [false, true].each do |cache|
      err = assert_raises(ArgumentError) do
        Oj.load(json, :mode => :object, :class_cache => cache)
      end
      assert_match(/\Aclass 'NoSuChClass' is not defined/, err.message)
    end
  end

  class CachedNameProbe
    attr_accessor :x
  end

  # Leading Object:: or BasicObject:: reach the same class under other names.
  # Only the name of the class itself goes into the class cache. The other
  # names are loaded first here so they are resolved, not found in the cache.
  def test_class_reached_by_other_names
    [false, true].each do |cache|
      opts = {:mode => :object, :class_cache => cache}
      ['Object::Object::', 'Object::', ''].each do |prefix|
        obj = Oj.load(%|{"^o":"#{prefix}#{CachedNameProbe}","x":1}|, opts)
        assert_instance_of(CachedNameProbe, obj)
        assert_equal(1, obj.x)
      end
      ['BasicObject::BasicObject::BasicObject', 'BasicObject'].each do |name|
        assert_equal(BasicObject, Oj.load(%|{"^c":"#{name}"}|, opts))
      end
      err = assert_raises(ArgumentError) { Oj.load('{"^o":"Object::NoSuchClass"}', opts) }
      assert_match(/\Aclass 'Object::NoSuchClass' is not defined/, err.message)
    end
  end

  def test_class_cache_unresolved_class
    json = '{"^o":"ObjectJuice::DefinedLater","x":1}'

    2.times do
      assert_raises(ArgumentError) { Oj.load(json, mode: :object, class_cache: true) }
    end
    ObjectJuice.const_set(:DefinedLater, Class.new)
    assert_equal(ObjectJuice::DefinedLater, Oj.load(json, mode: :object, class_cache: true).class)
  ensure
    ObjectJuice.send(:remove_const, :DefinedLater) if ObjectJuice.const_defined?(:DefinedLater, false)
  end

  # A Symbol used to be made from each name in a class path before the name was
  # looked up. Such a Symbol is never freed, so every class name in a document
  # that was not defined took up memory for good.
  def test_undefined_class_makes_no_symbols
    skip 'TruffleRuby makes a Symbol to look up a class name' if 'truffleruby' == RUBY_ENGINE

    [false, true].each do |cache|
      opts = {:mode => :object, :class_cache => cache}
      before = Symbol.all_symbols.size
      1000.times do |i|
        name = "NoSuch#{cache ? 'Cached' : 'Class'}#{i}"
        [
          %({"^o":"#{name}","x":1}),
          %({"^o":"ObjectJuice::#{name}","x":1}),
          %({"^o":"#{name}::Jam","x":1}),
          %({"x":{"^c":"#{name}C"}}),
          %({"^u":["#{name}U",1,2]}),
        ].each do |json|
          Oj.load(json, opts)
        rescue ArgumentError
          # raised for most of them as the class is not defined
        end
      end
      assert_operator(Symbol.all_symbols.size - before, :<, 100)
      assert_instance_of(Jam, Oj.load('{"^o":"ObjectJuice::Jam","x":1,"y":2}', opts))
      assert_instance_of(One::Two::Three::Deep, Oj.load('{"^o":"ObjectJuice::One::Two::Three::Deep"}', opts))
      assert_equal(One::Two::Three::Deep, Oj.load('{"x":{"^c":"ObjectJuice::One::Two::Three::Deep"}}', opts)['x'])
      assert_equal(Stuck.new(1, 2), Oj.load('{"^u":["ObjectJuice::Stuck",1,2]}', opts))
    end
  end

  # The names are built at run time so that no Symbol exists for them until the
  # class is defined.
  def test_undefined_class_defined_later
    [false, true].each do |cache|
      opts = {:mode => :object, :class_cache => cache}
      name = %w[Defined After A Miss].join + (cache ? 'Cached' : '')
      json = %({"^o":"ObjectJuice::#{name}","x":1})
      assert_raises(ArgumentError) { Oj.load(json, opts) }
      ObjectJuice.const_set(name, Class.new)
      assert_equal("ObjectJuice::#{name}", Oj.load(json, opts).class.name)

      name = "ObjectJuice::Auto#{name}::Leaf#{name}"
      opts[:auto_define] = true
      assert_equal(name, Oj.load(%({"^o":"#{name}","x":1}), opts).class.name)
    end
  end

  # The lookup is made with the name as UTF-8. It used to be made as US-ASCII,
  # which raised an EncodingError for any name that was not all ASCII.
  def test_non_ascii_class_name
    ObjectJuice.const_set('Ünï', Class.new) unless ObjectJuice.const_defined?('Ünï', false)
    [false, true].each do |cache|
      opts = {:mode => :object, :class_cache => cache}
      assert_equal('ObjectJuice::Ünï', Oj.load('{"^o":"ObjectJuice::Ünï"}', opts).class.name)
      assert_raises(ArgumentError) { Oj.load('{"^o":"ObjectJuice::Ünknown"}', opts) }

      name = "ObjectJuice::Äuto#{cache ? 'Cached' : ''}"
      json = %({"^o":"#{name}"})
      assert_equal(name, Oj.load(json, opts.merge(:auto_define => true)).class.name)
      assert_equal(name, Oj.load(json, opts).class.name)
    end
  end

  # An exception raised while a class name was being resolved left the class
  # cache mutex locked, so the next class lookup waited on it indefinitely.
  # Here the raise comes from an autoload. The check runs in a child process
  # so a lookup stuck on the mutex cannot stall the rest of the suite.
  def test_class_resolve_raise_releases_class_cache
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'raiser.rb')
      File.write(path, "raise 'raised while resolving'\n")
      script = <<~RUBY
        require 'oj'
        class Jam; def initialize(x); @x = x; end; end
        autoload :Raiser, #{path.inspect}
        2.times do
          Oj.load('{"^o":"Raiser"}', mode: :object, class_cache: true)
        rescue RuntimeError
        end
        print Oj.load('{"^o":"Jam","x":1}', mode: :object, class_cache: true).class
      RUBY
      lib = [File.expand_path('../ext', __dir__), File.expand_path('../lib', __dir__)]
      cmd = [RbConfig.ruby, *lib.flat_map { |d| ['-I', d] }, '-e', script]
      # Only stdout is compared. Under ruby_memcheck the child inherits
      # RUBY_FREE_AT_EXIT and warns about it on stderr, and runs under
      # valgrind too, which is why the timeout is generous.
      err = File.join(dir, 'stderr')
      IO.popen(cmd, err: err) do |io|
        out = nil
        reader = Thread.new { out = io.read }
        unless reader.join(60)
          Process.kill(:KILL, io.pid)
          flunk('class cache mutex was left locked')
        end
        assert_equal('Jam', out, File.read(err))
      end
    end
  end

  def test_class_cache_is_not_locked_while_resolving
    Dir.mktmpdir do |dir|
      nested = File.join(dir, 'nested.rb')
      File.write(nested, <<~RUBY)
        class Inner; end
        Oj.load('{"^o":"Inner"}', mode: :object, class_cache: true)
        class Nested; end
        Oj.load('{"^o":"Nested"}', mode: :object, class_cache: true)
      RUBY
      slow = File.join(dir, 'slow.rb')
      File.write(slow, <<~RUBY)
        $loading = true
        sleep 0.1 until $loaded
        class Slow; end
      RUBY
      script = <<~RUBY
        require 'oj'
        class Other; end
        autoload :Nested, #{nested.inspect}
        autoload :Slow, #{slow.inspect}
        print Oj.load('{"^o":"Nested"}', mode: :object, class_cache: true).class
        thread = Thread.new { Oj.load('{"^o":"Slow"}', mode: :object, class_cache: true).class }
        sleep 0.01 until $loading || !thread.alive?
        print Oj.load('{"^o":"Other"}', mode: :object, class_cache: true).class
        $loaded = true
        print thread.value
      RUBY
      lib = [File.expand_path('../ext', __dir__), File.expand_path('../lib', __dir__)]
      cmd = [RbConfig.ruby, *lib.flat_map { |d| ['-I', d] }, '-e', script]
      err = File.join(dir, 'stderr')
      IO.popen(cmd, err: err) do |io|
        out = nil
        reader = Thread.new { out = io.read }
        unless reader.join(60)
          Process.kill(:KILL, io.pid)
          flunk("class cache mutex was held while a class was resolved\n#{File.read(err)}")
        end
        assert_equal('NestedOtherSlow', out, File.read(err))
      end
    end
  end

  # oj_set_error_at() reserved three bytes for the " (after " it then wrote
  # eight of, so a class name long enough to put the formatted message in that
  # window wrote past the end of its 256 byte buffer.
  def test_long_class_name_error_message
    (220..232).each do |len|
      name = 'A' * len

      [%({"^c":"#{name}"}), %({"^u":["#{name}",1]})].each do |json|
        err = assert_raises(ArgumentError, "#{len} #{json[1, 2]}") do
          Oj.load(json, :mode => :object)
        end
        assert_match(/\Aclass 'A+/, err.message, "#{len} #{json[1, 2]}")
      end
    end
  end

  def test_json_anonymous_struct
    s = Struct.new(:x, :y)
    obj = s.new(1, 2)
    json = Oj.dump(obj, :indent => 2, :mode => :object)
    # puts json
    loaded = Oj.object_load(json)
    assert_equal(obj.members, loaded.members)
    assert_equal(obj.values, loaded.values)
  end

  def test_json_struct_class_name_is_escaped
    skip 'needs Module#set_temporary_name' unless Class.method_defined?(:set_temporary_name)

    clas = Struct.new(:a)
    clas.set_temporary_name('fake"],"x":["y')
    json = Oj.dump(clas.new(1), :mode => :object)
    assert_equal({ '^u' => ['fake"],"x":["y', 1] }, Oj.load(json, :mode => :strict))
  end

  def test_json_non_str_hash
    obj = { 59 => 'young', false => true }
    dump_and_load(obj, false)
  end

  def test_mixed_hash_object
    Oj.default_options = { :mode => :object }
    json = Oj.dump({ 1 => true, 'nil' => nil, :sim => 4 })
    h = Oj.object_load(json)
    assert_equal({ 1 => true, 'nil' => nil, :sim => 4 }, h)
  end

  def test_json_object_object
    obj = Jeez.new(true, 58)
    json = Oj.dump(obj, mode: :object, indent: 2, ignore_under: true)
    assert(%{{
  "^o":"ObjectJuice::Jeez",
  "x":true,
  "y":58
}
} == json ||
%{{
  "^o":"ObjectJuice::Jeez",
  "y":58,
  "x":true
}
} == json)
    obj2 = Oj.load(json, :mode => :object)
    assert_equal(obj, obj2)
  end

  def test_to_hash_object_object
    obj = Jazz.new(true, 58)
    json = Oj.dump(obj, :mode => :object, :indent => 2)
    assert(%{{
  "^o":"ObjectJuice::Jazz",
  "x":true,
  "y":58
}
} == json ||
%{{
  "^o":"ObjectJuice::Jazz",
  "y":58,
  "x":true
}
} == json)
    obj2 = Oj.load(json, :mode => :object)
    assert_equal(obj, obj2)
  end

  def test_as_json_object_object
    obj = Orange.new(true, 58)
    json = Oj.dump(obj, :mode => :object, :indent => 2)
    assert(%{{
  "^o":"ObjectJuice::Orange",
  "x":true,
  "y":58
}
} == json ||
%{{
  "^o":"ObjectJuice::Orange",
  "y":58,
  "x":true
}
} == json)
    obj2 = Oj.load(json, :mode => :object)
    assert_equal(obj, obj2)
  end

  def test_object_object_no_cache
    obj = Jam.new(true, 58)
    json = Oj.dump(obj, :mode => :object, :indent => 2)
    assert(%{{
  "^o":"ObjectJuice::Jam",
  "x":true,
  "y":58
}
} == json ||
%{{
  "^o":"ObjectJuice::Jam",
  "y":58,
  "x":true
}
} == json)
    obj2 = Oj.load(json, :mode => :object, :class_cache => false)
    assert_equal(obj, obj2)
  end

  def test_ignore
    obj = Jeez.new(true, 58)
    json = Oj.dump({ 'a' => 7, 'b' => obj }, :mode => :object, :indent => 2, :ignore => [ Jeez ])
    assert_equal(%|{
  "a":7
}
|, json)
  end

  def test_exception
    err = nil
    begin
      raise StandardError.new('A Message')
    rescue Exception => e
      err = e
    end
    json = Oj.dump(err, :mode => :object, :indent => 2)
    # puts "*** #{json}"
    e2 = Oj.load(json, :mode => :strict)
    assert_equal(err.class.to_s, e2['^o'])
    assert_equal(err.message, e2['~mesg'])
    assert_equal(err.backtrace, e2['~bt'])
    e2 = Oj.load(json, :mode => :object)
    if 'rubinius' == $ruby
      assert_equal(e.class, e2.class)
      assert_equal(e.message, e2.message)
      assert_equal(e.backtrace, e2.backtrace)
    else
      assert_equal(e, e2)
    end
  end

  class SubX < StandardError
    def initialize
      super('sub')
      @xyz = 123
    end
  end

  def test_exception_subclass
    err = nil
    begin
      raise SubX.new
    rescue Exception => e
      err = e
    end
    json = Oj.dump(err, :mode => :object, :indent => 2)
    # puts "*** #{json}"
    e2 = Oj.load(json, :mode => :strict)
    assert_equal(err.class.to_s, e2['^o'])
    assert_equal(err.message, e2['~mesg'])
    assert_equal(err.backtrace, e2['~bt'])
    e2 = Oj.load(json, :mode => :object)
    assert_equal(e, e2)
  end

  def test_exception_backtrace_locations
    err = nil
    begin
      raise StandardError.new('A Message')
    rescue StandardError => e
      err = e
    end
    json = Oj.dump(err, mode: :object)
    refute_includes(json, 'bt_locations')

    json = json.sub('"^o":"StandardError",', '"^o":"StandardError","~bt_locations":{"^o":"Thread::Backtrace"},')
    assert_includes(json, 'Thread::Backtrace')
    e2 = Oj.load(json, mode: :object)
    assert_equal(err, e2)
    assert_nil(e2.backtrace_locations)
  end

  def test_ivars_named_like_exception_internals
    obj = Object.new
    obj.instance_variable_set(:@bt, 1)
    obj.instance_variable_set(:@mesg, 2)
    obj.instance_variable_set(:@bt_locations, 3)
    json = Oj.dump(obj, mode: :object)
    assert_equal({ '^o' => 'Object', 'bt' => 1, 'mesg' => 2, 'bt_locations' => 3 }, Oj.load(json, mode: :strict))
    loaded = Oj.load(json, mode: :object)
    assert_equal([1, 2, 3], %i[@bt @mesg @bt_locations].map { |name| loaded.instance_variable_get(name) })
  end

  def test_invalid_utf8_attribute_name
    assert_raises(EncodingError) { Oj.load(%({"^o":"Object","\xFFab":1}).b, mode: :object) }
    assert_raises(EncodingError) { Oj.load(%({"^o":"Object","\xFFab":"\\n#{'a' * 2000}"}).b, mode: :object) }
  end

  def test_long_attribute_names
    [300, 2000].each do |len|
      name = 'a' * len
      assert_equal(1, Oj.load(%({"^o":"Object","#{name}":1}), mode: :object).instance_variable_get(:"@#{name}"))
      assert_raises(EncodingError) { Oj.load(%({"^o":"Object","\xFF#{name}":1}).b, mode: :object) }
      assert_raises(EncodingError) { Oj.load(%({"^o":"Object","~\xFF#{name}":1}).b, mode: :object) }
    end
  end

  def test_range_object
    Oj.default_options = { :mode => :object }
    json = Oj.dump(1..7, :mode => :object, :indent => 0)
    if 'ruby' == $ruby
      assert_equal(%{{"^u":["Range",1,7,false]}}, json)
    else
      assert_equal(%{{"^O":"Range","begin":1,"end":7,"exclude_end?":false}}, json)
    end
    dump_and_load(1..7, false)
    dump_and_load(1..1, false)
    dump_and_load(1...7, false)
  end

  def test_circular_hash
    h = { 'a' => 7 }
    h['b'] = h
    json = Oj.dump(h, :mode => :object, :indent => 2, :circular => true)
    h2 = Oj.object_load(json, :circular => true)
    assert_equal(h2['b'].__id__, h2.__id__)
  end

  def test_json_object_missing_fields
    json = %{{ "^u": [ "ObjectJuice::Stuck",1]}}

    obj = Oj.load(json, mode: :object)
    assert_nil(obj['b'])
  end

  def test_circular_array
    a = [7]
    a << a
    json = Oj.dump(a, :mode => :object, :indent => 2, :circular => true)
    a2 = Oj.object_load(json, :circular => true)
    assert_equal(a2[1].__id__, a2.__id__)
  end

  def test_circular_array2
    a = [7]
    a << a
    json = Oj.dump(a, :mode => :object, :indent => 2, :circular => true)
    assert_equal(%{[
  "^i1",
  7,
  "^r1"
]
}, json)
    a2 = Oj.load(json, :mode => :object, :circular => true)
    assert_equal(a2[1].__id__, a2.__id__)
  end

  def test_circular_array3
    a = ['^r1']
    json = Oj.dump(a, mode: :object, circular: true)
    assert_equal(%{["^i1","\\u005er1"]}, json)
    a2 = Oj.load(json, mode: :object, circular: true)
    assert_equal(a, a2)
  end

  # An ID too big for an integer must not wrap around to a valid ID. 2**64 + 1
  # used to be taken as 1.
  def test_circular_id_overflow
    [
      ['[{"^i":1,"a":7},"^r18446744073709551617"]', [{ 'a' => 7 }, nil]],
      ['[["^i1",7],"^r18446744073709551617"]', [[7], nil]],
      ['[["^i18446744073709551617",7],"^r1"]', [[7], nil]],
      ['[{"^i":18446744073709551617,"a":7},"^r1"]', [{ 'a' => 7 }, nil]],
    ].each do |json, expect|
      assert_equal(expect, Oj.load(json, mode: :object, circular: true), json)
      assert_equal(expect, Oj.load(StringIO.new(json), mode: :object, circular: true), json)
    end
  end

  def test_circular_hash2
    h = { 'a' => 7 }
    h['b'] = h
    json = Oj.dump(h, :mode => :object, :indent => 2, :circular => true)
    ha = Oj.load(json, :mode => :strict)
    assert_equal({'^i' => 1, 'a' => 7, 'b' => '^r1'}, ha)
    Oj.load(json, :mode => :object, :circular => true)
    assert_equal(h['b'].__id__, h.__id__)
  end

  def test_circular_object
    obj = Jeez.new(nil, 58)
    obj.x = obj
    json = Oj.dump(obj, :mode => :object, :indent => 2, :circular => true)
    obj2 = Oj.object_load(json, :circular => true)
    assert_equal(obj2.x.__id__, obj2.__id__)
  end

  def test_circular_object2
    obj = Jam.new(nil, 58)
    obj.x = obj
    json = Oj.dump(obj, :mode => :object, :indent => 2, :circular => true)
    assert(%{{
  "^o":"ObjectJuice::Jam",
  "^i":1,
  "x":"^r1",
  "y":58
}
} == json ||
%{{
  "^o":"ObjectJuice::Jam",
  "^i":1,
  "y":58,
  "x":"^r1"
}
} == json)
    obj2 = Oj.load(json, :mode => :object, :circular => true)
    assert_equal(obj2.x.__id__, obj2.__id__)
  end

  def test_circular_reference_to_a_replaced_value
    replaced = (1..10).map { |i| %|"a":{"^o":"ObjectJuice::Jam","^i":#{i},"y":"first"}| }.join(',')
    pad = Array.new(200) { |i| %|{"^o":"ObjectJuice::Jam","y":#{i}}| }.join(',')
    refs = (1..10).map { |i| %|"^r#{i}"| }.join(',')
    json = %|{#{replaced},"a":0,"pad":[#{pad}],"b":[#{refs}]}|
    [json, StringIO.new(json)].each do |input|
      GC.stress = true
      begin
        obj = Oj.load(input, :mode => :object, :circular => true)
      ensure
        GC.stress = false
      end
      assert_equal(['first'] * 10, obj['b'].map(&:y))
    end
  end

  def test_circular
    h = { 'a' => 7 }
    obj = Jeez.new(h, 58)
    obj.x['b'] = obj
    json = Oj.dump(obj, :mode => :object, :indent => 2, :circular => true)
    Oj.object_load(json, :circular => true)
    assert_equal(obj.x.__id__, h.__id__)
    assert_equal(h['b'].__id__, obj.__id__)
  end

  def test_circular2
    h = { 'a' => 7 }
    obj = Jam.new(h, 58)
    obj.x['b'] = obj
    json = Oj.dump(obj, :mode => :object, :indent => 2, :circular => true)
    ha = Oj.load(json, :mode => :strict)
    assert_equal({'^o' => 'ObjectJuice::Jam', '^i' => 1, 'x' => { '^i' => 2, 'a' => 7, 'b' => '^r1' }, 'y' => 58 }, ha)
    Oj.load(json, :mode => :object, :circular => true)
    assert_equal(obj.x.__id__, h.__id__)
    assert_equal(h['b'].__id__, obj.__id__)
  end

  # An odd class such as Date is rebuilt with a create function when loaded so
  # it can not be the target of a circular reference. It must be dumped in full
  # each time it is encountered instead of leaving a dangling "^r".
  # Ids start at 1, so id 0 is not a reference. The guard let it through and
  # oj_circ_array_get() read objs[-1].
  def test_circular_ref_zero
    [%({"a":"^r0"}), %(["^r0"])].each do |json|
      err = assert_raises(Oj::ParseError, json) do
        Oj.load(json, :mode => :object, :circular => true)
      end
      assert_match(/\Anot a valid ID number/, err.message, json)
    end
  end

  # The array is indexed by the id, so an id far past the objects the document
  # actually has sized an allocation from a number the document picked.
  def test_circular_id_out_of_sequence
    json = %([{"^i":1000000,"a":1},"^r1000000"])
    assert_equal([{'a' => 1}, nil], Oj.load(json, :mode => :object, :circular => true))

    json = %([{"^i":1,"a":1},"^r1"])
    loaded = Oj.load(json, :mode => :object, :circular => true)
    assert_same(loaded[0], loaded[1])
  end

  def test_circular_shared_date
    date = Date.new(2026, 7, 6)
    json = Oj.dump({ 'a' => { 'x' => date }, 'b' => { 'x' => date } }, :mode => :object, :circular => true)
    refute_match(/\^r/, json)
    h = Oj.load(json, :mode => :object, :circular => true)
    assert_equal(date, h['a']['x'])
    assert_equal(date, h['b']['x'])
  end

  def test_circular_shared_datetime
    date = DateTime.new(2026, 7, 6, 12, 30, 0)
    json = Oj.dump({ 'a' => { 'x' => date }, 'b' => { 'x' => date } }, :mode => :object, :circular => true)
    refute_match(/\^r/, json)
    h = Oj.load(json, :mode => :object, :circular => true)
    assert_equal(date, h['a']['x'])
    assert_equal(date, h['b']['x'])
  end

  # Issue #961, a Range with the same Date as the begin and the end.
  def test_circular_shared_date_in_range
    date = Date.new(2026, 7, 6)
    range = date..date
    json = Oj.dump({ 'r' => range }, :mode => :object, :circular => true)
    refute_match(/\^r/, json)
    h = Oj.load(json, :mode => :object, :circular => true)
    assert_equal(range, h['r'])
  end

  def test_circular_shared_datetime_in_range
    date = DateTime.new(2026, 7, 6, 12, 30, 0)
    range = date..date
    json = Oj.dump({ 'r' => range }, :mode => :object, :circular => true)
    refute_match(/\^r/, json)
    h = Oj.load(json, :mode => :object, :circular => true)
    assert_equal(range, h['r'])
  end

  # The first GC after the trigger runs while the output buffer grows, so the
  # class name moves between being looked up and being written.
  def test_struct_class_name_moved_while_dumping
    skip 'GC compaction is not supported' unless GC.respond_to?(:auto_compact=)

    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, status = Open3.capture2e(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~'RUBY')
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
        Names.const_set("Name#{'abcd' * 50}#{i}", Struct.new(:a))
      end
      GC.enable
      obj = classes[200].new(1)
      json = Oj.dump([Trigger.new, obj], mode: :object)
      GC.stress = false
      abort(json[-300..]) unless json.include?(obj.class.name)
    RUBY
    assert_predicate(status, :success?, out)
  end

  # Nothing in a Range is tracked, so an Array at both ends is written twice.
  def test_circular_shared_array_in_range
    skip 'only dumped as a Struct on CRuby' unless 'ruby' == $ruby

    a = [1]
    json = Oj.dump(a..a, :mode => :object, :circular => true)
    assert_equal(%{{"^u":["Range",[1],[1],false]}}, json)
  end

  def test_circular_shared_odd
    Oj.register_odd(Oddball, Oddball, :create, :h)
    odd = Oddball.new({'a' => 1})
    json = Oj.dump({ 'a' => odd, 'b' => odd }, :mode => :object, :circular => true)
    # The odd object itself is dumped in full each time. The hash it is built
    # from is a plain Hash so it can still be shared with a "^r".
    assert_equal(%|{"^i":1,"a":{"^O":"ObjectJuice::Oddball","h":{"^i":2,"a":1}},"b":{"^O":"ObjectJuice::Oddball","h":"^r2"}}|, json)
    h = Oj.load(json, :mode => :object, :circular => true)
    assert_equal(odd, h['a'])
    assert_equal(odd, h['b'])
  end

  def test_omit_nil
    jam = Jam.new({'a' => 1, 'b' => nil }, nil)

    json = Oj.dump(jam, :omit_nil => true, :mode => :object)
    assert_equal(%|{"^o":"ObjectJuice::Jam","x":{"a":1}}|, json)
  end

  def test_odd_date
    dump_and_load(Date.new(2012, 6, 19), false)

    Oj.register_odd(Date, Date, :jd, :jd)
    json = Oj.dump(Date.new(2015, 3, 7), :mode => :object)
    assert_equal(%|{"^O":"Date","jd":2457089}|, json)
    dump_and_load(Date.new(2012, 6, 19), false)
  end

  def test_odd_datetime
    dump_and_load(DateTime.new(2012, 6, 19, 13, 5, Rational(4, 3)), false)
    dump_and_load(DateTime.new(2012, 6, 19, 13, 5, Rational(7_123_456_789, 1_000_000_000)), false)
  end

  def test_odd_complex
    json = Oj.dump(Complex(1, 2), :mode => :object)
    assert_equal(%|{"^O":"Complex","real":1,"imag":2}|, json)
    assert_equal(Complex(1, 2), Oj.object_load(json))

    [
      Complex(1, 2),
      Complex(1.5, -2.5),
      Complex(0, 1),
      Complex(1, 0),
      Complex(10**40, -10**40),
      Complex(Rational(1, 2), Rational(3, 4)),
    ].each do |c|
      dump_and_load(c, false)
    end

    assert_equal(Complex(1, 2), Oj.object_load(%|{"^O":"Complex","imag":2,"real":1}|))

    c = Complex(1, 2)
    json = Oj.dump({ 'a' => c, 'b' => c }, :mode => :object, :circular => true)
    refute_match(/\^r/, json)
    h = Oj.load(json, :mode => :object, :circular => true)
    assert_equal(c, h['a'])
    assert_equal(c, h['b'])
  end

  def test_odd_complex_non_roundtrippable
    skip 'TruffleRuby can not load legacy Complex' if 'truffleruby' == RUBY_ENGINE

    nan = BigDecimal('NaN')
    inf = BigDecimal('Infinity')
    ninf = BigDecimal('-Infinity')
    num = Class.new(Numeric).new

    [
      ['BigDecimal NaN with bigdecimal_as_decimal: false', Complex(nan, 1), { :bigdecimal_as_decimal => false }, {}],
      ['BigDecimal Infinity with bigdecimal_as_decimal: false, nan: :null', Complex(inf, 1), { :bigdecimal_as_decimal => false, :nan => :null }, {}],
      ['BigDecimal -Infinity with bigdecimal_as_decimal: false, nan: :null', Complex(ninf, 1), { :bigdecimal_as_decimal => false, :nan => :null }, {}],
      ['BigDecimal NaN with allow_nan: false', Complex(nan, 1), {}, { :allow_nan => false }],
      ['BigDecimal Infinity with allow_nan: false', Complex(inf, 1), {}, { :allow_nan => false }],
      ['BigDecimal -Infinity with allow_nan: false', Complex(ninf, 1), {}, { :allow_nan => false }],
      ['Float real with float_format: %a', Complex(1.5, 1), { :float_format => '%a' }, {}],
      ['Float imag with float_format: %a', Complex(1, 1.5), { :float_format => '%a' }, {}],
      ['Float with float_format: %g.', Complex(1.5, 1), { :float_format => '%g.' }, {}],
      ['Float with float_format: %#.0f', Complex(1.5, 1), { :float_format => '%#.0f' }, {}],
      ['Float with float_format: %%', Complex(1.5, 1), { :float_format => '%%' }, {}],
      ['Float with float_format: %g,2', Complex(1.5, 1), { :float_format => '%g,2' }, {}],
      ['Float with float_format: %g}', Complex(1.5, 1), { :float_format => '%g}' }, {}],
      ['Numeric subclass real', Complex(num, 1), {}, {}],
      ['Numeric subclass imag', Complex(1, num), {}, {}],
      ['Numeric subclass both with circular: true', Complex(num, num), { :circular => true }, { :circular => true }],
    ].each do |label, c, dump_opts, load_opts|
      json = Oj.dump({ 'name' => 'a', 'c' => c }, { :mode => :object }.merge(dump_opts))
      expected_json = dump_opts[:circular] ? %|{"^i":1,"name":"a","c":{"^o":"Complex"}}| : %|{"name":"a","c":{"^o":"Complex"}}|
      assert_equal(expected_json, json, label)
      loaded = Oj.object_load(json, load_opts)
      assert_equal({ 'name' => 'a', 'c' => Complex(0, 0) }, loaded, label)
    end

    # Finite BigDecimal and Floats formatted as decimal numbers still use ^O.
    [
      [Complex(BigDecimal('1.5'), BigDecimal('-2.5')), {}, {}],
      [Complex(BigDecimal('1.5'), 1), { :bigdecimal_as_decimal => false }, {}],
      [Complex(1.5, -2.5), { :float_format => '%e' }, {}],
      [Complex(1.0, 2.0), { :float_format => '%a' }, {}],
      [Complex(1.5, 1), { :float_precision => 0 }, {}],
    ].each do |c, dump_opts, load_opts|
      json = Oj.dump(c, { :mode => :object }.merge(dump_opts))
      assert_match(/\A\{"\^O":"Complex",/, json, "#{c.inspect} #{dump_opts.inspect}")
      assert_equal(c, Oj.object_load(json, load_opts), "#{c.inspect} #{dump_opts.inspect}")
    end
  end

  def test_odd_complex_user_registered
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~'RUBY')
      require 'oj'
      require 'bigdecimal'

      module CustomComplex
        def self.build(text)
          text
        end
      end

      Oj.register_odd(Complex, CustomComplex, :build, :to_s)
      puts Oj.dump(Complex(BigDecimal('NaN'), 1), mode: :object)
      puts Oj.dump(Complex(1.5, 1), mode: :object, float_format: '%a')
    RUBY
    assert(status.success?, err)
    assert_equal(
      [
        %|{"^O":"Complex","to_s":"NaN+1i"}|,
        %|{"^O":"Complex","to_s":"1.5+1i"}|,
      ],
      out.lines(chomp: true)
    )
  end

  def test_odd_regexp
    json = Oj.dump(/abc/i, :mode => :object)
    assert_equal(%|{"^O":"Regexp","source":"abc","options":1}|, json)
    loaded = Oj.object_load(json)
    assert_equal(/abc/i, loaded)
    assert_equal(/abc/i.options, loaded.options)
    assert_equal(/abc/i.encoding, loaded.encoding)
    assert(loaded.match?('ABC'))

    [
      /abc/,
      /abc/i,
      /abc/m,
      /abc/x,
      /abc/mix,
      /abc/n,
      /abc/u,
      //,
      Regexp.new("a\nb", Regexp::MULTILINE),
      Regexp.new("\u3042", Regexp::IGNORECASE),
      /(?<name>\w+)/,
      /:foo/,
      /^r1/,
      /^i1/,
    ].each do |rx|
      rt = dump_and_load(rx, false)
      assert_equal(rx.options, rt.options, rx.inspect)
      assert_equal(rx.encoding, rt.encoding, rx.inspect)
    end

    assert_equal(/abc/i, Oj.object_load(%|{"^O":"Regexp","options":1,"source":"abc"}|))

    rx = /^r1/i
    json = Oj.dump({ 'a' => rx, 'b' => rx }, :mode => :object, :circular => true)
    refute_match(/\^r/, json)
    h = Oj.load(json, :mode => :object, :circular => true)
    assert_equal(rx, h['a'])
    assert_equal(rx, h['b'])
  end

  def test_odd_regexp_non_roundtrippable
    skip 'TruffleRuby can not allocate a Regexp' if 'truffleruby' == RUBY_ENGINE

    [
      Regexp.new("\xff".b),
      Regexp.new("\xff".b, Regexp::NOENCODING),
      Regexp.new("\xc3\xa9".b),
      Regexp.new("\xc3\xa9".b, Regexp::NOENCODING),
      Regexp.new("\\x80".b),
      Regexp.new("\\xff".encode('US-ASCII')),
      Regexp.new("\\M-a".encode('US-ASCII')),
      Regexp.new("\\c\\M-a".encode('US-ASCII')),
      Regexp.new("\\C-\\M-a".encode('US-ASCII')),
      Regexp.new("\\200".encode('US-ASCII')),
      Regexp.new("\\377".encode('US-ASCII')),
      /\x82\xa0/s,
      /\xa4\xa2/e,
      Regexp.new('(?<!a\p{Alpha})'.encode('US-ASCII'), Regexp::IGNORECASE),
      Regexp.new('(?<!a[[:alpha:]])'.encode('US-ASCII'), Regexp::IGNORECASE | Regexp::FIXEDENCODING),
    ].each do |rx|
      doc = { 'name' => 'a', 'rx' => rx }
      [nil, :ascii].each do |escape_mode|
        opts = { :mode => :object }
        opts[:escape_mode] = escape_mode if escape_mode
        json = Oj.dump(doc, opts)
        assert_equal(%|{"name":"a","rx":{"^o":"Regexp"}}|, json, "#{rx.inspect} (escape_mode: #{escape_mode.inspect})")
        loaded = Oj.object_load(json)
        assert_equal('a', loaded['name'], rx.inspect)
        assert_instance_of(Regexp, loaded['rx'], rx.inspect)
        assert_raises(TypeError, rx.inspect) { loaded['rx'].source }
      end
    end

    # /\xff/n can be rebuilt from its escaped ASCII source and options, so it
    # keeps the source form.
    json = Oj.dump(/\xff/n, :mode => :object)
    assert_equal(%|{"^O":"Regexp","source":"\\\\xff","options":48}|, json)
    loaded = Oj.object_load(json)
    assert_equal(/\xff/n, loaded)
    assert_equal(/\xff/n.options, loaded.options)
    assert_equal(Encoding::ASCII_8BIT, loaded.encoding)

    # US-ASCII regexps with valid byte escapes or literal backslash-x also
    # keep the source form.
    [
      Regexp.new("\\x41".encode('US-ASCII')),
      /\\xff/,
    ].each do |rx|
      json = Oj.dump(rx, :mode => :object)
      assert_equal(%|{"^O":"Regexp","source":#{Oj.dump(rx.source)},"options":0}|, json)
      assert_equal(rx, Oj.object_load(json))
    end
  end

  def test_odd_regexp_uninitialized
    skip 'TruffleRuby can not allocate a Regexp' if 'truffleruby' == RUBY_ENGINE

    old = %|{"^o":"ObjectJuice::Jam","y":{"^o":"Regexp"}}|
    loaded = Oj.object_load(old)
    assert_instance_of(Regexp, loaded.y)
    assert_raises(TypeError) { loaded.y.source }
    assert_equal(old, Oj.dump(loaded, :mode => :object))
    assert_equal(old, Oj.dump(loaded, :mode => :object, :escape_mode => :ascii))
    assert_equal(%|{"^o":"Regexp"}|, Oj.dump(Regexp.allocate, :mode => :object))
  end

  def test_odd_regexp_user_registered
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~'RUBY')
      require 'oj'

      module CustomRx
        def self.build(text)
          text
        end
      end

      Oj.register_odd(Regexp, CustomRx, :build, :options)
      puts Oj.dump(Regexp.new("\xff".b), mode: :object)
      puts Oj.dump(/\x82\xa0/s, mode: :object)
    RUBY
    assert(status.success?, err)
    assert_equal(
      [
        %|{"^O":"Regexp","options":16}|,
        %|{"^O":"Regexp","options":16}|,
      ],
      out.lines(chomp: true)
    )
  end

  def test_odd_xml_time
    str = "2023-01-01T00:00:00Z"
    assert_equal(Time.parse(str), Oj.load('{"^t":"' + str + '"}', mode: :object))

    str = "2023-01-01T00:00:00.3Z"
    assert_equal(Time.parse(str), Oj.load('{"^t":"' + str + '"}', mode: :object))

    str = "2023-01-01T00:00:00.123456789123456789Z"
    assert_equal(Time.parse(str), Oj.load('{"^t":"' + str + '"}', mode: :object))

    str = "2023-01-01T00:00:00.123456789123456789123456789Z"
    assert_equal(Time.parse(str), Oj.load('{"^t":"' + str + '"}', mode: :object))
  end

  def test_bag
    json = %{{
  "^o":"ObjectJuice::Jem",
  "x":true,
  "y":58 }}
    obj = Oj.load(json, :mode => :object, :auto_define => true)
    assert_equal('ObjectJuice::Jem', obj.class.name)
    assert(obj.x)
    assert_equal(58, obj.y)
  end

  def test_odd_string
    Oj.register_odd(Strung, Strung, :create, :to_s, 'safe?')
    s = Strung.new('Pete', true)
    dump_and_load(s, false)
  end

  def test_odd_raw
    Oj.register_odd_raw(Raw, Raw, :create, :to_json)
    json = Oj.dump(Raw.new(%|{"a":1}|), :mode => :object)
    assert_equal(%|{"^O":"ObjectJuice::Raw","to_json":{"a":1}}|, json)
    h = Oj.load(json, :mode => :object)
    assert_equal({'a' => 1}, h)
  end

  def test_odd_raw_name_is_escaped
    Oj.register_odd_raw(RawOddName, RawOddName, :create, :'to"json')
    obj = RawOddName.new(%|{"a":1}|)
    assert_equal({ '^O' => 'ObjectJuice::RawOddName', 'to"json' => { 'a' => 1 } },
                 Oj.load(Oj.dump(obj, :mode => :object), :mode => :strict))
    assert_equal({ 'to"json' => { 'a' => 1 } }, Oj.load(Oj.dump(obj, :mode => :custom), :mode => :strict))
    json = Oj.dump(obj, :mode => :custom, :create_additions => true, :create_id => 'x"y')
    assert_equal({ 'x"y' => 'ObjectJuice::RawOddName', 'to"json' => { 'a' => 1 } }, Oj.load(json, :mode => :strict))
  end

  def test_odd_raw_without_a_dump_method
    clas = Class.new
    e = assert_raises(ArgumentError) { Oj.register_odd_raw(clas, clas, :new) }
    assert_equal('incorrect number of arguments.', e.message)
  end

  def test_odd_mod
    Oj.register_odd(Ichi::Ni, Ichi::Ni, :direct, :dump)
    json = Oj.dump(Ichi::Ni::San::Shi.new({'a' => 1}), :mode => :object)
    assert_equal(%|{"^O":"ObjectJuice::Ichi::Ni::San::Shi","dump":{"a":1}}|, json)
    h = Oj.load(json, :mode => :object)
    assert_equal({'a' => 1}, h)
  end

  # oj_get_oddc() compared odd->clen bytes of the class name against the value
  # and then looked at the byte after them, neither of which is bounded by the
  # length it was given. An escaped value is decoded into a buffer on the stack,
  # so the bytes after it are what the string before it left there, and a value
  # of "M" was built as the registered module.
  def test_odd_mod_shorter_than_the_module_name
    Oj.register_odd(OddMod, OddMod, :direct, :dump)

    # The first string is decoded into the buffer read_escaped_str() keeps on
    # its stack, leaving "ddMod:" sitting where the second one, which decodes to
    # a single "O", does not reach.
    (0..200).each do |pad|
      json = %([{"p":"O\\u0064dMod:#{'Z' * pad}"},{"^O":"\\u004f","dump":{"a":1}}])
      obj = Oj.load(json, :mode => :object)

      assert_equal({'^O' => 'O', 'dump' => {'a' => 1}}, obj[1], "padded with #{pad} bytes")
    end
  end

  # oj_odd_set_arg() compared the key with strncmp(), which stops at the NUL the
  # key carries, and then looked for the end of the registered name at the key
  # length. A key that starts with a registered name, a NUL and any amount of
  # padding read that many bytes past the name, and was taken for the attribute
  # whenever the byte it landed on happened to be zero.
  def test_odd_key_with_an_embedded_nul
    (0..1000).each do |pad|
      json = %({"^O":"Rational","numerator\\u0000#{'A' * pad}":3,"denominator":1})
      assert_raises(Oj::ParseError, "a key holding a NUL was taken as numerator with #{pad} bytes of padding") do
        Oj.load(json, :mode => :object)
      end
    end
    assert_equal(Rational(3, 1), Oj.load(%({"^O":"Rational","numerator":3,"denominator":1}), :mode => :object))
  end

  def test_odd_attribute_name_after_compaction
    dotted = "itself.#{'c' * 298}"
    Oj.register_odd(OddCompact, OddCompact, :new, :compacted, dotted.to_sym)
    assert_equal(%|{"^O":"ObjectJuice::OddCompact","compacted":1,"#{dotted}":2}|, Oj.dump(OddCompact.new, :mode => :object))
  end

  def test_odd_long_dotted_attribute
    name = 'a' * 300
    Oj.register_odd(OddPath, OddPath, :new, :"x.#{name}")
    inner = Object.new
    inner.define_singleton_method(name) { 1 }
    assert_equal(%|{"^O":"ObjectJuice::OddPath","x.#{name}":1}|, Oj.dump(OddPath.new(inner), :mode => :object))
    broken = Object.new
    broken.define_singleton_method(name) { raise ArgumentError }
    assert_raises(ArgumentError) { Oj.dump(OddPath.new(broken), :mode => :object) }
  end

  def test_odd_failed_register_keeps_the_earlier_one
    Oj.register_odd(OddFailedReg, OddFailedReg, :new, :a)
    json = %|{"^O":"ObjectJuice::OddFailedReg","a":1}|
    assert_raises(ArgumentError) { Oj.register_odd_raw(OddFailedReg, OddFailedReg, :new, 1) }
    assert_equal(json, Oj.dump(OddFailedReg.new(1), :mode => :object))
    assert_raises(ArgumentError) { Oj.register_odd(OddFailedReg, OddFailedReg, :new, :a, 1) }
    assert_equal(1, Oj.load(json, :mode => :object).a)
  end

  def test_auto_string
    s = AutoStrung.new('Pete', true)
    dump_and_load(s, false)
  end

  def test_auto_array
    a = AutoArray.new([1, 'abc', nil], true)
    dump_and_load(a, false)
  end

  def test_auto_hash
    h = AutoHash.new(nil, true)
    h['a'] = 1
    h['b'] = 2
    dump_and_load(h, false)
  end

  def test_nested_arrays_with_string_indent
    deep = 1
    pair = 1
    40.times do
      deep = [deep]
      pair = [pair, 1]
      [deep, pair].each do |obj|
        assert_equal(obj, Oj.load(Oj.dump(obj, mode: :object, indent: "\t" * 8), mode: :strict))
      end
    end
  end

  def test_deeply_nested_objects_and_structs
    [Nest, NestStruct].each do |c|
      prefix, suffix = Oj.dump(c.new('@'), mode: :object, indent: 0).split('"@"')
      (0..2000).step(5) do |n|
        obj = [1] * n
        110.times { obj = c.new(obj) }
        expected = (prefix * 110) + Oj.dump([1] * n, mode: :object, indent: 0) + (suffix * 110)
        assert_equal(expected, Oj.dump(obj, mode: :object, indent: 0), "#{c} #{n}")
      end
    end
  end

  def test_object_load_ignores_default_mode
    orig = Oj.default_options
    Oj.default_options = { :mode => :strict }
    assert_equal(1, Oj.object_load('+1'))
    assert_equal(1, Oj.object_load('1.'))

    Oj.default_options = { :mode => :compat }
    assert_equal(1, Oj.object_load('01'))
    assert_nil(Oj.object_load(''))
    assert_instance_of(Float, Oj.object_load('0.12345678901234567890'))
    assert_raises(EncodingError) { Oj.object_load('"\x41"') }
    assert_raises(Oj::ParseError) { Oj.object_load('"\x41"', :mode => :object) }
  ensure
    Oj.default_options = orig
  end

  def dump_and_load(obj, trace=false)
    json = Oj.dump(obj, :indent => 2, :mode => :object)
    puts json if trace
    loaded = Oj.object_load(json)
    if obj.nil?
      assert_nil(loaded)
    else
      assert_equal(obj, loaded)
    end
    loaded
  end

end
