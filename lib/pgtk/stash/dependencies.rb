# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# Identify the relations whose writes invalidate cached PostgreSQL reads.
module Pgtk::Stash::Dependencies
  MODS = %w[INSERT DELETE UPDATE LOCK VACUUM TRANSACTION COMMIT ROLLBACK REINDEX TRUNCATE CREATE ALTER DROP SET].freeze
  MODS_RE = Regexp.new("(^|\\s)(#{MODS.join('|')})(\\s|$)")
  MIXED_MODS = /(?<![\w$])(?:#{MODS.join('|')})(?![\w$])/i

  IDENT = /"(?:[^"]|"")*"|[[:alpha:]_][[:alnum:]_$]*/
  RELATION = /(?:(?:#{IDENT})\s*\.\s*)*(#{IDENT})(?![\w.$"])/
  TARGET = /\s*(?:ONLY(?![[:alnum:]_$])\s*\(?\s*)?#{RELATION}/i
  QUOTED = /'(?:''|[^'])*'|"(?:[^"]|"")*"/

  HIDDEN = %r{
    (?<![[:alnum:]_$[:^ascii:]])[eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' | "(?:""|[^"])*" |
    (?<![[:alnum:]_$[:^ascii:]])(?<tag>\$(?:[[:alpha:]_[:^ascii:]][[:alnum:]_[:^ascii:]]*)?\$).*?\k<tag> |
    --[^\r\n]* | (?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/)
  }mx
  TRUNCATE = /(?:\A|;)\s*TRUNCATE(?![[:alnum:]_$])(?:\s+TABLE(?![[:alnum:]_$]))?/i
  FIRST = /\G#{TARGET}/
  MORE = /\G\s*\)?\s*\*?\s*,#{TARGET}/
  private_constant :HIDDEN, :TRUNCATE, :FIRST, :MORE

  ALTS = ['UPDATE', 'INSERT INTO', 'DELETE FROM', 'ALTER TABLE', 'DROP TABLE'].freeze
  ALTS_RE = /(?<![[:alnum:]_$])(?:#{ALTS.join('|').gsub(' ', '\\s+')})(?![[:alnum:]_$])#{TARGET}/i

  READS_RE = /(?<![[:alnum:]_$])(?:FROM|JOIN)(?![[:alnum:]_$])#{TARGET}(?=\s|[*,);]|$)/i
  COMMA_SOURCE = /,#{TARGET}(?=\s|[*,);]|$)/i

  private_constant :MODS, :MIXED_MODS, :ALTS, :IDENT, :RELATION, :TARGET, :QUOTED
  private_constant :MODS_RE, :ALTS_RE, :READS_RE, :COMMA_SOURCE

  # Include comma-separated relations even after a JOIN predicate. Later SQL
  # expressions may add conservative dependencies that trigger an extra refresh.
  def self.reads(sql)
    sql = visible(sql)
    first = READS_RE.match(sql)
    return [] unless first
    ids = sql.scan(READS_RE).flatten
    ids.concat(sql[first.end(0)..].scan(COMMA_SOURCE).flatten) if sql.index(',', first.end(0))
    names(ids)
  end

  def self.writes(sql)
    sql = visible(sql)
    ids = sql.scan(ALTS_RE).flatten
    sql.scan(TRUNCATE) do
      item = FIRST.match(sql, Regexp.last_match.end(0))
      while item
        ids << item[1]
        item = MORE.match(sql, item.end(0))
      end
    end
    names(ids)
  end

  def self.modification?(sql)
    return true if MODS_RE.match?(sql)
    return false unless MIXED_MODS.match?(sql)
    return true if %r{/\*|--|\\|\$[[:alnum:]_]*\$}.match?(sql)
    MIXED_MODS.match?(sql.gsub(QUOTED, ' '))
  end

  def self.visible(sql)
    sql.gsub(HIDDEN) { |token| token.start_with?('"') ? token : ' ' }
  end

  def self.names(ids)
    ids.map! { |id| id.start_with?('"') ? id[1...-1].gsub('""', '"') : id.downcase }
    ids.uniq
  end

  private_class_method :names, :visible
end
