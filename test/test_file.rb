#!/usr/bin/env ruby
# frozen_string_literal: true

$LOAD_PATH << __dir__

require 'helper'
require 'open3'
require 'tmpdir'

class FileJuice < Minitest::Test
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

  class Jeez < Jam

    def to_json(*_args)
      %{{"json_class":"#{self.class}","x":#{@x},"y":#{@y}}}
    end

    def self.json_create(h)
      new(h['x'], h['y'])
    end
  end # Jeez

  class RaisesInToJson
    def to_json(*)
      raise ArgumentError.new('raised in to_json')
    end
  end

  class ReplacesDefaults
    def initialize(raises)
      @raises = raises
    end

    def to_json(*)
      replace_defaults
      '1'
    end

    def write(str)
      replace_defaults
      str.size
    end

    def replace_defaults
      Oj.default_options = { create_id: nil }
      raise IOError.new('replaced the defaults') if @raises
    end
  end

  class PathReplacesDefaults
    def initialize(path)
      @path = path
    end

    def to_str
      Oj.default_options = { create_id: nil }
      @path
    end
  end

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
    mode = Oj.default_options()[:mode]
    Oj.default_options = {:mode => :object}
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
    Oj.default_options = {:mode => mode}
  end

  def test_string
    dump_and_load('', false)
    dump_and_load('abc', false)
    dump_and_load("abc\ndef", false)
    dump_and_load("a\u0041", false)
    assert_equal("a\u0000a", dump_and_load("a\u0000a", false))
  end

  def test_string_object
    dump_and_load('abc', false)
    dump_and_load(':abc', false)
  end

  def test_array
    dump_and_load([], false)
    dump_and_load([true, false], false)
    dump_and_load(['a', 1, nil], false)
    dump_and_load([[nil]], false)
    dump_and_load([[nil], 58], false)
  end

  # Symbol
  def test_symbol_object
    Oj.default_options = { :mode => :object }
    # dump_and_load(''.to_sym, false)
    dump_and_load(:abc, false)
    dump_and_load(:":xyz", false)
  end

  # Time
  def test_time_object
    t = Time.now()
    Oj.default_options = { :mode => :object, :time_format => :unix_zone }
    dump_and_load(t, false)
  end

  def test_time_object_early
    t = Time.xmlschema('1954-01-05T00:00:00.123456')
    Oj.default_options = { :mode => :object, :time_format => :unix_zone }
    dump_and_load(t, false)
  end

  # Hash
  def test_hash
    Oj.default_options = { :mode => :strict }
    dump_and_load({}, false)
    dump_and_load({ 'true' => true, 'false' => false}, false)
    dump_and_load({ 'true' => true, 'array' => [], 'hash' => { }}, false)
  end

  # Object with to_json()
  def test_json_object_compat
    Oj.default_options = { :mode => :compat, :use_to_json => true, :create_additions => true }
    obj = Jeez.new(true, 58)
    json = Oj.dump(obj, :indent => 2)
    assert(%{{"json_class":"FileJuice::Jeez","x":true,"y":58}
} == json ||
           %{{"json_class":"FileJuice::Jeez","y":58,"x":true}
} == json)
    dump_and_load(obj, false)
    Oj.default_options = { :mode => :compat, :use_to_json => false }
  end

  # Range
  def test_range_object
    Oj.default_options = { :mode => :object }
    json = Oj.dump(1..7, :mode => :object, :indent => 0)
    if $ruby == 'ruby'
      assert_equal(%{{"^u":["Range",1,7,false]}}, json)
    else
      assert_equal(%{{"^O":"Range","begin":1,"end":7,"exclude_end?":false}}, json)
    end
    dump_and_load(1..7, false)
    dump_and_load(1..1, false)
    dump_and_load(1...7, false)
  end

  # BigNum
  def test_bignum_object
    Oj.default_options = { :mode => :compat }
    dump_and_load(7 ** 55, false)
  end

  # BigDecimal
  def test_bigdecimal_strict
    mode = Oj.default_options[:mode]
    Oj.default_options = {:mode => :strict}
    dump_and_load(BigDecimal('3.14159265358979323846'), false)
    Oj.default_options = {:mode => mode}
  end

  def test_bigdecimal_null
    mode = Oj.default_options[:mode]
    Oj.default_options = {:mode => :null}
    dump_and_load(BigDecimal('3.14159265358979323846'), false)
    Oj.default_options = {:mode => mode}
  end

  def test_bigdecimal_object
    Oj.default_options = {:mode => :object}
    dump_and_load(BigDecimal('3.14159265358979323846'), false)
  end

  # Date
  def test_date_object
    Oj.default_options = { :mode => :object }
    dump_and_load(Date.new(2012, 6, 19), false)
  end

  # DateTime
  def test_datetime_object
    Oj.default_options = { :mode => :object }
    dump_and_load(DateTime.new(2012, 6, 19), false)
  end

  def test_load_unicode_path
    json =<<~JSON
      {
        "x":true,
        "y":58,
        "z": [1,2,3]
      }
    JSON

    Tempfile.create('file_test_conceição1.json') do |f|
      f.write(json)
      f.close

      objects = Oj.load_file(f.path)
      assert_equal(Oj.load(json), objects)
      assert_equal(objects, Oj.load_file(f.path, mode: :compat))
    end
  end

  # An escaped key is decoded into a buffer of its own rather than being used
  # in place, so the copy it is kept in has to be freed with the Val.
  def test_escaped_keys_in_a_file
    count = 200
    json = '{' + (0...count).map { |i| %("k\\u0041ey#{i}":#{i}) }.join(',') + '}'

    Tempfile.create('file_test_escaped.json') do |f|
      f.write(json)
      f.close

      loaded = Oj.load_file(f.path, :mode => :object)
      assert_equal(count, loaded.size)
      assert_equal('kAey0', loaded.keys.first)
      assert_equal(count - 1, loaded["kAey#{count - 1}"])
    end
  end

  # A token that is being protected from the head of the reader buffer gave
  # oj_reader_read() a shift of -1, and the shift is unsigned, so instead of
  # growing the buffer it pushed tail past end.
  def test_long_number_at_the_start_of_a_file
    [4093, 100_000].each do |digits|
      json = '1' * digits

      Tempfile.create('file_test_bignum.json') do |f|
        f.write(json)
        f.close

        assert_equal(json.to_i, Oj.load_file(f.path), digits)
        assert_equal(json.to_i, File.open(f.path) { |io| Oj.load(io) }, digits)
      end
    end
  end

  # A key short enough to be kept in the Val itself points into the value
  # stack, which is moved when stack_push grows it.
  def test_deep_keys_survive_the_value_stack_growing
    depth = 10_000
    json = +''
    depth.times { |i| json << %({"key_at_level_#{i}":) }
    json << '1' << ('}' * depth)

    Tempfile.create('file_test_deep.json') do |f|
      f.write(json)
      f.close

      obj = Oj.load_file(f.path, :mode => :object)
      keys = []
      while obj.is_a?(Hash)
        keys << obj.keys.first
        obj = obj.values.first
      end
      assert_equal(depth, keys.size)
      assert_equal((0...depth).map { |i| "key_at_level_#{i}" }, keys)
      assert_equal(1, obj)
    end
  end

  # read() returning -1 was stored in a size_t, so the error looked like a
  # successful read of SIZE_MAX bytes and the uninitialized stack buffer was
  # parsed over and over.
  def test_parser_file_on_a_directory
    assert_raises(IOError) { Oj::Parser.new(:usual).file(__dir__) }
  end

  # Without validate_document_end() the Qundef the delegate uses as a place
  # holder was handed back to Ruby.
  def test_parser_file_on_a_truncated_document
    ['{', '{"a":', '{"a":1', '[', '[1,', '[1,2', 'nul', 'tru', 'fals', '"abc', '"\\u00', '"\\', ['22c3'].pack('H*')].each do |json|
      Tempfile.create('file_test_truncated.json') do |f|
        f.binmode
        f.write(json)
        f.close

        assert_raises(EncodingError, json) { Oj::Parser.new(:usual).file(f.path) }
      end
    end
  end

  # A key of 32 bytes or more read from a file is copied to the heap until its
  # value is set.
  def test_load_file_parse_error_after_a_long_key
    ['', ']'].each do |rest|
      Tempfile.create('file_test_long_key.json') do |f|
        f.write(%({"#{'k' * 100}":#{rest}))
        f.close

        assert_raises(Oj::ParseError) { Oj.load_file(f.path, mode: :strict) }
      end
    end
  end

  def test_load_file_missing
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'missing.json')
      doc_err = assert_raises(IOError) { Oj::Doc.open_file(path) }

      err = assert_raises(IOError) { Oj.load_file(path) }
      assert_equal("#{doc_err.message}: #{path}", err.message)

      %i[object strict compat null custom rails wab].each do |mode|
        mode_err = assert_raises(IOError, mode.inspect) { Oj.load_file(path, mode: mode) }
        assert_equal("#{doc_err.message}: #{path}", mode_err.message)
      end
    end
  end

  LOAD_FILE_MODES = %i[object strict compat null custom rails wab].freeze

  # A directory can be opened but not read. The failed read was taken as the
  # end of the file, so nil was returned as for an empty file.
  def test_load_file_on_a_directory
    err = assert_raises(IOError) { Oj.load_file(__dir__) }
    assert_includes(err.message, __dir__)

    LOAD_FILE_MODES.each do |mode|
      assert_raises(IOError, mode.inspect) { Oj.load_file(__dir__, mode: mode) }
      assert_raises(IOError, mode.inspect) { Oj.load_file(__dir__, mode: mode, empty_string: false) }
    end
  end

  def test_load_file_modes
    json = %({"a":[1,2,{"b":true}],"c":null})
    Tempfile.create('file_test_modes.json') do |f|
      f.write(json)
      f.close

      LOAD_FILE_MODES.each do |mode|
        assert_equal(Oj.load(json, mode: mode), Oj.load_file(f.path, mode: mode), mode.inspect)
      end
    end
  end

  # The file was left open when an option raised before the parse started.
  def test_load_file_closes_the_file
    skip 'needs /dev/fd' unless File.directory?('/dev/fd')

    Dir.mktmpdir do |dir|
      good = File.join(dir, 'good.json')
      bad  = File.join(dir, 'bad.json')
      File.write(good, '[1,2,3]')
      File.write(bad, '[1,2,')

      before = Dir.children('/dev/fd').size
      50.times do
        assert_raises(TypeError) { Oj.load_file(good, mode: :strict, hash_class: 5) }
        assert_raises(Oj::ParseError) { Oj.load_file(bad, mode: :strict) }
        assert_raises(IOError) { Oj.load_file(good, mode: :strict) { |_doc| raise IOError.new('from the block') } }
        assert_equal([1, 2, 3], Oj.load_file(good, mode: :strict))
      end

      assert_equal(before, Dir.children('/dev/fd').size)
    end
  end

  # Close fd 0 in the child after loading Oj so the next open can reuse it.
  def test_load_file_when_fd_0_is_closed
    skip 'uses the x86_64 Linux close syscall on CRuby' unless RUBY_ENGINE == 'ruby' && RUBY_PLATFORM.start_with?('x86_64-linux')

    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, '123'), '{"a":1}')
      out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY, chdir: dir)
        require 'oj'
        syscall(3, 0)
        print Oj.load_file('123').inspect, ' ', File.open('123', &:fileno)
      RUBY
      assert_predicate(status, :success?, err)
      assert_equal("#{{ 'a' => 1 }.inspect} 0", out)
    end
  end

  def test_path_with_nul
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'nul.json')
      File.write(path, '[1]')
      assert_raises(ArgumentError) { Oj.load_file(path + "\0.txt") }
      assert_raises(ArgumentError) { Oj::Parser.new(:usual).file(path + "\0.txt") }

      out = File.join(dir, 'out.json')
      assert_raises(ArgumentError) { Oj.to_file(out + "\0.txt", [1], ignore: [String]) }
      refute_path_exists(out)
    end
  end

  def test_write_raising_in_to_json
    data = ['x' * 5000, RaisesInToJson.new]
    opts = { mode: :compat, use_to_json: true, create_id: 'raised' }
    Dir.mktmpdir do |dir|
      assert_raises(ArgumentError) { Oj.to_file(File.join(dir, 'raised.json'), data, opts) }
    end
    assert_raises(ArgumentError) { Oj.to_stream(StringIO.new, data, opts) }
  end

  def test_write_with_the_default_options_replaced
    opts = { mode: :compat, use_to_json: true }
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'replaced.json')
      Oj.default_options = { create_id: 'replaced' }
      assert_raises(IOError) { Oj.to_file(path, [ReplacesDefaults.new(true)], opts) }
      Oj.default_options = { create_id: 'replaced' }
      Oj.to_file(path, [ReplacesDefaults.new(false)], opts)
      assert_equal('[1]', File.read(path))
    end
    Oj.default_options = { create_id: 'replaced' }
    assert_raises(IOError) { Oj.to_stream(ReplacesDefaults.new(true), [1], opts) }
    Oj.default_options = { create_id: 'replaced' }
    Oj.to_stream(ReplacesDefaults.new(false), [1], opts)
  end

  def test_to_file_with_the_default_options_replaced_by_the_path
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'replaced.json')
      [{}, { create_id: nil }].each do |opts|
        Oj.default_options = { create_id: 'replaced' }
        Oj.to_file(PathReplacesDefaults.new(path), [1], opts)
        assert_equal('[1]', File.read(path))
      end
    end
  end

  def test_to_stream_without_an_object
    assert_raises(ArgumentError) { Oj.to_stream(StringIO.new) }
  end

  def test_to_file_without_an_object
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'missing.json')
      assert_raises(ArgumentError) { Oj.to_file(path) }
      refute_path_exists(path)
    end
  end

  def test_write_with_the_default_options_replaced_while_parsing
    raises = true
    Range.alias_method(:oj_test_begin, :begin)
    Range.define_method(:begin) do
      Oj.default_options = { create_id: nil }
      raise IOError.new('replaced the defaults') if raises

      oj_test_begin
    end
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'replaced.json')
      Oj.default_options = { create_id: 'replaced' }
      assert_raises(IOError) { Oj.to_file(path, [1], integer_range: (1..2)) }
      raises = false
      Oj.default_options = { create_id: 'replaced' }
      Oj.to_file(path, [1], integer_range: (1..2))
      assert_equal('[1]', File.read(path))
    end
    raises = true
    Oj.default_options = { create_id: 'replaced' }
    assert_raises(IOError) { Oj.to_stream(StringIO.new, [1], integer_range: (1..2)) }
    raises = false
    Oj.default_options = { create_id: 'replaced' }
    sio = StringIO.new
    Oj.to_stream(sio, [1], integer_range: (1..2))
    assert_equal('[1]', sio.string)
  ensure
    Range.remove_method(:begin)
    Range.alias_method(:begin, :oj_test_begin)
    Range.remove_method(:oj_test_begin)
  end

  def dump_and_load(obj, trace=false)
    filename = File.join(__dir__, 'file_test.json')
    File.open(filename, 'w') { |f|
      Oj.to_stream(f, obj, :indent => 2)
    }
    puts "\n*** file: '#{File.read(filename)}'" if trace
    loaded = Oj.load_file(filename)
    if obj.is_a?(Time) && loaded.is_a?(Time)
      assert_equal(obj.tv_sec, loaded.tv_sec)
      if obj.respond_to?(:tv_nsec)
        assert_equal(obj.tv_nsec, loaded.tv_nsec)
      else
        assert_equal(obj.tv_usec, loaded.tv_usec)
      end
      assert_equal(obj.utc?, loaded.utc?)
      assert_equal(obj.utc_offset, loaded.utc_offset)
    elsif obj.nil?
      assert_nil(loaded)
    else
      assert_equal(obj, loaded)
    end
    loaded
  end

end
