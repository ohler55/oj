#!/usr/bin/env ruby
# frozen_string_literal: true

$LOAD_PATH << __dir__

require 'helper'
require 'open3'
require 'timeout'

# Stand-ins for what ActiveRecord's as_json returns. as_json has already
# resolved the Rails :only/:except selection at the attribute level, so these
# return the finished hash (an include_root_in_json wrapper, or :methods keys).
# No ActiveSupport or database is needed to exercise the #1008 / #1020 paths.
class OjRootWrappedProbe
  def as_json(_options = nil)
    {'vendor' => {'name' => 'v-1'}}
  end
end

class OjMethodsProbe
  def as_json(_options = nil)
    {'name' => 'v-1', 'company_and_code' => 'v-1/c1'}
  end
end

class OjSecretProbe
  def as_json(_options = nil)
    {'name' => 'v-1', 'secret' => 's-1'}
  end
end

# Reports only whether as_json was handed the per-call options. Putting both keys
# in :only means the dump level key filter drops nothing, so these tests see the
# option passing and nothing else.
class OjOptsProbe
  def initialize(n)
    @n = n
  end

  def as_json(options = nil)
    {'n' => @n, 'opts' => options.nil? ? 'NONE' : options.keys.map(&:to_s).sort.join('+')}
  end
end

# as_json returns a value that itself defines as_json. The options were consumed
# by the outer call, so the inner one must not see them again.
class OjNestedOptsProbe
  def as_json(_options = nil)
    {'inner' => OjOptsProbe.new(9)}
  end
end

# Writes into the options hash it was handed, the way CustomWithOptions does in
# the ActiveSupport suite. Rails allows this - its own encoder hands as_json a
# copy for exactly this reason - so it must not reach the encoder's own hash.
class OjOptionMutatingProbe
  def as_json(options = nil)
    options[:only] = ['foo', 'bar'] unless options.nil?
    {'foo' => 'hello', 'bar' => 'world'}
  end
end

# Follows itself with a new object for the given number of as_json calls, then
# returns the value. nil in place of the number never ends.
class OjChainProbe
  def initialize(count, value = 'end')
    @count = count
    @value = value
  end

  def as_json
    return self.class.new(nil) if @count.nil?

    1 < @count ? self.class.new(@count - 1, @value) : @value
  end
end

# The same with to_hash.
class OjToHashChainProbe
  def initialize(count, value = { 'n' => 0 })
    @count = count
    @value = value
  end

  def to_hash
    return self.class.new(nil) if @count.nil?

    1 < @count ? self.class.new(@count - 1, @value) : @value
  end
end

# as_json and to_hash take turns for the given number of rounds.
class OjMixedChainProbe
  def initialize(count)
    @count = count
  end

  def as_json(*)
    @count.zero? ? 'end' : OjToHashChainProbe.new(1, self.class.new(@count - 1))
  end
end

class OjDefaultExceptProbe
  def initialize(hidden)
    @hidden = hidden
  end

  def as_json(options = nil)
    options ||= {}
    options[:except] ||= [@hidden]
    {'name' => 'n', @hidden => 'h'}.reject { |k, _| options[:except].include?(k) }
  end
end

