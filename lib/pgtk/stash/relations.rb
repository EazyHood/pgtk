# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# Recognize configured relation names in the SQL supplied to the stash.
module Pgtk::Stash::Relations
  TOKEN = /"(?:[^"]|"")*"|'(?:''|[^'])*'|[[:alpha:]_][[:alnum:]_$]*|\S/
  END_LIST = %w[WHERE GROUP HAVING WINDOW ORDER LIMIT OFFSET FETCH FOR UNION INTERSECT EXCEPT RETURNING].freeze

  private_constant :TOKEN, :END_LIST

  def self.touch?(sql, names)
    return false if names.empty?
    return true if /\bU&"/i.match?(sql)
    if %r{/\*|--|\\|\$[[:alnum:]_]*\$}.match?(sql)
      return names.any? { |name| sql.downcase.include?(name.downcase.gsub('"', '""')) }
    end
    tokens = sql.scan(TOKEN)
    sources = [false]
    tokens.each_with_index do |token, index|
      case token.upcase
      when '('
        sources << false
      when ')'
        sources.pop
      when *END_LIST
        sources[-1] = false
      when 'FROM', 'JOIN', 'TABLE', ','
        next if token == ',' && !sources.last
        sources[-1] = true if token.casecmp?('from')
        return true if names.include?(target(tokens, index + 1))
      end
    end
    false
  end

  def self.target(tokens, index)
    index += 1 if tokens[index]&.casecmp?('only')
    index += 1 while tokens[index] == '('
    index += 2 while tokens[index + 1] == '.'
    identifier(tokens[index].to_s)
  end
  private_class_method :target

  def self.identifier(id)
    id.start_with?('"') ? id[1...-1].gsub('""', '"') : id.downcase
  end
  private_class_method :identifier
end
