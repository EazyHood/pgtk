# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../pgtk'
require_relative 'impatient'

# Retry is a decorator for Pool that automatically retries failed SELECT queries.
# It provides fault tolerance for transient database errors by retrying read-only
# operations a configurable number of times before giving up.
#
# This class implements the same interface as Pool but adds retry logic specifically
# for SELECT queries. Non-SELECT queries are executed without retry to maintain
# data integrity and avoid unintended side effects from duplicate writes.
#
# Basic usage:
#
#   # Create and configure a regular pool
#   pool = Pgtk::Pool.new(wire, max: 4)
#   pool.start!
#
#   # Wrap the pool in a retry decorator with 3 attempts
#   retry_pool = Pgtk::Retry.new(pool, attempts: 3)
#
#   # SELECT queries are automatically retried on failure
#   begin
#     retry_pool.exec('SELECT * FROM users WHERE id = $1', [42])
#   rescue PG::Error => e
#     puts "Query failed after 3 attempts: #{e.message}"
#   end
#
#   # Non-SELECT queries are not retried
#   retry_pool.exec('UPDATE users SET active = true WHERE id = $1', [42])
#
#   # Transactions pass through without retry logic
#   retry_pool.transaction do |t|
#     t.exec('SELECT * FROM accounts')  # No retry within transaction
#     t.exec('UPDATE accounts SET balance = balance + 100')
#   end
#
#   # Combining with other decorators
#   impatient = Pgtk::Impatient.new(retry_pool, 5)
#   spy = Pgtk::Spy.new(impatient) do |sql, duration|
#     puts "Query: #{sql} (#{duration}s)"
#   end
#
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2019-2026 Yegor Bugayenko
# License:: MIT
class Pgtk::Retry
  BACKOFFS = [0.05, 0.2, 1.0].freeze

  LARGE_WRITE = /\A(?:lo_(?:creat|create|from_bytea|import|put|unlink|truncate(?:64)?)|lowrite)\z/
  SQL_TOKEN = %r{
    --[^\r\n]* | (?<comment>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<comment>)*\*/) |
    (?<tag>\$(?:[[:alpha:]_][[:alnum:]_]*)?\$).*?\k<tag> |
    [eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' | (?:[uU]&)?"(?:""|[^"])*" |
    [[:alpha:]_][[:alnum:]_$]* | \S
  }mx
  private_constant :LARGE_WRITE, :SQL_TOKEN

  # Constructor.
  #
  # @param [Pgtk::Pool] pool The pool to decorate
  # @param [Integer] attempts Number of attempts to make (default: 3)
  def initialize(pool, attempts: 3)
    raise(ArgumentError, "Attempts must be at least 2, while #{attempts} provided") if attempts < 2
    @pool = pool
    @attempts = attempts
  end

  # Start a new connection pool with the given arguments.
  def start!
    @pool.start!
  end

  # Get the version of PostgreSQL server.
  #
  # @return [String] Version of PostgreSQL server
  def version
    @pool.version
  end

  # Convert internal state into text.
  def dump
    [
      @pool.dump,
      '',
      "Pgtk::Retry (attempts=#{@attempts})"
    ].join("\n")
  end

  # Execute a SQL query with automatic retry on transient failures.
  # Only SELECT queries are retried, since reads are idempotent.
  # Non-SELECT queries propagate the original error immediately, even
  # on PG::ConnectionBad, because that error can be raised after the
  # server already received the query but before the acknowledgement
  # reached the client, and retrying a non-idempotent write could
  # duplicate it. When the underlying error is PG::ConnectionBad, an
  # exponential backoff (see BACKOFFS) is applied between attempts, so
  # that a SELECT failing against an upstream pool that is in its
  # login-failure cache window does not amplify the storm.
  #
  # @param [String] sql The SQL query with params inside (possibly)
  # @return [Array] Result rows
  def exec(sql, *)
    query = sql.is_a?(Array) ? sql.join(' ') : sql
    attempt = 0
    begin
      @pool.exec(sql, *)
    rescue StandardError, Pgtk::Impatient::TooSlow => e
      raise(e) unless query.strip.upcase.start_with?('SELECT')
      raise(e) if mutating?(query)
      attempt += 1
      raise(Exhausted, "Retry gave up after #{@attempts} attempts: #{e.message}") if attempt >= @attempts
      sleep(BACKOFFS[attempt - 1] || BACKOFFS.last) if e.is_a?(PG::ConnectionBad)
      retry
    end
  end

  # Run a transaction without retry logic.
  #
  # @yield [Object] Yields the transaction object
  # @return [Object] Result of the block
  def transaction(&)
    @pool.transaction(&)
  end

  private

  def mutating?(query)
    return false unless /lo_|lowrite|u&"/i.match?(query)
    tokens = []
    query.scan(SQL_TOKEN) do
      token = Regexp.last_match(0)
      tokens << token unless token.start_with?('--', '/*')
    end
    tokens.each_index.any? do |idx|
      custom = tokens[idx + 1]&.casecmp?('UESCAPE')
      next false unless tokens[idx + (custom ? 3 : 1)] == '('
      next false if alias?(tokens, idx)
      escape = custom ? marker(tokens[idx + 2]) : '\\'
      escape.nil? || LARGE_WRITE.match?(identifier(tokens[idx], escape))
    end
  end

  # If an escape string cannot be resolved, avoid replaying a possible write.
  def marker(literal)
    case literal
    when /\A\$(\w*)\$(.)\$\1\$\z/m
      Regexp.last_match(2)
    when /\A[eE]?'(.)'\z/m
      Regexp.last_match(1)
    when /\A[eE]'\\x(\h{1,2})'\z/
      Regexp.last_match(1).hex.chr
    end
  end

  # Only an ASCII identifier can name one of the built-in functions.
  def identifier(token, escape)
    return token[1...-1] if token.start_with?('"')
    return token.downcase unless /\Au&"/i.match?(token)
    char = Regexp.escape(escape)
    token[3...-1].gsub(/#{char}(#{char}|00[0-7]\h|\+0000[0-7]\h)/) do
      encoded = Regexp.last_match(1)
      encoded == escape ? escape : encoded.hex.chr
    end
  end

  def alias?(tokens, idx)
    return true if tokens[idx - 1].casecmp?('AS')
    return false if tokens[idx - 1].casecmp?('LATERAL')
    return false unless /\A[[:alpha:]_")]/.match?(tokens[idx - 1])
    source = %w[FROM JOIN LATERAL]
    pos = idx - 1
    if tokens[pos] == ')'
      pos = opening(tokens, pos)
      return true if source.include?(tokens[pos - 1].upcase)
      pos -= 1
    end
    pos -= 2 while pos >= 2 && tokens[pos - 1] == '.'
    pos.positive? && source.include?(tokens[pos - 1].upcase)
  end

  def opening(tokens, last)
    depth = 0
    last.downto(0) do |pos|
      depth += 1 if tokens[pos] == ')'
      depth -= 1 if tokens[pos] == '('
      return pos if depth.zero?
    end
    0
  end
end

require_relative 'retry/exhausted'
