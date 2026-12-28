# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../pool/busy'

class Pgtk::Retry; end

# Replaying a notification or a session lock can repeat a committed effect.
module Pgtk::Retry::Effects
  NAME = /pg_notify|pg_(?:try_)?advisory_lock(?:_shared)?|pg_advisory_unlock(?:_shared|_all)?/i
  FUNCTION = /\A(?:#{NAME}|"#{NAME}")\z/
  TOKEN = %r{
    --[^\r\n]* | (?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/) |
    (?<tag>\$(?:[[:alpha:]_[:^ascii:]][[:alnum:]_[:^ascii:]]*)?\$).*?\k<tag> |
    [uU]&"(?:""|[^"])*" | [eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' | "(?:""|[^"])*" |
    [[:alpha:]_[:^ascii:]][[:alnum:]_$[:^ascii:]]* | \S
  }mx
  private_constant :NAME, :FUNCTION, :TOKEN

  def self.called?(query)
    return false unless NAME.match?(query) || /U&"/i.match?(query)
    state = nil
    tables = [nil]
    query.scan(TOKEN) do
      token = Regexp.last_match(0)
      next if token.start_with?('--', '/*')
      return true if token == '(' && %i[function encoded].include?(state)
      return true if token.start_with?("'") && token.include?('\\')
      state = advance(state, token, tables.last)
      table(tables, token.upcase)
    end
    false
  end

  def self.advance(state, token, previous)
    return :escape if state == :encoded && token.casecmp?('UESCAPE')
    return if previous == :relation
    return :function if state == :escape || FUNCTION.match?(token)
    :encoded if /\A[uU]&"/.match?(token)
  end
  private_class_method :advance

  # A closing parenthesis can end a table expression or, for example,
  # DISTINCT ON. Only a table expression can introduce an alias here.
  def self.table(tables, token)
    case token
    when '('
      if tables.last == :source
        tables[-1] = :relation
        tables << :source
      else
        tables << nil
      end
    when ')'
      tables.pop if tables.size > 1
    else
      tables[-1] = position(tables.last, token)
    end
  end
  private_class_method :table

  def self.position(previous, token)
    case token
    when 'FROM', 'JOIN'
      :source
    when ','
      :source if previous
    when '.'
      :source if previous == :relation
    when 'ONLY', 'LATERAL'
      previous if previous == :source
    when 'AS'
      previous if previous == :relation
    when /\A(?:SELECT|VALUES|TABLE|WITH|WHERE|GROUP|ORDER|LIMIT|UNION|HAVING|WINDOW|INTERSECT|EXCEPT|OFFSET|FETCH|;)\z/
      nil
    else
      return :relation if previous == :source
      :tail if previous
    end
  end
  private_class_method :position
end
