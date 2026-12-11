# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

# Read the materialized-view targets of top-level REFRESH commands in a batch.
module Pgtk::Stash::Refresh
  TOKEN = %r{
    (?<![[:alnum:]_$])[eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' | "(?:""|[^"])*" |
    (?<![[:alnum:]_$])(?<tag>\$(?:[[:alpha:]_][[:alnum:]_]*)?\$).*?\k<tag> |
    --[^\r\n]* | (?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/)
  }mx
  IDENT = /[[:alpha:]_][[:alnum:]_$]*|\x01\d+\x01/
  TARGET = /\A\s*refresh\s+materialized\s+view\s+(?:concurrently\s+)?(?:(?:#{IDENT})\s*\.\s*){0,2}(#{IDENT})/i
  private_constant :TOKEN, :IDENT, :TARGET

  def self.targets(sql)
    return [] unless /\brefresh\b/i.match?(sql)
    names = []
    masked =
      sql.gsub(TOKEN) do |token|
        if token.start_with?('"')
          names << token[1...-1].gsub('""', '"')
          " \x01#{names.size - 1}\x01 "
        else
          token.start_with?('--', '/*') ? ' ' : '?'
        end
      end
    masked.split(';').filter_map do |statement|
      target = TARGET.match(statement)&.[](1)
      next unless target
      target.start_with?("\x01") ? names.fetch(Integer(target[1...-1], 10)) : target.downcase
    end
  end

  def self.commits?(sql)
    return false unless sql.include?(';') && /\b(?:commit|end)\b/i.match?(sql)
    sql.gsub(TOKEN) { |t| t.start_with?('--', '/*') ? ' ' : '?' }.split(';').any? do |statement|
      /\A\s*(?:commit|end)\b/i.match?(statement)
    end
  end
end
