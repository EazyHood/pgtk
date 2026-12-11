# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

# Match SELECT statements that ask PostgreSQL to draw a table sample.
module Pgtk::Stash::SampledRead
  HIDDEN = %r{
    (?<![[:alnum:]_$])[eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' |
    (?:[uU]&)?"(?:""|[^"])*" |
    (?<![[:alnum:]_$])(?<tag>\$(?:[[:alpha:]_][[:alnum:]_]*)?\$).*?\k<tag> |
    --[^\r\n]* | (?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/)
  }mx
  NAME = /[[:alpha:]_][[:alnum:]_$]*/
  SAMPLE = /(?<![[:alnum:]_$])tablesample\s+#{NAME}(?:\s*\.\s*#{NAME})?\s*\(/i
  READ = /\A\s*(?:\(\s*)*(?:select|with|table|values)\b/i
  WRITE_CTE = /(?<![[:alnum:]_$])as\s*(?:(?:not\s+)?materialized\s*)?\(\s*(?:insert|delete|update|merge)\b/i
  INTO = /(?<![[:alnum:]_$])into\s+[[:alpha:]_]/i
  LABEL = /(?<![[:alnum:]_$])as\s+into(?![[:alnum:]_$])/i
  private_constant :HIDDEN, :NAME, :SAMPLE, :READ, :WRITE_CTE, :INTO, :LABEL

  def self.match?(sql)
    return false unless /\btablesample\b/i.match?(sql)
    words =
      sql.gsub(HIDDEN) do |token|
        if token.start_with?('--', '/*')
          ' '
        elsif token.start_with?('"') || /\A[uU]&"/.match?(token)
          ' identifier '
        else
          '?'
        end
      end
    return false unless SAMPLE.match?(words)
    words.split(';').all? do |statement|
      next true if statement.strip.empty?
      READ.match?(statement) && !WRITE_CTE.match?(statement) && !INTO.match?(statement.gsub(LABEL, ' '))
    end
  end
end
