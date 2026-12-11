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
  WRITE = /(?<![[:alnum:]_$])(?:insert|update|delete|merge|into|call)(?![[:alnum:]_$])/i
  private_constant :HIDDEN, :NAME, :SAMPLE, :WRITE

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
    statements = words.split(';').reject { |s| s.strip.empty? }
    statements.all? { |s| /\A\s*(?:select|with|table)\b/i.match?(s) && !WRITE.match?(s) } && SAMPLE.match?(words)
  end
end
