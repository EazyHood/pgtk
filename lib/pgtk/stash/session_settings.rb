# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# Explicit PostgreSQL configuration commands and functions depend on the session.
module Pgtk::Stash::SessionSettings
  FUNCTION = %r{(?<![\w$])(?:current_setting|set_config)"?\s*(?:\(|/\*|--)}i
  COMMAND = /(?:\A|;)\s*(?:show|reset|set)(?![[:alnum:]_$])/i
  TOKEN = %r{
    (?<![a-zA-Z0-9_$\P{ASCII}])(?<tag>\$(?:[A-Za-z_\P{ASCII}][A-Za-z0-9_\P{ASCII}]*)?\$).*?\k<tag> |
    (?<![[:alnum:]_$])[eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' | "(?:""|[^"])*" |
    --[^\r\n]*(?:\r\n|[\r\n])? | (?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/)
  }mx
  private_constant :FUNCTION, :COMMAND, :TOKEN

  def self.normalized(sql)
    sql.gsub(/#{TOKEN}|\s+/o) { |part| /\A\s/.match?(part) ? ' ' : part }.strip
  end

  def self.executable(sql)
    return unless FUNCTION.match?(sql) || /\b(?:show|reset|set)\b|\bU&"/i.match?(sql)
    code =
      sql.gsub(TOKEN) do |token|
        if token.match?(/\A"(?:current_setting|set_config)"\z/i)
          token[1...-1]
        else
          token.start_with?('--', '/*') ? ' ' : '?'
        end
      end
    code.gsub(/\s+/, ' ') if COMMAND.match?(code) || FUNCTION.match?(code) || /\bU&"/i.match?(sql)
  end
end
