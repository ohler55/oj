#!/usr/bin/env ruby
# frozen_string_literal: true

$LOAD_PATH << __dir__

require 'tmpdir'
require 'helper'
require 'tempfile'

class DocTest < Minitest::Test
  def setup
    @default_options = Oj.default_options
    @json1 = %|{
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
  end

  def teardown
    Oj.default_options = @default_options
  end

  def test_nil
    json = %{null}
    Oj::Doc.open(json) do |doc|
      assert_equal(NilClass, doc.type)
      assert_nil(doc.fetch())
    end
  end

  def test_leaf_of_existing_path
    json = %{{"foo": 1, "fizz": true}}
    Oj::Doc.open(json) do |doc|
      %w(/foo/bar /fizz/bar).each do |path|
        assert_nil(doc.fetch(path))
        assert_equal(:default, doc.fetch(path, :default))
        refute(doc.exists?(path))
      end
    end
  end

  def test_true
    json = %{true}
    Oj::Doc.open(json) do |doc|
      assert_equal(TrueClass, doc.type)
      assert(doc.fetch())
    end
  end

  def test_false
    json = %{false}
    Oj::Doc.open(json) do |doc|
      assert_equal(FalseClass, doc.type)
      refute(doc.fetch())
    end
  end

  def test_string
    json = %{"a string"}
    Oj::Doc.open(json) do |doc|
      assert_equal(String, doc.type)
      assert_equal('a string', doc.fetch())
    end
  end

  def test_encoding
    json = %{"ぴーたー"}
    Oj::Doc.open(json) do |doc|
      assert_equal(String, doc.type)
      assert_equal('ぴーたー', doc.fetch())
    end
  end

  def test_encoding_escaped
    json = %{"\\u3074\\u30fc\\u305f\\u30fc"}
    Oj::Doc.open(json) do |doc|
      assert_equal(String, doc.type)
      assert_equal('ぴーたー', doc.fetch())
    end
  end

  def test_fixnum
    json = %{12345}
    Oj::Doc.open(json) do |doc|
      assert_equal(Integer, doc.type)
      assert_equal(12_345, doc.fetch())
    end
  end

  # An integer too large for the fast path is read from its digits. The fast
  # path kept adding digits and overflowed before the result was dropped.
  def test_big_integers
    [(2**54) - 1, 2**54, (2**63) - 1, 2**63, 2**64, 10**19, 10**60].each do |n|
      assert_equal([n, -n, n], Oj::Doc.open("[#{n},-#{n},+#{n}]") { |doc| doc.fetch })
      assert_equal(n, Oj::Doc.open(n.to_s) { |doc| doc.fetch })
      assert_equal(n.to_s, Oj::Doc.open(n.to_s) { |doc| doc.dump })
    end
  end

  def test_float
    json = %{12345.6789}
    Oj::Doc.open(json) do |doc|
      assert_equal(Float, doc.type)
      assert_in_delta(12_345.6789, doc.fetch())
    end
  end

  def test_float_exp
    json = %{12345.6789e7}
    Oj::Doc.open(json) do |doc|
      assert_equal(Float, doc.type)
      # assert_equal(12345.6789e7, doc.fetch())
      assert_equal(12_345.6789e7.to_i, doc.fetch().to_i)
    end
  end

  # read_num() only made a leaf a float when it saw a '.', so an exponent on an
  # integer mantissa was left to leaf_fixnum_value(), which stops reading at the
  # 'e' and dropped it.
  def test_exponent_on_an_integer_mantissa
    [['1e5', 100_000.0], ['1E5', 100_000.0], ['1e+5', 100_000.0], ['1e-5', 0.000_01],
     ['-1e5', -100_000.0], ['0e0', 0.0], ['12e2', 1200.0], ['1e0', 1.0]].each do |json, expected|
      Oj::Doc.open(json) do |doc|
        assert_equal(Float, doc.type, json)
        assert_in_delta(expected, doc.fetch, expected.abs / 1_000_000_000.0, json)
      end
      assert_in_delta(expected, Oj::Doc.open("[#{json}]") { |doc| doc.fetch }.first, expected.abs / 1_000_000_000.0, json)
    end

    assert_predicate(Oj::Doc.open('1e400') { |doc| doc.fetch }, :infinite?)
    assert_in_delta(0.0, Oj::Doc.open('1e-400') { |doc| doc.fetch })
  end

  # An exponent with no digits is not a number. Before it was taken as a fixnum
  # that ended at the 'e'.
  def test_exponent_without_digits
    ['1e', '1E', '1e+', '1e-'].each do |json|
      assert_raises(Oj::ParseError, json) { Oj::Doc.open(json) { |doc| doc.fetch } }
      assert_raises(Oj::ParseError, json) { Oj::Doc.open("[#{json}]") { |doc| doc.fetch } }
    end
  end

  # read_num() took any token that started like a number, and
  # leaf_float_value() handed what it collected to rb_cstr_to_dbl().
  def test_malformed_number
    ['-.', '0.0.0', '0.0e', '00.0x', '1.2.3.4', '1.5.', '1.0e+', '1.0E'].each do |json|
      assert_raises(Oj::ParseError, json) { Oj::Doc.open(json) { |doc| doc.fetch } }
      assert_raises(Oj::ParseError, json) { Oj::Doc.open("[#{json}]") { |doc| doc.fetch } }
      assert_raises(Oj::ParseError, json) { Oj::Doc.open(%({"a":#{json}})) { |doc| doc.fetch } }
    end
  end

  # An element of an array or a member of an object is terminated where it
  # ends. The top level value has no closing delimiter to be terminated on, so
  # the leaf for a number ran to the end of the document.
  def test_top_level_number_is_terminated
    Oj::Doc.open('1.5 // comment') { |doc| assert_in_delta(1.5, doc.fetch) }
    Oj::Doc.open('1.5/* comment */') { |doc| assert_in_delta(1.5, doc.fetch) }
    Oj::Doc.open('1.5 ') { |doc| assert_in_delta(1.5, doc.fetch) }
    Oj::Doc.open('1.5') { |doc| assert_in_delta(1.5, doc.fetch) }
  end

  def test_array_empty
    json = %{[]}
    Oj::Doc.open(json) do |doc|
      assert_equal(Array, doc.type)
      assert_empty(doc.fetch())
    end
  end

  def test_array
    json = %{[true,false]}
    Oj::Doc.open(json) do |doc|
      assert_equal(Array, doc.type)
      assert_equal([true, false], doc.fetch())
    end
  end

  def test_hash_empty
    json = %{{}}
    Oj::Doc.open(json) do |doc|
      assert_equal(Hash, doc.type)
      assert_empty(doc.fetch())
    end
  end

  def test_hash
    json = %{{"one":true,"two":false}}
    Oj::Doc.open(json) do |doc|
      assert_equal(Hash, doc.type)
      assert_equal({'one' => true, 'two' => false}, doc.fetch())
    end
  end

  # move() and where?()
  def test_move_hash
    json = %{{"one":{"two":false}}}
    Oj::Doc.open(json) do |doc|
      doc.move('/one')
      assert_equal('/one', doc.where?)
      doc.move('/one/two')
      assert_equal('/one/two', doc.where?)
    end
  end

  def test_move_array
    json = %{[1,[2,true]]}
    Oj::Doc.open(json) do |doc|
      doc.move('/1')
      assert_equal('/1', doc.where?)
      doc.move('/2/1')
      assert_equal('/2/1', doc.where?)
    end
  end

  def test_move
    Oj::Doc.open(@json1) do |doc|
      [
        '/',
        '/array',
        '/boolean',
        '/array/1/hash/h2/a/3',
      ].each do |p|
        doc.move(p)
        assert_equal(p, doc.where?)
      end
      begin
        doc.move('/array/x')
      rescue Exception
        assert_equal('/', doc.where?)
        assert(true)
      end
    end
  end

  # The path is as long as the keys, so it can be larger than the machine stack
  # of a thread.
  def test_where_with_a_long_key_in_a_thread
    key = 'k/' * (2 * 1024 * 1024)
    escaped = key.gsub('/', '\/')
    path = Thread.new {
      Oj::Doc.open(%|{"a":{"#{key}":1}}|) do |doc|
        doc.move("/a/#{escaped}")
        doc.where
      end
    }.value
    assert_equal("/a/#{escaped}", path)
  end

  def test_move_slash
    Oj::Doc.open(%|{"top":{"a/b":3}}|) do |doc|
      doc.move('top/a\/b')
      assert_equal('/top/a\/b', doc.where?)
    end
  end

  def test_fetch_slash
    Oj::Doc.open(%|{"a/b":3}|) do |doc|
      x = doc.fetch('a\/b')
      assert_equal(3, x)
    end
  end

  def test_move_relative
    Oj::Doc.open(@json1) do |doc|
      [
        ['/', 'array', '/array'],
        ['/array', '1/num', '/array/1/num'],
        ['/array/1/hash', 'h2/a', '/array/1/hash/h2/a'],
        ['/array/1', 'hash/h2/a/2', '/array/1/hash/h2/a/2'],
        ['/array/1/hash', '../string', '/array/1/string'],
        ['/array/1/hash', '..', '/array/1'],
      ].each do |start, path, where|
        doc.move(start)
        doc.move(path)
        assert_equal(where, doc.where?)
      end
    end
  end

  def test_move_relative_up_not_found
    Oj::Doc.open(@json1) do |doc|
      [
        ['/array/1/hash', '../zz'],
        ['/array/1/hash/h2', '../../zz'],
        ['/array/1', 'hash/../zz'],
        ['/', 'array/../zz'],
      ].each do |start, path|
        doc.move(start)
        value = doc.fetch
        assert_raises(ArgumentError) { doc.move(path) }
        assert_equal(start, doc.where?)
        assert_equal(value, doc.fetch)
      end
    end
  end

  def test_type
    Oj::Doc.open(@json1) do |doc|
      [
        ['/', Hash],
        ['/array', Array],
        ['/array/1', Hash],
        ['/array/1/num', Integer],
        ['/array/1/string', String],
        ['/array/1/hash/h2/a', Array],
        ['/array/1/hash/../num', Integer],
        ['/array/1/hash/../..', Array],
      ].each do |path, type|
        assert_equal(type, doc.type(path))
      end
    end
  end

  def test_local_key
    Oj::Doc.open(@json1) do |doc|
      [
        ['/', nil],
        ['/array', 'array'],
        ['/array/1', 1],
        ['/array/1/num', 'num'],
        ['/array/1/string', 'string'],
        ['/array/1/hash/h2/a', 'a'],
        ['/array/1/hash/../num', 'num'],
        ['/array/1/hash/..', 1],
        ['/array/1/hash/../..', 'array'],
      ].each do |path, key|
        doc.move(path)
        if key.nil?
          assert_nil(doc.local_key())
        else
          assert_equal(key, doc.local_key())
        end
      end
    end
  end

  def test_fetch_move
    Oj::Doc.open(@json1) do |doc|
      [
        ['/array/1/num', 3],
        ['/array/1/string', 'message'],
        ['/array/1/hash/h2/a', [1, 2, 3]],
        ['/array/1/hash/../num', 3],
        ['/array/1/hash/..', {'num' => 3, 'string' => 'message', 'hash' => {'h2' => {'a' => [1, 2, 3]}}}],
        ['/array/1/hash/../..', [{'num' => 3, 'string' => 'message', 'hash' => {'h2' => {'a' => [1, 2, 3]}}}]],
        ['/array/1', {'num' => 3, 'string' => 'message', 'hash' => {'h2' => {'a' => [1, 2, 3]}}}],
        ['/array', [{'num' => 3, 'string' => 'message', 'hash' => {'h2' => {'a' => [1, 2, 3]}}}]],
        ['/', {'array' => [{'num' => 3, 'string' => 'message', 'hash' => {'h2' => {'a' => [1, 2, 3]}}}], 'boolean' => true}],
      ].each do |path, val|
        doc.move(path)
        assert_equal(val, doc.fetch())
      end
    end
  end

  def test_fetch_path
    Oj::Doc.open(@json1) do |doc|
      [
        ['/array/1/num', 3],
        ['/array/1/string', 'message'],
        ['/array/1/hash/h2/a', [1, 2, 3]],
        ['/array/1/hash/../num', 3],
        ['/array/1/hash/..', {'num' => 3, 'string' => 'message', 'hash' => {'h2' => {'a' => [1, 2, 3]}}}],
        ['/array/1/hash/../..', [{'num' => 3, 'string' => 'message', 'hash' => {'h2' => {'a' => [1, 2, 3]}}}]],
        ['/array/1', {'num' => 3, 'string' => 'message', 'hash' => {'h2' => {'a' => [1, 2, 3]}}}],
        ['/array', [{'num' => 3, 'string' => 'message', 'hash' => {'h2' => {'a' => [1, 2, 3]}}}]],
        ['/', {'array' => [{'num' => 3, 'string' => 'message', 'hash' => {'h2' => {'a' => [1, 2, 3]}}}], 'boolean' => true}],
        ['/nothing', nil],
        ['/array/10', nil],
      ].each do |path, val|
        if val.nil?
          assert_nil(doc.fetch(path))
        else
          assert_equal(val, doc.fetch(path))
        end
      end
    end
    # verify empty hash and arrays return nil when a member is requested
    Oj::Doc.open('{}') do |doc|
      assert_nil(doc.fetch('/x'))
      assert_nil(doc.fetch('/0'))
    end
    Oj::Doc.open('[]') do |doc|
      assert_nil(doc.fetch('/x'))
      assert_nil(doc.fetch('/0'))
    end
  end

  def test_move_fetch_path
    Oj::Doc.open(@json1) do |doc|
      [
        ['/array/1', 'num', 3],
        ['/array/1', 'string', 'message'],
        ['/array/1/hash', 'h2/a', [1, 2, 3]],
      ].each do |path, fetch_path, val|
        doc.move(path)
        assert_equal(val, doc.fetch(fetch_path))
      end
    end
  end

  def test_exists
    Oj::Doc.open(@json1) do |doc|
      [
        ['/array/1', true],
        ['/array/1', true],
        ['/array/1/hash', true],
        ['/array/1/dash', false],
        ['/array/3', false],
        ['/nothing', false],
      ].each do |path, val|
        assert_equal(val, doc.exists?(path), "failed for #{path.inspect}")
      end
    end
  end

  # An array index in a path wrapped when it did not fit in an int, so
  # /4294967298 gave the second element. It is past the end of the array like
  # any other index that is too large.
  def test_array_index_too_large
    Oj::Doc.open('[[1],[2],[3]]') do |doc|
      ['999', '4294967297', '4294967298', '18446744073709551618', '9' * 30, '9' * 300].each do |index|
        path = "/#{index}"

        assert_nil(doc.fetch(path), path)
        assert_equal(:default, doc.fetch(path, :default), path)
        assert_nil(doc.fetch("#{path}/1"), path)
        refute(doc.exists?(path), path)
        assert_nil(doc.type(path), path)
        assert_nil(doc.dump(path), path)
        assert_raises(ArgumentError, path) { doc.move(path) }
        assert_raises(ArgumentError, path) { doc.move("#{path}/1") }
        assert_equal('/', doc.where, path)
        assert_nil(doc.local_key, path)
        doc.each_child(path) { |_d| flunk("no child expected for #{path}") }
        doc.each_leaf(path) { |_d| flunk("no leaf expected for #{path}") }
        doc.each_value(path) { |_v| flunk("no value expected for #{path}") }
      end
      assert_equal([3], doc.fetch('/3'))
      assert_equal(3, doc.fetch('/0000000000000000000000000000003/1'))
    end
  end

  def test_home
    Oj::Doc.open(@json1) do |doc|
      doc.move('/array/1/num')
      doc.home()
      assert_equal('/', doc.where?)
    end
  end

  def test_each_value_root
    Oj::Doc.open(@json1) do |doc|
      values = []
      doc.each_value() { |v| values << v.to_s }
      assert_equal(['1', '2', '3', '3', 'message', 'true'], values.sort)
    end
  end

  def test_each_value_move
    Oj::Doc.open(@json1) do |doc|
      doc.move('/array/1/hash')
      values = []
      doc.each_value() { |v| values << v.to_s }
      assert_equal(['1', '2', '3'], values.sort)
    end
  end

  def test_each_value_path
    Oj::Doc.open(@json1) do |doc|
      values = []
      doc.each_value('/array/1/hash') { |v| values << v.to_s }
      assert_equal(['1', '2', '3'], values.sort)
    end
  end

  def test_each_child_move
    Oj::Doc.open(@json1) do |doc|
      locations = []
      doc.move('/array/1/hash/h2/a')
      doc.each_child() { |d| locations << d.where? }
      assert_equal(['/array/1/hash/h2/a/1', '/array/1/hash/h2/a/2', '/array/1/hash/h2/a/3'], locations)
      locations = []
      doc.move('/array/1')
      doc.each_child() { |d| locations << d.where? }
      assert_equal(['/array/1/num', '/array/1/string', '/array/1/hash'], locations)
    end
  end

  def test_each_child_path
    Oj::Doc.open(@json1) do |doc|
      locations = []
      doc.each_child('/array/1/hash/h2/a') { |d| locations << d.where? }
      assert_equal(['/array/1/hash/h2/a/1', '/array/1/hash/h2/a/2', '/array/1/hash/h2/a/3'], locations)
      locations = []
      doc.each_child('/array/1') { |d| locations << d.where? }
      assert_equal(['/array/1/num', '/array/1/string', '/array/1/hash'], locations)
    end
  end

  def test_nested_each_child
    h = {}
    Oj::Doc.open('{"a":1,"c":[2],"d":3}') do |doc|
      doc.each_child('/') do |child|
        h[child.path] = child.fetch
        child.each_child do |grandchild|
          h[grandchild.path] = grandchild.fetch
        end
      end
    end
    assert_equal({'/a'=>1, '/c'=>[2], '/c/1'=>2, '/d'=>3}, h)
  end

  def test_size
    Oj::Doc.open('[1,2,3]') do |doc|
      assert_equal(4, doc.size)
    end
    Oj::Doc.open('{"a":[1,2,3]}') do |doc|
      assert_equal(5, doc.size)
    end
  end

  def test_open_file
    filename = File.join(__dir__, 'open_file_test.json')
    File.write(filename, '{"a":[1,2,3]}')
    Oj::Doc.open_file(filename) do |doc|
      assert_equal(5, doc.size)
    end
  end

  def test_open_close
    json = %{{"a":[1,2,3]}}
    doc = Oj::Doc.open(json)
    assert_equal(Oj::Doc, doc.class)
    assert_equal(5, doc.size)
    assert_equal('/', doc.where?)
    doc.move('a/1')
    doc.home()
    assert_equal(2, doc.fetch('/a/2'))
    assert_equal(2, doc.fetch('a/2'))
    doc.close()
    begin
      doc.home()
    rescue Exception
      assert(true)
    end
  end

  def test_file_open_close
    filename = File.join(__dir__, 'open_file_test.json')
    File.write(filename, '{"a":[1,2,3]}')
    doc = Oj::Doc.open_file(filename)
    assert_equal(Oj::Doc, doc.class)
    assert_equal(5, doc.size)
    assert_equal('/', doc.where?)
    doc.move('a/1')
    doc.home()
    assert_equal(2, doc.fetch('/a/2'))
    assert_equal(2, doc.fetch('a/2'))
    doc.close()
    begin
      doc.home()
    rescue Exception
      assert(true)
    end
  end

  # A file must be read in binary mode. A text mode read on Windows translates
  # CRLF into LF so fewer bytes are read than the size of the file.
  def test_file_open_crlf
    filename = File.join(__dir__, 'open_file_crlf_test.json')
    File.binwrite(filename, %({\r\n"a":[1,2,3]\r\n}))
    begin
      Oj::Doc.open_file(filename) do |doc|
        assert_equal({'a' => [1, 2, 3]}, doc.fetch())
      end
    ensure
      File.delete(filename) if File.exist?(filename)
    end
  end

  def test_close_in_block
    assert_equal(2, Oj::Doc.open('[1,2,3]') { |doc| v = doc.fetch('/2'); doc.close; v })
    assert_raises(ArgumentError) { Oj::Doc.open('[1]') { |doc| doc.close; raise ArgumentError } }

    Tempfile.create(['close_in_block', '.json']) do |f|
      f.write('{"a":[1,2,3]}')
      f.flush
      assert_equal(:closed, Oj::Doc.open_file(f.path) { |doc| doc.close; :closed })
    end
  end

  def test_open_file_fifo
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'fifo')
      begin
        File.mkfifo(path)
      rescue NotImplementedError
        skip 'needs File.mkfifo'
      end
      File.open(path, File::RDONLY | File::NONBLOCK) do
        File.open(path, File::WRONLY) do
          e = assert_raises(Oj::LoadError) { Oj::Doc.open_file(path) }
          assert_match(/size/, e.message)
        end
      end
    end
  end

  # A directory can be opened but not read as a document. The size of a
  # directory is not a file size so reading it must fail with a sane error
  # instead of attempting an enormous allocation.
  def test_open_file_directory
    Dir.mktmpdir do |dir|
      assert_raises(IOError) { Oj::Doc.open_file(dir) }
    end
  end

  # Failing to open a directory must not leak the file descriptor of the
  # failed open.
  def test_open_file_directory_no_leak
    skip 'needs /proc/self/fd' unless File.directory?('/proc/self/fd')

    Dir.mktmpdir do |tmp|
      dir = File.realpath(tmp)
      dir_fds = lambda do
        Dir.children('/proc/self/fd').count do |fd|
          File.readlink("/proc/self/fd/#{fd}") == dir
        rescue SystemCallError
          false
        end
      end
      fds = dir_fds.call
      10.times { assert_raises(IOError) { Oj::Doc.open_file(dir) } }
      assert_equal(fds, dir_fds.call)
    end
  end

  # /dev/null is not a directory and must keep the behavior it had before
  # the directory fix: it is read as an empty document. On the base commit
  # (22aabad) it returned a document with a size of 1, the same as an empty
  # regular file.
  def test_open_file_dev_null
    skip 'needs /dev/null' unless File.exist?('/dev/null')

    doc = Oj::Doc.open_file('/dev/null')
    assert_equal(1, doc.size)
    doc.close
  end

  def test_path_with_nul
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'nul.json')
      File.write(path, '[1]')
      assert_raises(ArgumentError) { Oj::Doc.open_file(path + "\0.txt") }

      out = File.join(dir, 'out.json')
      Oj::Doc.open('[1]') do |doc|
        assert_raises(ArgumentError) { doc.dump(nil, out + "\0.txt") }
      end
      refute_path_exists(out)
    end
  end

  def test_open_no_close
    json = %{{"a":[1,2,3]}}
    doc = Oj::Doc.open(json)
    assert_equal(Oj::Doc, doc.class)
    assert_equal(5, doc.size)
    assert_equal('/', doc.where?)
    doc.move('a/1')
    doc.home()
    assert_equal(2, doc.fetch('/a/2'))
    assert_equal(2, doc.fetch('a/2'))
    GC.start
    # a print statement confirms close is called
  end

  def test_size_after_close
    doc = Oj::Doc.open('[1,2,3]')
    doc.close
    assert_raises(IOError) { doc.size }
  end

  def test_close_in_path_to_str
    closer = Class.new do
      def initialize(doc, path)
        @doc = doc
        @path = path
      end

      def to_str
        @doc.close
        @path
      end
    end
    [:type, :fetch, :exists?, :move, :each_child, :each_leaf, :each_value, :dump].each do |m|
      doc = Oj::Doc.open('{"a":[1,2,{"b":3}]}')
      assert_raises(IOError, m.inspect) { doc.send(m, closer.new(doc, '/a')) { |_d| nil } }
    end
  end

  def test_dump_filename_to_str_changes_path
    key = 'k' * 2000
    json = %({"a":{"#{key}":1}})
    Dir.mktmpdir do |dir|
      out = File.join(dir, 'out.json')
      path = +"/a/#{key}"
      filename = Object.new
      filename.define_singleton_method(:to_str) do
        path.clear
        out
      end
      doc = Oj::Doc.open(json)
      doc.dump(path, filename)
      doc.close
      assert_equal(json, File.read(out).chomp)
    end
  end

  def test_dump
    Oj::Doc.open('[1,[2,3]]') do |doc|
      assert_equal('[1,[2,3]]', doc.dump())
    end
    Oj::Doc.open('[1,[2,3]]') do |doc|
      assert_equal('[2,3]', doc.dump('/2'))
    end
  end

  # Each failure below comes after the output has grown past the stack buffer.
  # Nothing is kept alive so that a leak checker sees the buffer as lost.
  def test_dump_raise_frees_output
    json = %([#{(1..20_000).to_a.join(',')},"\xED\xA0\x80"])
    Oj.default_options = { escape_mode: :ascii }
    Dir.mktmpdir do |dir|
      out = File.join(dir, 'out.json')
      Oj::Doc.open(json) do |doc|
        assert_raises(EncodingError) { doc.dump }
        assert_raises(EncodingError) { doc.dump(nil, out) }
      end
      refute_path_exists(out)
    end
  end

  def test_dump_open_failure_frees_output
    json = "[#{(1..20_000).to_a.join(',')}]"
    Dir.mktmpdir do |dir|
      Oj::Doc.open(json) do |doc|
        assert_raises(IOError) { doc.dump(nil, File.join(dir, 'missing', 'out.json')) }
      end
    end
  end

  def test_dump_write_failure_closes_file
    skip 'needs /dev/full and /proc/self/fd' unless File.writable?('/dev/full') && File.directory?('/proc/self/fd')

    dev_full_fds = lambda do
      Dir.children('/proc/self/fd').count do |fd|
        File.readlink("/proc/self/fd/#{fd}") == '/dev/full'
      rescue SystemCallError
        false
      end
    end
    json = "[#{(1..20_000).to_a.join(',')}]"
    Oj::Doc.open(json) do |doc|
      fds = dev_full_fds.call
      3.times do
        e = assert_raises(IOError) { doc.dump(nil, '/dev/full') }
        assert_includes(e.message, Errno::ENOSPC.new.message)
      end
      assert_equal(fds, dev_full_fds.call)
    end
  end

  def test_dump_negative_indent
    json = ('[' * 1000) + %("#{'x' * 2200}") + (']' * 1000)
    Oj.default_options = { indent: -1 }
    Oj::Doc.open(json) do |doc|
      assert_equal(json, doc.dump)
    end
  end

  def test_each_leaf
    results = Oj::Doc.open('[1,[2,3]]') do |doc|
      h = {}
      doc.each_leaf() { |d| h[d.where?] = d.fetch() }
      h
    end
    assert_equal({'/1' => 1, '/2/1' => 2, '/2/2' => 3}, results)
  end

  def test_each_leaf_hash
    results = Oj::Doc.open('{"a":{"x":2},"b":{"y":4}}') do |doc|
      h = {}
      doc.each_leaf() { |d| h[d.where?] = d.fetch() }
      h
    end
    assert_equal({'/a/x' => 2, '/b/y' => 4}, results)
  end

  def test_each_leaf_block_moves_the_doc
    json = '{"a":{"b":1,"c":2},"x":3,"d":[[[[[4]]]]]}'
    expected = [['/a/b', 1], ['/a/c', 2], ['/x', 3], ['/d/1/1/1/1/1', 4]]
    [->(d) { d.home }, ->(d) { d.move('/x') }, ->(d) { d.move('..') }].each do |move|
      leaves = Oj::Doc.open(json) do |doc|
        seen = []
        doc.each_leaf do |d|
          seen << [d.where?, d.fetch]
          move.call(d)
        end
        seen
      end
      assert_equal(expected, leaves)
    end
  end

  def test_each_leaf_path_keeps_where
    Oj::Doc.open('{"a":{"b":1,"c":2},"x":3}') do |doc|
      doc.each_leaf('/a') {}
      assert_equal('/', doc.where?)
      doc.move('/a/b')
      doc.each_leaf('/x') {}
      assert_equal('/a/b', doc.where?)
      doc.each_leaf('/a/z') {}
      assert_equal('/a/b', doc.where?)
    end
  end

  def test_doc_empty
    result = Oj::Doc.open('') { |doc| doc.each_child {} }
    assert_nil(result)
  end

  # A JSON document with no root such as an empty, whitespace only, or comment
  # only document has no leaf to navigate to. The Doc API should report the
  # empty document instead of dereferencing the missing root.
  NO_ROOT_JSON = [
    '', ' ', "\t\r\n ", '// comment', "// comment\n", '/* comment */',
    "\xEF\xBB\xBF", "\0", "\xEF\xBB\xBF\0"
  ].freeze

  def test_no_root_doc
    NO_ROOT_JSON.each do |json|
      Oj::Doc.open(json) do |doc|
        assert_equal('/', doc.where?)
        assert_equal('/', doc.home)
        assert_nil(doc.local_key)
        assert_nil(doc.type)
        assert_nil(doc.fetch)
        assert_nil(doc.dump)
        refute(doc.exists?('/1'))
        assert_raises(ArgumentError) { doc.move('/1') }

        leaves = []
        doc.each_leaf { |d| leaves << d.where? }
        assert_empty(leaves)

        children = []
        doc.each_child { |d| children << d.where? }
        assert_empty(children)

        values = []
        doc.each_value { |v| values << v }
        assert_empty(values)
      end
    end
  end

  def test_no_root_doc_file
    NO_ROOT_JSON.each do |json|
      filename = File.join(__dir__, 'no_root.json')
      File.binwrite(filename, json)
      begin
        Oj::Doc.open_file(filename) do |doc|
          assert_equal('/', doc.where?)
          assert_nil(doc.local_key)
          assert_nil(doc.fetch)
          doc.each_leaf { |_d| flunk('no leaf expected') }
        end
      ensure
        File.delete(filename) if File.exist?(filename)
      end
    end
  end

  # A no root Doc that is not opened with a block stays alive and must survive a
  # GC mark and compaction of its missing root.
  def test_no_root_doc_gc
    docs = NO_ROOT_JSON.map { |json| Oj::Doc.open(json) }
    GC.start
    GC.compact if GC.respond_to?(:compact)
    docs.each do |doc|
      assert_nil(doc.local_key)
      doc.close
    end
  end

  # The GC marks an open Doc on the stack of whichever Thread or Fiber is
  # running, which is much smaller than the stack of the main thread. Nesting
  # that could not be marked there must be refused when the Doc is parsed.
  def test_too_deeply_nested
    depth = 25_000
    arrays = ('[' * depth) + (']' * depth)
    hashes = %|#{'{"a":' * depth}1#{'}' * depth}|
    [arrays, hashes].each do |json|
      assert_raises(SystemStackError) { Oj::Doc.open(json) { |doc| doc.size } }
    end
  end

  def test_nested_gc_in_fiber_and_thread
    depth = 100
    Oj::Doc.open(('[' * depth) + (']' * depth)) do |doc|
      Fiber.new { GC.start }.resume
      Thread.new { GC.start }.join
      assert_equal(depth, doc.size)
    end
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
    results = Oj::Doc.open(json) do |doc|
      h = {}
      doc.each_leaf() { |d| h[d.where?] = d.fetch() }
      h
    end
    assert_equal({'/x' => true, '/y' => 58, '/z/1' => 1, '/z/2' => 2, '/z/3' => 3}, results)
  end

  # A line comment may end on the last byte of the document. Scanning it must
  # stop on the null terminator instead of reading the byte after the buffer.
  def test_comment_at_end
    ['//', '// comment', '[1,2] // comment'].each do |json|
      Oj::Doc.open(json) { |doc| doc.fetch() }
    end
    assert_equal([1, 2], Oj::Doc.open('[1,2] // comment') { |doc| doc.fetch() })
  end

  def test_comment_not_terminated
    ['/*', '/* comment', '[/* comment', '{"a":1} /* comment', '[1,2] /* comment'].each do |json|
      assert_raises(Oj::ParseError, json) { Oj::Doc.open(json) { |doc| doc.fetch() } }
    end
  end

  def test_malformed_sign_and_integer_tokens
    tokens = [
      '-Infinity', '+Infinity', 'Infinity', 'NaN', '-NaN', '+NaN',
      '-', '+', '--1', '+-1', '-x', '+x', '1x', '0x1', '1_0',
      '-e5', '+e5', '+.', '-.', '-.e5', '+.e5', '.5'
    ]
    tokens.each do |tok|
      [tok, "[#{tok}]", %({"a":#{tok}})].each do |json|
        assert_raises(Oj::ParseError, json) { Oj::Doc.open(json) { |doc| doc.fetch } }
        assert_raises(Oj::ParseError, json) { Oj::Doc.open(json) }
        assert_raises(Oj::ParseError, json) { Oj::Doc.parse(json) { |doc| doc.fetch } }
        assert_raises(Oj::ParseError, json) { Oj::Doc.parse(json) }
      end
    end

    ['-Infinity', '-', '1x', '+.', '-.e5', '.5'].each do |tok|
      Tempfile.create(['doc_malformed_num', '.json']) do |f|
        f.binmode
        f.write(tok)
        f.flush
        assert_raises(Oj::ParseError, tok) { Oj::Doc.open_file(f.path) { |doc| doc.fetch } }
        assert_raises(Oj::ParseError, tok) { Oj::Doc.open_file(f.path) }
      end
    end
  end

  def test_one_sided_decimal_tokens
    ruby_34_or_later = Gem::Version.new(RUBY_VERSION) >= Gem::Version.new('3.4.0')
    leading_dot = [
      ['-.5', -0.5],
      ['+.5', 0.5],
      ['-.5e2', -50.0],
      ['+.5e2', 50.0],
      ['-.0', -0.0],
      ['+.0', 0.0],
    ]
    trailing_dot = [
      ['1.', 1.0],
      ['0.', 0.0],
      ['-1.', -1.0],
      ['+1.', 1.0],
      ['-0.', -0.0],
      ['1.e5', 100_000.0],
      ['-1.e5', -100_000.0],
      ['0.E-1', 0.0],
    ]

    check_doc = lambda do |doc, json, expected, check_fetch|
      assert_equal(json, doc.dump, json)
      assert_equal(expected, doc.fetch, json) if check_fetch
    end

    [
      [leading_dot, true],
      [trailing_dot, ruby_34_or_later],
    ].each do |cases, check_fetch|
      cases.each do |tok, expected|
        [
          [tok, expected],
          ["[#{tok}]", [expected]],
          [%({"a":#{tok}}), { 'a' => expected }],
        ].each do |json, exp|
          Oj::Doc.open(json) do |doc|
            assert_equal(Float, doc.type, json) if json == tok
            check_doc.call(doc, json, exp, check_fetch)
          end
          doc = Oj::Doc.open(json)
          begin
            check_doc.call(doc, json, exp, check_fetch)
          ensure
            doc.close
          end
          Oj::Doc.parse(json) { |d| check_doc.call(d, json, exp, check_fetch) }
          doc = Oj::Doc.parse(json)
          begin
            check_doc.call(doc, json, exp, check_fetch)
          ensure
            doc.close
          end
        end
      end
    end

    [
      ['1.', 1.0, ruby_34_or_later],
      ['-.5', -0.5, true],
      ['+.5', 0.5, true],
    ].each do |tok, expected, check_fetch|
      Tempfile.create(['doc_decimal_num', '.json']) do |f|
        f.binmode
        f.write(tok)
        f.flush
        Oj::Doc.open_file(f.path) do |doc|
          assert_equal(Float, doc.type, tok)
          check_doc.call(doc, tok, expected, check_fetch)
        end
        doc = Oj::Doc.open_file(f.path)
        begin
          assert_equal(Float, doc.type, tok)
          check_doc.call(doc, tok, expected, check_fetch)
        ensure
          doc.close
        end
      end
    end
  end

  def test_trailing_garbage
    inputs = [
      '{"a":1}xyz', '[1,2]xyz', '"abc"xyz', '1.5 x', '1 2',
      '1,2', '1]', '1}', 'truefalse', 'truex', 'falsex', 'nullx',
      '{"a":1}{"b":2}', '{"a":1} /x', "{\"a\":1}\0xyz"
    ]
    inputs.each do |json|
      assert_raises(Oj::ParseError, json.inspect) { Oj::Doc.open(json) { |doc| doc.fetch } }
      assert_raises(Oj::ParseError, json.inspect) { Oj::Doc.open(json) }
      assert_raises(Oj::ParseError, json.inspect) { Oj::Doc.parse(json) { |doc| doc.fetch } }
      assert_raises(Oj::ParseError, json.inspect) { Oj::Doc.parse(json) }
      Tempfile.create(['doc_trailing', '.json']) do |f|
        f.binmode
        f.write(json)
        f.flush
        assert_raises(Oj::ParseError, json.inspect) { Oj::Doc.open_file(f.path) { |doc| doc.fetch } }
      end
    end

    [
      ['{"a":1}   ' + "\n\t ", { 'a' => 1 }],
      ['{"a":1} // comment', { 'a' => 1 }],
      ['{"a":1} /* c */', { 'a' => 1 }],
      ['1 // c', 1],
      ['1/*c*/', 1],
      ['true // c', true],
    ].each do |json, expected|
      assert_equal(expected, Oj::Doc.open(json) { |doc| doc.fetch }, json)
    end
  end

  def test_trailing_nul_padding
    cases = [
      ["{\"a\":1}\0", { 'a' => 1 }],
      ["1\0", 1],
      ["true\0", true],
      ["\"a\"\0", 'a'],
      [['{"a":1}'].pack('a16'), { 'a' => 1 }],
      ["{\"a\":1} \0\0", { 'a' => 1 }],
    ]
    cases.each do |json, expected|
      assert_equal(expected, Oj::Doc.open(json) { |doc| doc.fetch }, json.inspect)
      doc = Oj::Doc.open(json)
      begin
        assert_equal(expected, doc.fetch, json.inspect)
      ensure
        doc.close
      end
      assert_equal(expected, Oj::Doc.parse(json) { |d| d.fetch }, json.inspect)
      doc = Oj::Doc.parse(json)
      begin
        assert_equal(expected, doc.fetch, json.inspect)
      ensure
        doc.close
      end
      Tempfile.create(['doc_nul_pad', '.json']) do |f|
        f.binmode
        f.write(json)
        f.flush
        assert_equal(expected, Oj::Doc.open_file(f.path) { |d| d.fetch }, json.inspect)
        doc = Oj::Doc.open_file(f.path)
        begin
          assert_equal(expected, doc.fetch, json.inspect)
        ensure
          doc.close
        end
      end
    end
  end

  def test_invalid_root_and_raw_nul
    inputs = [
      '#', 'xyz', 'Infinity', 'NaN', '.5', '}', ']', ',', ':',
      "\0{\"a\":1}", "\xEF", "\xEF\xBB",
      "\xEF\xBB\xBF\xEF\xBB\xBF{\"a\":1}",
      "// comment\0xyz", "\"x\0y\"", "{\"a\":\"x\0y\"}", "{\"a\0b\":1}",
      "[1\0]", "{\"a\":1\0}"
    ]
    inputs.each do |json|
      assert_raises(Oj::ParseError, json.inspect) { Oj::Doc.open(json) { |doc| doc.fetch } }
      assert_raises(Oj::ParseError, json.inspect) { Oj::Doc.open(json) }
      assert_raises(Oj::ParseError, json.inspect) { Oj::Doc.parse(json) }
      Tempfile.create(['doc_invalid_root', '.json']) do |f|
        f.binmode
        f.write(json)
        f.flush
        assert_raises(Oj::ParseError, json.inspect) { Oj::Doc.open_file(f.path) { |doc| doc.fetch } }
      end
    end

    # Raw NUL inside a string/key must report NULL byte in string (distinct from unterminated string).
    ["\"x\0y\"", "{\"a\":\"x\0y\"}", "{\"a\0b\":1}"].each do |json|
      e = assert_raises(Oj::ParseError, json.inspect) { Oj::Doc.open(json) { |doc| doc.fetch } }
      assert_includes(e.message, 'NULL byte in string', json.inspect)
    end
    e = assert_raises(Oj::ParseError) { Oj::Doc.open('"unterminated') { |doc| doc.fetch } }
    assert_includes(e.message, 'quoted string not terminated')
  end

  def test_escaped_nul_in_strings_and_keys
    [
      ['"x\\u0000y"', "x\0y"],
      ['"\\u0000"', "\0"],
      ['"\\u0000\\u0000"', "\0\0"],
      ['"\\u0000x"', "\0x"],
      ['"x\\u0000"', "x\0"],
    ].each do |json, expected|
      Oj::Doc.open(json) do |doc|
        assert_equal(json, doc.dump)
        assert_equal(expected, doc.fetch)
        assert_equal(json, doc.dump)
      end
    end

    json = '{"a\\u0000b":"x\\u0000y","a":"only_a","c\\u0000/d":{"\\u0000":["\\u0000\\u0000"]}}'
    expected = { "a\0b" => "x\0y", 'a' => 'only_a', "c\0/d" => { "\0" => ["\0\0"] } }

    check_doc = lambda do |doc|
      assert_equal(json, doc.dump)
      assert_equal(expected, doc.fetch('/'))
      assert_equal(json, doc.dump)
      assert_equal('only_a', doc.fetch('/a'))
      assert_equal("x\0y", doc.fetch("/a\0b"))
      assert(doc.exists?('/a'))
      assert(doc.exists?("/a\0b"))
      refute(doc.exists?("/a\0"))
      assert_equal(String, doc.type("/a\0b"))

      doc.move("/a\0b")
      assert_equal("a\0b", doc.local_key)
      assert_equal("/a\0b", doc.where)
      assert_equal("x\0y", doc.fetch)

      doc.move("/c\0\\/d/\0/1")
      assert_equal("/c\0\\/d/\0/1", doc.where)
      assert_equal("\0\0", doc.fetch)
      assert_equal('"\\u0000\\u0000"', doc.dump)

      leaves = {}
      doc.each_leaf('/') { |d| leaves[d.where] = d.fetch }
      assert_equal({ "/a\0b" => "x\0y", '/a' => 'only_a', "/c\0\\/d/\0/1" => "\0\0" }, leaves)

      vals = []
      doc.each_value("/c\0\\/d") { |v| vals << v }
      assert_equal(["\0\0"], vals)

      children = []
      doc.each_child('/') { |d| children << d.local_key }
      assert_equal(["a\0b", 'a', "c\0/d"], children)
    end

    Oj::Doc.open(json, &check_doc)
    Oj::Doc.parse(json, &check_doc)

    Dir.mktmpdir do |dir|
      in_path = File.join(dir, 'in.json')
      out_path = File.join(dir, 'out.json')
      File.binwrite(in_path, json)
      Oj::Doc.open_file(in_path) do |doc|
        check_doc.call(doc)
        doc.dump('/', out_path)
      end
      assert_equal(json, File.binread(out_path).chomp)
    end

    # Path-targeted dump, each_leaf, and each_child must preserve embedded NULs.
    Oj::Doc.open('{"a\\u0000b":{"k":1},"a":{"k":2}}') do |doc|
      assert_equal('{"k":1}', doc.dump("/a\0b"))
      assert_equal('{"k":2}', doc.dump('/a'))

      leaves = {}
      doc.each_leaf("/a\0b") { |d| leaves[d.where] = d.fetch }
      assert_equal({ "/a\0b/k" => 1 }, leaves)

      children = []
      doc.each_child("/a\0b") { |d| children << [d.local_key, d.fetch] }
      assert_equal([['k', 1]], children)

      Dir.mktmpdir do |dir|
        out_path = File.join(dir, 'sub.json')
        doc.dump("/a\0b", out_path)
        assert_equal('{"k":1}', File.binread(out_path).chomp)
      end
    end

    # Sibling keys sharing a NUL prefix must remain distinct.
    Oj::Doc.open('{"a\\u0000b":1,"a\\u0000c":2}') do |doc|
      assert_equal({ "a\0b" => 1, "a\0c" => 2 }, doc.fetch('/'))
      assert_equal(1, doc.fetch("/a\0b"))
      assert_equal(2, doc.fetch("/a\0c"))
      refute(doc.exists?('/a'))
      assert_equal('1', doc.dump("/a\0b"))
      assert_equal('2', doc.dump("/a\0c"))
    end

    # Key prefix before NUL must not falsely match a key containing NUL, and
    # doc.move error message must preserve embedded NULs rather than truncating.
    Oj::Doc.open('{"a\\u0000b":1}') do |doc|
      refute(doc.exists?('/a'))
      assert_nil(doc.fetch('/a'))
      assert_raises(ArgumentError) { doc.move('/a') }
      assert_equal(1, doc.fetch("/a\0b"))
      refute(doc.exists?('/a\\'))
    end

    Oj::Doc.open('{"a":1}') do |doc|
      e = assert_raises(ArgumentError) { doc.move('/x/y') }
      assert_equal('Failed to locate element 1 of the path x/y.', e.message)

      e = assert_raises(ArgumentError) { doc.move('/a"b\\c') }
      assert_equal('Failed to locate element 1 of the path a"b\\c.', e.message)

      e = assert_raises(ArgumentError) { doc.move("/a\0b") }
      assert_equal('Failed to locate element 1 of the path "a\u0000b".', e.message)

      e = assert_raises(ArgumentError) { doc.move("/a\0b".b) }
      assert_equal('Failed to locate element 1 of the path "a\x00b".', e.message)

      to_str_path = Object.new
      to_str_path.define_singleton_method(:to_str) { "/a\0b" }
      e = assert_raises(ArgumentError) { doc.move(to_str_path) }
      assert_equal('Failed to locate element 1 of the path "a\u0000b".', e.message)
    end

    # Trailing backslash in key_match matches a literal trailing backslash key
    # and does not over-read past NUL-containing or shorter keys.
    Oj::Doc.open('{"a\\\\":1}') do |doc|
      assert(doc.exists?('/a\\'))
      assert_equal(1, doc.fetch('/a\\'))
      assert(doc.exists?('/a\\\\'))
      assert_equal(1, doc.fetch('/a\\\\'))
    end
    Oj::Doc.open('{"a":1}') do |doc|
      refute(doc.exists?('/a\\'))
      assert_nil(doc.fetch('/a\\'))
    end
    Oj::Doc.open('{"a\\u0000\\u0000":1}') do |doc|
      refute(doc.exists?('/a\\'))
    end

    # doc.dump with omit_null_byte and escape_mode: :ascii on escaped NUL
    # (both before and after fetch, covering STR_VAL and RUBY_VAL paths).
    orig = Oj.default_options
    begin
      Oj.default_options = { omit_null_byte: true }
      Oj::Doc.open('"x\\u0000y"') do |doc|
        assert_equal('"xy"', doc.dump)
        assert_equal("x\0y", doc.fetch)
        assert_equal('"xy"', doc.dump)
      end

      Oj.default_options = orig
      Oj.default_options = { escape_mode: :ascii }
      Oj::Doc.open('"x\\u0000y"') do |doc|
        assert_equal('"x\\u0000y"', doc.dump)
        assert_equal("x\0y", doc.fetch)
        assert_equal('"x\\u0000y"', doc.dump)
      end
    ensure
      Oj.default_options = orig
    end
  end

  def test_deep_nesting_siblings
    depth = 1000
    arr_json = ('[' * depth) + '"x"' + (']' * depth)
    hash_json = ('{"a":' * depth) + '"x"' + ('}' * depth)

    [arr_json, hash_json].each do |json|
      Oj::Doc.open(json) do |doc|
        Fiber.new { GC.start }.resume
        assert_equal(depth + 1, doc.size)
        assert_equal(json, doc.dump)
        values = []
        doc.each_value { |v| values << v }
        assert_equal(['x'], values)
        fetched = doc.fetch
        depth.times { fetched = fetched.is_a?(Array) ? fetched[0] : fetched['a'] }
        assert_equal('x', fetched)
      end
    end
  end

end # DocTest