class RailsJuice < Minitest::Test

  def test_bigdecimal_dump
    orig = Oj.default_options
    Oj.default_options = { mode: :rails, bigdecimal_as_decimal: true }
    bd = BigDecimal('123')
    json = Oj.dump(bd)
    Oj.default_options = orig

    assert_equal('0.123e3', json.downcase)

    json = Oj.dump(bd, mode: :rails, bigdecimal_as_decimal: false)
    assert_equal('"0.123e3"', json.downcase)

    json = Oj.dump(bd, mode: :rails, bigdecimal_as_decimal: true)
    assert_equal('0.123e3', json.downcase)
  end

  def test_invalid_encoding
    assert_raises(EncodingError) {
      Oj.dump("\"\xf3j", mode: :rails)
    }
    assert_raises(EncodingError) {
      Oj.dump("\xf3j", mode: :rails)
    }
  end

  # ActiveSupport creates a new encoder for every encode call that is given
  # options, so the buffers the :only and :except options allocate in the
  # encoder must be freed when the encoder is collected. The encoders are not
  # kept alive here so that a leak checker sees the buffers as lost.

  def test_encoder_only
    3.times do
      json = Oj::Rails::Encoder.new(only: [:id]).encode({id: 1, secret: 2})
      assert_equal('{"id":1}', json)
    end
  end

  def test_encoder_except
    3.times do
      json = Oj::Rails::Encoder.new(except: [:secret]).encode({id: 1, secret: 2})
      assert_equal('{"id":1}', json)
    end
  end

  def test_encoder_negative_indent
    h = 'x' * 1220
    490.times { h = { 'v' => h } }
    assert_equal(Oj::Rails::Encoder.new(indent: 0).encode(h), Oj::Rails::Encoder.new(indent: -1).encode(h))
  end

  # A :match_string option builds a chain of compiled regexps that the encoder
  # lets go of and that is freed when collected.
  def test_encoder_match_string
    3.times do
      json = Oj::Rails::Encoder.new(match_string: {/^x/ => String}).encode({id: 1})
      assert_equal('{"id":1}', json)
    end
  end

  class EncoderSub < Oj::Rails::Encoder
    attr_reader :tag

    def initialize(*args)
      super
      @tag = :sub
    end
  end

  def test_encoder_subclass
    e = EncoderSub.new(indent: 2)
    assert_instance_of(EncoderSub, e)
    assert_equal(:sub, e.tag)
    assert_equal(%({\n  "a":1\n}\n), e.encode({a: 1}))
  end

  def test_encoder_extra_arguments
    assert_raises(ArgumentError) { Oj::Rails::Encoder.new({indent: 2}, :junk) }
  end

  def test_encoder_copy
    assert_raises(TypeError) { Oj::Rails::Encoder.new(indent: 2).dup }
  end

  # The encoder is created before its options are parsed, so a bad option does
  # not leak the encoder. Nothing is kept alive here so that a leak checker
  # sees a leak.
  def test_encoder_bad_option
    assert_raises(ArgumentError) { Oj::Rails::Encoder.new(mode: :bogus) }
  end

  # An encode in progress uses the options, so initialize can not replace them.
  def test_encoder_initialize_again
    e = Oj::Rails::Encoder.new(only: ['a'])
    assert_raises(TypeError) { e.send(:initialize, {}) }
    assert_equal('{"a":1}', e.encode({a: 1, b: 2}))
  end

  class AsJsonArgs
    def as_json(options)
      {'options' => options.class.name}
    end
  end

  class EncoderNoSuper < Oj::Rails::Encoder
    def initialize(*); end
  end

  def test_encoder_not_initialized
    assert_equal('{"options":"Hash"}', Oj::Rails::Encoder.new.encode(AsJsonArgs.new))
    assert_equal('{"options":"Hash"}', Oj::Rails::Encoder.allocate.encode(AsJsonArgs.new))
    assert_equal('{"options":"Hash"}', EncoderNoSuper.new.encode(AsJsonArgs.new))
  end

  def test_encoder_empty_output_with_indent
    raw = Object.new
    raw.define_singleton_method(:raw_json) { |*| '' }
    assert_equal('', Oj::Rails::Encoder.new(indent: 2, use_raw_json: true).encode(raw))
  end

  # An as_json that writes into the options hash it was given must not change
  # what the encoder hands the next one. ActiveSupport 8.1 keeps a single
  # option-less encoder for the life of the process, so without a copy one such
  # call leaves :only set on it and every later plain to_json in the process
  # comes out filtered - usually as {}.
  def test_as_json_cannot_write_into_the_encoder_options
    encoder = Oj::Rails::Encoder.new

    assert_equal('{"foo":"hello","bar":"world"}', encoder.encode(OjOptionMutatingProbe.new))
    # An encoder built with no options hands as_json an empty hash, so "" here
    # means nothing leaked. Before the fix this was "only".
    assert_equal('{"n":1,"opts":""}', encoder.encode(OjOptsProbe.new(1)))
  end

  # The same for an encoder that was given options: the caller's hash is theirs,
  # and the mutation must not accumulate on it either.
  def test_as_json_cannot_write_into_the_callers_options
    opts = {only: ['foo', 'bar', 'n', 'opts']}
    encoder = Oj::Rails::Encoder.new(opts)

    encoder.encode(OjOptionMutatingProbe.new)
    assert_equal({only: ['foo', 'bar', 'n', 'opts']}, opts)
    assert_equal('{"n":1,"opts":"only"}', encoder.encode(OjOptsProbe.new(1)))
  end

  def test_as_json_cannot_write_into_the_options_of_its_siblings
    draft = OjDefaultExceptProbe.new('draft')
    secret = OjDefaultExceptProbe.new('secret')

    [Oj::Rails::Encoder.new, Oj::Rails::Encoder.new(only: ['name', 'a', 'b'])].each do |encoder|
      assert_equal('[{"name":"n"},{"name":"n"}]', encoder.encode([draft, secret]))
      assert_equal('{"a":{"name":"n"},"b":{"name":"n"}}', encoder.encode({'a' => draft, 'b' => secret}))
      assert_equal('[[{"name":"n"}],{"b":{"name":"n"}}]', encoder.encode([[draft], {'b' => secret}]))
    end
    assert_equal('[{"name":"n"},{"name":"n"}]', Oj.dump([draft, secret], mode: :rails))
  end

  def test_as_json_cannot_write_into_the_options_given_to_rails_encode
    opts = {status: 200}

    assert_equal('[{"name":"n"}]', Oj::Rails.encode([OjDefaultExceptProbe.new('draft')], opts))
    assert_equal({status: 200}, opts)
    assert_equal('{"name":"n"}', Oj::Rails.encode(OjDefaultExceptProbe.new('secret'), opts))
  end

  # #1020: to_json(only:) on a record with include_root_in_json wraps each row
  # in a root key. as_json already applied :only to the inner attributes, so the
  # wrapper key must survive - it must not be dropped by the dump level filter.
  def test_1020_only_keeps_as_json_root_wrapper
    json = Oj::Rails::Encoder.new(only: [:name]).encode(OjRootWrappedProbe.new)
    assert_equal('{"vendor":{"name":"v-1"}}', json)
  end

  # #1008: to_json(only:, methods:) - the key added by :methods is not one of the
  # :only attributes, but as_json added it on purpose, so it must survive.
  def test_1008_only_keeps_as_json_methods_key
    json = Oj::Rails::Encoder.new(only: [:name], methods: [:company_and_code]).encode(OjMethodsProbe.new)
    assert_equal('{"name":"v-1","company_and_code":"v-1/c1"}', json)
  end

  # The suppression is scoped to the as_json result: sibling keys of the object
  # that are not selected are still filtered.
  def test_only_still_filters_siblings_of_as_json_value
    json = Oj.dump({'a' => OjMethodsProbe.new, 'b' => 1, 'c' => 2}, mode: :rails, only: ['a', 'b'])
    assert_equal('{"a":{"name":"v-1","company_and_code":"v-1/c1"},"b":1}', json)
  end

  # A StringWriter owns its options struct. Suppressing the filter for an
  # as_json value must not disturb that struct, so :only keeps working for the
  # value and for every later push_value on the same writer (and nothing leaks).
  def test_string_writer_rails_only_survives_as_json
    w = Oj::StringWriter.new(mode: :rails, only: ['name'])
    w.push_object
    w.push_value(OjSecretProbe.new, 'a')
    w.push_value({'name' => 1, 'secret' => 2}, 'b')
    w.pop
    assert_equal(%|{"a":{"name":"v-1"},"b":{"name":1}}\n|, w.to_s)
  end

  # #1008: the options must reach the as_json of every element of a container,
  # not just the first. ActiveSupport's Array#as_json is
  # `map { |v| v.as_json(options) }` and the optimized C loop replaces it, so it
  # owes the elements the same. Before the fix only element one saw them.
  def test_1008_array_passes_options_to_every_as_json
    json = Oj::Rails::Encoder.new(only: ['n', 'opts']).encode([OjOptsProbe.new(1), OjOptsProbe.new(2), OjOptsProbe.new(3)])
    assert_equal('[{"n":1,"opts":"only"},{"n":2,"opts":"only"},{"n":3,"opts":"only"}]', json)
  end

  # Not limited to a bare Array - a Hash value hits the same path.
  def test_1008_hash_values_pass_options_to_every_as_json
    json = Oj::Rails::Encoder.new(only: ['x', 'y', 'n', 'opts']).encode({'x' => OjOptsProbe.new(1), 'y' => OjOptsProbe.new(2)})
    assert_equal('{"x":{"n":1,"opts":"only"},"y":{"n":2,"opts":"only"}}', json)
  end

  def test_1008_nested_array_passes_options_to_every_as_json
    json = Oj::Rails::Encoder.new(only: ['n', 'opts']).encode([[OjOptsProbe.new(1)], [OjOptsProbe.new(2)]])
    assert_equal('[[{"n":1,"opts":"only"}],[{"n":2,"opts":"only"}]]', json)
  end

  # The as_json of an element can change the array that is being dumped. The
  # dump has to follow the array as it is now and still write valid JSON.
  def test_array_changed_during_dump
    a      = nil
    change = nil
    obj    = Object.new
    obj.define_singleton_method(:as_json) do |*|
      change.call
      1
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
          json   = Oj.dump(a, mode: :rails, indent: indent)
          assert_equal(expect, Oj.load(json, mode: :strict), "#{n} elements, indent #{indent}")
        end
      end
    end
  end

  # The options are restored for siblings but must still be kept away from the
  # value as_json returned - it already applied the Rails selection, so handing
  # the options to an as_json inside that value would apply them twice. This pins
  # the `out->argc = 0` in dump_as_json: remove that line and this goes red.
  def test_options_are_not_re_applied_inside_an_as_json_value
    json = Oj::Rails::Encoder.new(only: ['inner', 'n', 'opts']).encode(OjNestedOptsProbe.new)
    assert_equal('{"inner":{"n":9,"opts":"NONE"}}', json)
  end

  # Oj.add_to_json makes oj_code_dump() fire for Rational, which is the only way
  # to reach the `out->argc = 0` in dump_as_string. rails_funcs dispatches
  # T_RATIONAL there directly, bypassing dump_obj, so that site needs its own
  # restore. Before the fix the probes after the Rational lost the options.
  def test_add_to_json_value_does_not_consume_the_options
    Oj.add_to_json(Rational)
    json = Oj::Rails::Encoder.new(only: ['n', 'opts']).encode([Rational(1, 2), OjOptsProbe.new(1), OjOptsProbe.new(2)])
    assert_equal('[{"json_class":"Rational","n":1,"d":2},{"n":1,"opts":"only"},{"n":2,"opts":"only"}]', json)
  ensure
    # oj_compat_codes is global and tests.rb runs every file in one process.
    Oj.remove_to_json(Rational)
  end

  # #1048: an encoder no longer copies the optimization table when it is created.
  # It reads the global table until it optimizes a class of its own, and only
  # then takes a copy. Range is used because it is one of the classes Oj has a
  # built-in dump function for, so optimizing it does not need ActiveRecord.
  #
  # The ensure blocks put the global table back because Oj::Rails.optimize is
  # process wide and tests.rb runs every file in one process.

  def test_encoder_optimize_stays_private_to_the_encoder
    e = Oj::Rails::Encoder.new
    e.optimize(Range)

    assert(e.optimized?(Range))
    refute(Oj::Rails.optimized?(Range))
    refute(Oj::Rails::Encoder.new.optimized?(Range))
  ensure
    Oj::Rails.deoptimize(Range)
  end

  # An encoder that has not optimized anything itself follows the global table,
  # including changes made after it was created. ActiveSupport caches an encoder
  # inside json_encoder=, which Oj.optimize_rails calls before Oj::Rails.optimize,
  # so a table captured at creation left that encoder permanently unoptimized.
  def test_encoder_follows_a_global_optimize_made_after_it_was_created
    before = Oj::Rails::Encoder.new
    Oj::Rails.optimize(Range)

    assert(before.optimized?(Range))
  ensure
    Oj::Rails.deoptimize(Range)
  end

  def test_encoder_with_its_own_table_ignores_later_global_changes
    e = Oj::Rails::Encoder.new
    e.optimize(Regexp) # takes the copy
    Oj::Rails.optimize(Range)

    refute(e.optimized?(Range))
    assert(Oj::Rails::Encoder.new.optimized?(Range))
  ensure
    Oj::Rails.deoptimize(Range)
  end

  def test_encoder_deoptimize_does_not_touch_the_global_table
    Oj::Rails.optimize(Range)
    e = Oj::Rails::Encoder.new
    e.deoptimize(Range)

    refute(e.optimized?(Range))
    assert(Oj::Rails.optimized?(Range))
  ensure
    Oj::Rails.deoptimize(Range)
  end

  # The options are shared the same way and for the same reason. The encoder
  # ActiveSupport caches is built with no options and lives for the life of the
  # process, so it has to read Oj.default_options when it encodes rather than
  # copy it when it is created.
  def test_optionless_encoder_follows_later_default_options
    orig = Oj.default_options
    e = Oj::Rails::Encoder.new
    Oj.default_options = {indent: 2}

    assert_equal(%|{\n  "a":1\n}\n|, e.encode({'a' => 1}))
  ensure
    Oj.default_options = orig
  end

  # An encoder given options of its own keeps the copy it took of the defaults,
  # which is what ActiveSupport wants for the per-call encoders it builds from
  # the to_json arguments.
  def test_encoder_with_options_keeps_its_own_copy
    orig = Oj.default_options
    e = Oj::Rails::Encoder.new(only: ['a'])
    Oj.default_options = {indent: 2}

    assert_equal('{"a":1}', e.encode({'a' => 1, 'b' => 2}))
  ensure
    Oj.default_options = orig
  end

  # Only a hash that names at least one option Oj knows counts as options of its
  # own. ActiveSupport 8.1 caches an encoder built with {escape: false}, a key Oj
  # has never had, and treating that as options froze the defaults as they were
  # before set_encoder wrote time_precision into them.
  def test_encoder_with_no_known_options_follows_later_default_options
    orig = Oj.default_options
    e = Oj::Rails::Encoder.new(escape: false)
    Oj.default_options = {indent: 2}

    assert_equal(%|{\n  "a":1\n}\n|, e.encode({'a' => 1}))
  ensure
    Oj.default_options = orig
  end

  def test_encoder_with_no_known_options_follows_a_later_global_optimize
    e = Oj::Rails::Encoder.new(escape: false)
    Oj::Rails.optimize(Range)

    assert(e.optimized?(Range))
  ensure
    Oj::Rails.deoptimize(Range)
  end

  # The same pair for :second_precision, which is what time_precision= writes and
  # so the option #1092 saw frozen at 9 digits.
  def test_encoder_with_no_known_options_follows_a_later_second_precision
    orig = Oj.default_options
    Oj::Rails.optimize(Time)
    e = Oj::Rails::Encoder.new(escape: false)
    Oj.default_options = {second_precision: 3}

    assert_equal('"2026-08-01T15:00:00.000Z"', e.encode(Time.utc(2026, 8, 1, 15)))
  ensure
    Oj::Rails.deoptimize(Time)
    Oj.default_options = orig
  end

  def test_encoder_with_a_known_option_keeps_its_own_second_precision
    orig = Oj.default_options
    Oj::Rails.optimize(Time)
    e = Oj::Rails::Encoder.new(second_precision: 6)
    Oj.default_options = {second_precision: 3}

    assert_equal('"2026-08-01T15:00:00.000000Z"', e.encode(Time.utc(2026, 8, 1, 15)))
  ensure
    Oj::Rails.deoptimize(Time)
    Oj.default_options = orig
  end

  # ActiveSupport::JSON::Encoding.time_precision becomes one digit of a printf
  # format, so it has to be kept to 0 through 9 as :second_precision is.
  # set_encoder takes the value that is already set and time_precision= the
  # ones set after it.
  def test_time_precision_out_of_range
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      require 'oj'
      module ActiveSupport
        module JSON
          module Encoding
            @use_standard_json_time_format = true
            @time_precision = -6
            class << self
              attr_accessor :use_standard_json_time_format, :escape_html_entities_in_json, :time_precision
            end
          end
        end
        def self.json_encoder=(encoder)
        end
      end
      Oj::Rails.set_encoder
      Oj::Rails.optimize(Time)
      t = Time.at(1_700_000_000, 123_456_789, :nsec)
      times = [t.getutc, t.getlocal(3600)]
      puts Oj::Rails.encode(times)
      [-1, -48, 0, 3, 9, 10, 20].each do |precision|
        ActiveSupport::JSON::Encoding.time_precision = precision
        puts Oj::Rails.encode(times)
      end
      puts Oj.default_options[:second_precision]
    RUBY

    assert_predicate(status, :success?, err)
    none = %(["2023-11-14T22:13:20Z","2023-11-14T23:13:20+01:00"]\n)
    nine = %(["2023-11-14T22:13:20.123456789Z","2023-11-14T23:13:20.123456789+01:00"]\n)
    three = %(["2023-11-14T22:13:20.123Z","2023-11-14T23:13:20.123+01:00"]\n)
    assert_equal("#{none * 4}#{three}#{nine * 3}9\n", out)
  end

  # The minutes of the zone are what is left of utc_offset after the hours, on
  # either side of UTC.
  def test_time_zone_with_minutes
    Oj::Rails.optimize(Time)
    e = Oj::Rails::Encoder.new(second_precision: 3)
    t = Time.at(1_700_000_000, 123_456_789, :nsec)

    assert_equal('"2023-11-15T03:43:20.123+05:30"', e.encode(t.getlocal(19_800)))
    assert_equal('"2023-11-14T18:28:20.123-03:45"', e.encode(t.getlocal(-13_500)))
    assert_equal('"2023-11-15T03:43:20.123+05:30"',
                 Oj.dump(t.getlocal(19_800), mode: :custom, time_format: :xmlschema, second_precision: 3))
    assert_equal('"2023-11-14T18:28:20.123-03:45"',
                 Oj.dump(t.getlocal(-13_500), mode: :custom, time_format: :xmlschema, second_precision: 3))
  ensure
    Oj::Rails.deoptimize(Time)
  end

  # A String :indent forces the numeric one to zero, but dump_array sized the
  # closing indent from the numeric one, so a deeply nested array wrote past
  # the end of the output buffer.
  def test_deep_array_with_string_indent
    orig = Oj.default_options
    Oj.default_options = {indent: '        '}
    obj = [1]
    200.times { obj = [obj] }

    assert_equal(obj, Oj.load(Oj.dump(obj, mode: :rails), mode: :strict))
  ensure
    Oj.default_options = orig
  end

  def test_deeply_nested_optimized_objects_and_structs
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      require 'oj'
      module ActiveRecord
        class Base
        end
      end
      class Wrap
        def initialize(v)
          @v = v
        end
      end
      Member = Struct.new(:v)
      [Wrap, Member].each do |c|
        Oj::Rails.optimize(c)
        obj = [1] * 1200
        300.times { obj = c.new(obj) }
        puts Oj.dump(obj, mode: :rails)
        puts Oj.dump(obj, mode: :rails, indent: -1)
      end
    RUBY

    assert_predicate(status, :success?, err)
    nested = ('{"v":' * 300) + "[#{(['1'] * 1200).join(',')}]" + ('}' * 300)
    assert_equal("#{nested}\n" * 4, out)
  end

  # @bt and @mesg are plain instance variables, not the internal ones of an
  # exception that the dump skips, so they are written.
  def test_optimized_ivars_named_like_exception_internals
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      require 'oj'
      module ActiveRecord
        class Base
        end
      end
      class Internals
        def initialize
          @bt = 1
          @mesg = 2
        end
      end
      Oj::Rails.optimize(Internals)
      print Oj.dump(Internals.new, mode: :rails)
    RUBY

    assert_predicate(status, :success?, err)
    assert_equal('{"bt":1,"mesg":2}', out)
  end

  def test_nested_arrays_with_string_indent
    deep = 1
    pair = 1
    40.times do
      deep = [deep]
      pair = [pair, 1]
      [deep, pair].each do |obj|
        assert_equal(obj, Oj.load(Oj.dump(obj, mode: :rails, indent: "\t" * 8), mode: :strict))
      end
    end
  end

  def test_optimized_struct_with_a_long_member_name
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      require 'oj'
      module ActiveRecord
        class Base
        end
      end
      Member = Struct.new(:#{'m' * 5000})
      Oj::Rails.optimize(Member)
      print Oj.dump(Member.new(1), mode: :rails)
    RUBY

    assert_predicate(status, :success?, err)
    assert_equal(%({"#{'m' * 5000}":1}), out)
  end

  def test_optimized_struct_non_utf8_member
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      # encoding: utf-8
      require 'oj'
      module ActiveRecord
        class Base
        end
      end
      # TruffleRuby's Struct.new raises Encoding::CompatibilityError for
      # non-UTF-8 (e.g. UTF-16LE) symbol members before Oj runs.
      rows = []
      %w[UTF-16LE EUC-JP].each do |enc|
        cls = begin
          Struct.new("\\u3042".encode(enc).to_sym)
        rescue Encoding::CompatibilityError
          raise unless 'truffleruby' == RUBY_ENGINE

          next
        end
        Oj::Rails.optimize(cls)
        rows << [enc, Oj.dump(cls.new(1), mode: :rails)]
      end
      s3 = Struct.new(:'a"b')
      Oj::Rails.optimize(s3)
      rows << ['escaped', Oj.dump(s3.new(1), mode: :rails)]
      print rows.map { |label, json| "\#{label}=>\#{json}" }.join('|')
    RUBY

    assert_predicate(status, :success?, err)
    actual = out.force_encoding(Encoding::UTF_8).split('|').map { |pair| pair.split('=>', 2) }.to_h
    assert_equal(%{{"a\\"b":1}}, actual['escaped'])
    %w[UTF-16LE EUC-JP].each do |enc|
      assert_includes(actual, enc) unless 'truffleruby' == RUBY_ENGINE
      assert_equal(%{{"あ":1}}, actual[enc], enc) if actual.key?(enc)
    end
  end

  def test_optimize_after_compaction
    unless defined?(GC.verify_compaction_references) == 'method' &&
           Gem::Version.new(RUBY_VERSION) >= Gem::Version.new('3.2.0') &&
           RbConfig::CONFIG['host_os'] !~ /(mingw|mswin)/
      skip 'GC compaction is not supported here'
    end

    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      require 'oj'
      module ActiveRecord
        class Base
          def initialize
            @attributes = {'a' => 1}
          end
        end
      end
      class First < ActiveRecord::Base; end
      class Second < ActiveRecord::Base; end
      Oj::Rails.optimize(First)
      GC.verify_compaction_references(expand_heap: true, toward: :empty)
      Oj::Rails.optimize(Second)
      print Oj::Rails.encode(Second.new)
    RUBY

    assert_predicate(status, :success?, err)
    assert_equal('{"a":1}', out)
  end

  def test_activerecord_result_columns_after_compaction
    unless defined?(GC.verify_compaction_references) == 'method' &&
           Gem::Version.new(RUBY_VERSION) >= Gem::Version.new('3.2.0') &&
           RbConfig::CONFIG['host_os'] !~ /(mingw|mswin)/
      skip 'GC compaction is not supported here'
    end

    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      require 'oj'
      module ActiveRecord
        class Result
          def initialize(columns, rows)
            @columns = columns
            @rows = rows
          end
        end
      end
      # Moves the column names, then fills the slots they were in.
      class Compactor
        def as_json(*)
          GC.verify_compaction_references(expand_heap: true, toward: :empty)
          $filler = Array.new(20_000) { |i| 'filler-' + i.to_s }
          'compacted'
        end
      end
      Oj::Rails.optimize(ActiveRecord::Result)
      columns = %w[id_col name_col amount_col]
      rows = [[1, 'a', 10], [2, Compactor.new, 20], [3, 'c', 30]]
      print Oj::Rails.encode(ActiveRecord::Result.new(columns, rows))
    RUBY

    assert_predicate(status, :success?, err)
    assert_equal('[{"id_col":1,"name_col":"a","amount_col":10},' \
                 '{"id_col":2,"name_col":"compacted","amount_col":20},' \
                 '{"id_col":3,"name_col":"c","amount_col":30}]', out)
  end

  # A stand-in for ActiveRecord::Result, which Oj finds by name and reads
  # through @columns and @rows.
  AR_RESULT_STUB = <<~RUBY
    require 'oj'
    module ActiveRecord
      class Result
        def initialize(columns, rows)
          @columns = columns
          @rows = rows
        end
      end
    end
    Oj::Rails.optimize(ActiveRecord::Result)
  RUBY

  def run_with_activerecord_result(code)
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', AR_RESULT_STUB + code)
  end

  def test_activerecord_result_short_rows
    out, err, status = run_with_activerecord_result(<<~RUBY)
      # Leaves used slots behind for the short rows to land on.
      junk = Array.new(2000) { |i| ['secret-' + i.to_s, i * 1.5, :sym] }
      junk = nil
      GC.start
      wide = ('a'..'t').to_a
      puts Oj::Rails.encode(ActiveRecord::Result.new(wide, [[1], []]))
      rows = Array.new(40) { |i| [i] }
      puts Oj::Rails.encode(ActiveRecord::Result.new(%w[a b c], rows))
      print Oj::Rails.encode(ActiveRecord::Result.new(%w[a b], [[1], [1, 2], [1, 2, 3]]))
    RUBY

    assert_predicate(status, :success?, err)
    lines = out.split("\n")
    wide = ('b'..'t').map { |c| %|"#{c}":null| }.join(',')

    assert_equal(%|[{"a":1,#{wide}},{"a":null,#{wide}}]|, lines[0])
    assert_equal('[' + Array.new(40) { |i| %|{"a":#{i},"b":null,"c":null}| }.join(',') + ']', lines[1])
    assert_equal('[{"a":1,"b":null},{"a":1,"b":2},{"a":1,"b":2}]', lines[2])
  end

  def test_activerecord_result_not_arrays
    out, err, status = run_with_activerecord_result(<<~RUBY)
      [
        [%w[a b], [5, nil]],
        [%w[a b], [[1, 2], 'x']],
        [%w[a b], nil],
        [%w[a b], 7],
        [%w[a b], {0 => [1, 2]}],
        [nil, [[1, 2]]],
        ['ab', [[1, 2]]],
      ].each do |columns, rows|
        begin
          puts Oj::Rails.encode(ActiveRecord::Result.new(columns, rows))
        rescue TypeError => e
          puts e.class
        end
      end
    RUBY

    assert_predicate(status, :success?, err)
    assert_equal(['TypeError'] * 7, out.split("\n"))
  end

  def test_activerecord_result_changed_by_as_json
    out, err, status = run_with_activerecord_result(<<~RUBY)
      class Clearer
        def initialize(array)
          @array = array
        end

        def as_json(*)
          @array.clear
          GC.start
          'cleared'
        end
      end
      rows = Array.new(2000) { |i| [i, i] }
      rows[0][1] = Clearer.new(rows)
      puts Oj::Rails.encode(ActiveRecord::Result.new(%w[a b], rows))
      row = Array.new(2000) { |i| i }
      row[0] = Clearer.new(row)
      columns = Array.new(2000) { |i| 'c' + i.to_s }
      print Oj::Rails.encode(ActiveRecord::Result.new(columns, [row]))
    RUBY

    assert_predicate(status, :success?, err)
    lines = out.split("\n")

    assert_equal('[{"a":0,"b":"cleared"}]', lines[0])
    assert_equal('[{"c0":"cleared",' + Array.new(1999) { |i| %|"c#{i + 1}":null| }.join(',') + '}]', lines[1])
  end

  def test_activerecord_result_rows_appended_by_as_json
    out, err, status = run_with_activerecord_result(<<~RUBY)
      class Appender
        def initialize(rows)
          @rows = rows
        end

        def as_json(*)
          @rows << [3, 3]
          'added'
        end
      end
      rows = [[1, 1], [2, 2]]
      rows[0][1] = Appender.new(rows)
      print Oj::Rails.encode(ActiveRecord::Result.new(%w[a b], rows))
    RUBY

    assert_predicate(status, :success?, err)
    assert_equal('[{"a":1,"b":"added"},{"a":2,"b":2}]', out)
  end

  def test_activerecord_result_with_indent
    out, err, status = run_with_activerecord_result(<<~RUBY)
      result = ActiveRecord::Result.new(%w[a], [[1], [2]])
      puts Oj.dump(result, mode: :rails, indent: 2)
      print Oj.dump(result, mode: :rails, indent: '  ', array_nl: "\\n")
    RUBY

    assert_predicate(status, :success?, err)
    pretty = %|[\n  {\n    "a":1\n  },\n  {\n    "a":2\n  }\n]|
    assert_equal("#{pretty}\n#{pretty}", out)
  end

  def test_encoder_without_options_survives_gc_during_new
    lib = File.expand_path('../lib', __dir__)
    ext = File.expand_path('../ext', __dir__)
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', ext, '-I', lib, '-e', <<~RUBY)
      require 'oj'
      GC.stress = true
      encoders = [Oj::Rails::Encoder.new, Oj::Rails::Encoder.new(nil)]
      GC.stress = false
      GC.start
      probe = Object.new
      def probe.as_json(options = nil)
        options
      end
      print encoders.map { |e| e.encode(probe) }.join(',')
    RUBY

    assert_predicate(status, :success?, err)
    assert_equal('{},{}', out)
  end

  # Each as_json here returns a new object, so nothing ends the chain. What it
  # returns is dumped at the same depth, so the check on the depth never fired
  # and the chain ran until the stack did, if ever.
  def test_1052_endless_as_json_chain_raises
    obj = OjChainProbe.new(nil)

    [-> { Oj.dump(obj, mode: :rails) },
     -> { Oj.dump({'a' => [1, obj]}, mode: :rails) },
     -> { Oj::Rails.encode(obj) },
     -> { Oj::Rails::Encoder.new.encode(obj) }].each do |dump|
      e = assert_raises(NoMemoryError, &dump)
      assert_match(/Too deeply nested/, e.message)
    end
    assert_equal('"end"', Oj.dump(OjChainProbe.new(1), mode: :rails))
  end

  def test_1052_as_json_chain_that_ends_is_followed
    assert_equal('"end"', Oj.dump(OjChainProbe.new(1000), mode: :rails))
    assert_raises(NoMemoryError) { Oj.dump(OjChainProbe.new(1001), mode: :rails) }
  end

  # The limit is on one chain. Neither the chains of siblings nor those around a
  # container add up.
  def test_1052_as_json_chains_do_not_add_up
    chains = Array.new(3) { OjChainProbe.new(600) }
    assert_equal('["end","end","end"]', Oj.dump(chains, mode: :rails))

    inside = Array.new(2) { OjChainProbe.new(600) }
    assert_equal('["end","end"]', Oj.dump(OjChainProbe.new(600, inside), mode: :rails))

    obj = 1
    400.times { obj = OjChainProbe.new(3, [obj]) }
    assert_equal("#{'[' * 400}1#{']' * 400}", Oj.dump(obj, mode: :rails))
  end

  # A StringWriter keeps its state from one value to the next, so a value that
  # raised must not leave its count behind.
  def test_1052_string_writer_after_an_endless_as_json_chain
    w = Oj::StringWriter.new(mode: :rails)
    assert_raises(NoMemoryError) { w.push_value(OjChainProbe.new(nil)) }

    w.reset
    w.push_value(OjChainProbe.new(600))
    assert_equal('"end"', w.to_s.strip)
  end

  # A to_hash result is dumped at the same depth too, and the next to_hash was
  # a tail call, so an endless chain used no stack and never returned. The
  # timeout keeps a regression from hanging the run.
  def test_endless_to_hash_chain_raises
    obj = OjToHashChainProbe.new(nil)

    [-> { Oj.dump(obj, mode: :rails) },
     -> { Oj.dump({'a' => [1, obj]}, mode: :rails) },
     -> { Oj::Rails.encode(obj) },
     -> { Oj::Rails::Encoder.new.encode(obj) }].each do |dump|
      e = assert_raises(NoMemoryError) { Timeout.timeout(10) { dump.call } }
      assert_match(/Too deeply nested/, e.message)
    end
    assert_equal('{"n":0}', Oj.dump(OjToHashChainProbe.new(1), mode: :rails))
  end

  def test_to_hash_chain_that_ends_is_followed
    assert_equal('{"n":0}', Oj.dump(OjToHashChainProbe.new(1000), mode: :rails))
    assert_raises(NoMemoryError) { Oj.dump(OjToHashChainProbe.new(1001), mode: :rails) }

    # as_json and to_hash calls that take turns are counted together. Each
    # round is one call of each and the last as_json ends the chain.
    assert_equal('"end"', Oj.dump(OjMixedChainProbe.new(499), mode: :rails))
    assert_raises(NoMemoryError) { Oj.dump(OjMixedChainProbe.new(500), mode: :rails) }
  end

  def test_to_hash_chains_do_not_add_up
    chains = Array.new(3) { OjToHashChainProbe.new(600) }
    assert_equal('[{"n":0},{"n":0},{"n":0}]', Oj.dump(chains, mode: :rails))

    inside = Array.new(2) { OjToHashChainProbe.new(600) }
    assert_equal('{"a":[{"n":0},{"n":0}]}', Oj.dump(OjToHashChainProbe.new(600, { 'a' => inside }), mode: :rails))

    obj = 1
    400.times { obj = OjToHashChainProbe.new(3, { 'k' => obj }) }
    assert_equal("#{'{"k":' * 400}1#{'}' * 400}", Oj.dump(obj, mode: :rails))
  end

  def test_string_writer_after_an_endless_to_hash_chain
    w = Oj::StringWriter.new(mode: :rails)
    assert_raises(NoMemoryError) { Timeout.timeout(10) { w.push_value(OjToHashChainProbe.new(nil)) } }

    w.reset
    w.push_value(OjToHashChainProbe.new(600))
    assert_equal('{"n":0}', w.to_s.strip)
  end

  # 16 significant digits are not enough for these. Float::MAX read back as
  # Infinity and the sum as 0.3.
  def test_optimized_float_round_trips
    floats = [0.1 + 0.2, 100.0 / 3, 1494506397.4445422, -1.1234567891234568e-05,
              0.00012345678901234567, Float::MAX, -Float::MAX, Float::MIN, 0.0.next_float]

    Oj::Rails.optimize(Float)
    [:rails, :compat].each do |mode|
      assert_equal('0.30000000000000004', Oj.dump(0.1 + 0.2, mode: mode))
      floats.each { |f| assert_equal(f, Oj.dump(f, mode: mode).to_f) }
    end
  ensure
    Oj::Rails.deoptimize(Float)
  end

  def test_optimized_float_that_fits_in_16_digits
    Oj::Rails.optimize(Float)
    [:rails, :compat].each do |mode|
      assert_equal('[1.1,-0.25,1e-05,123.4567890123456,1.0,0.0]',
                   Oj.dump([1.1, -0.25, 0.00001, 123.4567890123456, 1.0, 0.0], mode: mode))
    end
  ensure
    Oj::Rails.deoptimize(Float)
  end

  def test_rails_default_mode_vs_compat_load
    orig = Oj.default_options
    Oj.default_options = { mode: :rails }
    assert_equal(1, Oj.load('01'))
    assert_equal(1, Oj.load('01', mode: :rails))
    assert_raises(EncodingError) { Oj.load('"\x41"') }
    assert_raises(EncodingError) { Oj.load('"\x41"', mode: :rails) }
    assert_equal('x41', Oj.compat_load('"\x41"'))
  ensure
    Oj.default_options = orig
  end
end
