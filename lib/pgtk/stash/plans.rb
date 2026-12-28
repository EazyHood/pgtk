# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# EXPLAIN must always reach PostgreSQL. With ANALYZE the query runs and
# even a SELECT can call a function that changes an unrelated table.
module Pgtk::Stash::Plans
  HIDDEN = %r{
    (?<![[:alnum:]_$[:^ascii:]])[eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' | "(?:""|[^"])*" |
    (?<![[:alnum:]_$[:^ascii:]])(?<tag>\$(?:[[:alpha:]_[:^ascii:]][[:alnum:]_[:^ascii:]]*)?\$).*?\k<tag> |
    --[^\r\n]* | (?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/)
  }mx
  PLAN = /\AEXPLAIN\b/i
  RUN = /\AANALY[ZS]E\b/i
  private_constant :PLAN, :RUN, :HIDDEN

  def exec(query, params = [], result = 0, &)
    sql = query.is_a?(Array) ? query.join(' ') : query
    return super unless /\bEXPLAIN\b/i.match?(sql)
    commands = statements(sql)
    return super unless commands.any?(PLAN)
    return @pool.exec(sql, params, result, &) if commands.all? { |cmd| PLAN.match?(cmd) && !analyzes?(cmd) }
    reserve
    begin
      @pool.exec(sql, params, result, &)
    ensure
      release unless @analysis
    end
  end

  def transaction
    generation = @entrance.with_read_lock { @stash[:table_mod][:routine] }
    session = nil
    super do |inner|
      session = inner
      session.analysis = { state: :open, generation: }
      yield(session)
    end
  ensure
    session&.release
  end

  protected

  attr_writer :analysis

  # A standalone analysis owns a single reservation. A transaction and all
  # copies of its session share one until commit or rollback, even when frozen.
  def release
    @entrance.with_write_lock do
      if @analysis.nil? || @analysis[:state] == :active
        @stash[:table_mod][:routine] = @stash[:table_mod].fetch(:routine, 0) + 1
        @stash[:queries].clear
        @stash[:tables].clear
        @stash[:routines] -= 1
      end
      @analysis[:state] = :closed if @analysis
    end
  end

  private

  def statements(sql)
    sql.gsub(HIDDEN) { |token| mask(token) }.split(';').filter_map do |part|
      command = part.strip
      command unless command.empty?
    end
  end

  def mask(token)
    return ' ' if token.start_with?('--', '/*')
    return 'ANALYZE' if /\A"analy[zs]e"\z/i.match?(token)
    '?'
  end

  def analyzes?(command)
    tail = command.sub(PLAN, '').lstrip
    return true if RUN.match?(tail)
    options = tail[/\A\(([^)]*)\)/, 1]
    return false unless options
    options.split(',').any? do |option|
      name, value = option.strip.split
      name && RUN.match?(name) && !/\A(?:false|off|0|no)\z/i.match?(value)
    end
  end

  def snapshot(pure, key)
    @entrance.with_read_lock do
      generation = @stash[:table_mod][:routine]
      next [true] if @stash.fetch(:routines, 0).positive? || (@analysis && @analysis[:generation] != generation)
      entry = @stash.dig(:queries, pure, key)
      [false, generation, entry && !entry[:stale] ? entry[:ret] : nil]
    end
  end

  def reserve
    @entrance.with_write_lock do
      state = @analysis&.fetch(:state)
      raise(IOError, 'The transaction has closed') if state == :closed
      next if state == :active
      @stash[:routines] = @stash.fetch(:routines, 0) + 1
      @analysis[:state] = :active if @analysis
    end
  end
end
