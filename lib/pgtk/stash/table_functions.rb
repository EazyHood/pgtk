# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# A function in a PostgreSQL FROM list can read relations that the outer
# query never names. Keep these reads off the table-based cache.
module Pgtk::Stash::TableFunctions
  HIDDEN = %r{
    (?<![[:alnum:]_$[:^ascii:]])[eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' | "(?:""|[^"])*" |
    (?<![[:alnum:]_$[:^ascii:]])(?<tag>\$(?:[[:alpha:]_[:^ascii:]][[:alnum:]_[:^ascii:]]*)?\$).*?\k<tag> |
    --[^\r\n]* | (?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/)
  }mx
  IDENT = /[[:alpha:]_[:^ascii:]][[:alnum:]_$[:^ascii:]]*/
  CALL = /(?:LATERAL\s+)?(?!ONLY\b)(?:#{IDENT}\s*\.\s*)*#{IDENT}\s*\(/i
  SOURCE = /\b(?:FROM|JOIN)\s+(?:ROWS\s+FROM\s*\(|#{CALL})/i
  PART = /\b(?:SELECT|FROM|WHERE|GROUP|ORDER|HAVING|LIMIT|OFFSET|UNION|FETCH|WINDOW)\b|[()]|,(?=\s*#{CALL})/i
  private_constant :HIDDEN, :IDENT, :CALL, :SOURCE, :PART

  TARGET = /(?:INSERT\s+INTO|DELETE\s+FROM|UPDATE|MERGE\s+INTO)\s+(?:ONLY\s+)?/i
  NAME = /"(?:""|[^"])+"|#{IDENT}/
  WRITES = /[()]\s*#{TARGET}(?:#{NAME}\s*\.\s*)?(#{NAME})/i
  private_constant :TARGET, :NAME, :WRITES

  def self.writes(sql)
    return unless /\bWITH\b/i.match?(sql)
    masked = sql.gsub(HIDDEN) { |token| token.start_with?('"') ? token : ' ' }
    return unless /\A\s*WITH\b/i.match?(masked)
    tables = masked.scan(WRITES).flatten.map! { |name| name.delete('"').downcase }
    tables unless tables.empty?
  end

  def self.read?(sql)
    return false unless sql.include?('(') && /\bFROM\b/i.match?(sql)
    visible = sql.gsub(HIDDEN) { |token| token.start_with?('"') ? 'quoted' : ' ' }
    return false unless /\A\s*(?:SELECT|WITH)\b/i.match?(visible)
    return false if /;\s*\S|\b(?:INTO|INSERT|UPDATE|DELETE|MERGE)\b/i.match?(visible)
    sources?(visible)
  end

  def self.sources?(sql)
    lists = [false]
    select = false
    found = SOURCE.match?(sql)
    sql.scan(PART).each do |part|
      case part.upcase
      when '(' then lists.push(false)
      when ')' then lists.pop if lists.size > 1
      when ',' then found ||= lists.last
      when 'SELECT' then select ||= lists.size == 1
      else lists[-1] = part.casecmp?('FROM')
      end
    end
    select && found
  end
  private_class_method :sources?
end
