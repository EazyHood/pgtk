# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../pgtk'

class Pgtk::Stash
  SOURCE = %r{
    (?<![a-zA-Z0-9_$\P{ASCII}])(?<tag>\$(?:[A-Za-z_\P{ASCII}][A-Za-z0-9_\P{ASCII}]*)?\$).*?\k<tag> |
    (?<![[:alnum:]_$])[eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' | "(?:""|[^"])*" |
    --[^\r\n]* | (?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/) |
    [[:alnum:]_$]+ | \S
  }mx
  private_constant :SOURCE

  private

  # Commas start a new source only inside the current FROM list.
  def catalog?(sql)
    return false unless /pg_|information_schema/i.match?(sql)
    lists = [false]
    source = false
    sql.scan(SOURCE) do
      token = Regexp.last_match[0]
      next if token.start_with?('--', '/*')
      case token.downcase
      when '('
        lists << false
      when ')'
        lists.pop if lists.size > 1
      when 'from', 'join'
        lists[-1] = true
        source = true
        next
      when 'where', 'group', 'having', 'window', 'order', 'limit', 'offset', 'union', 'intersect', 'except', ';'
        lists[-1] = false
      when ','
        source = lists.last
        next
      when 'only', 'lateral'
        next if source
      else
        return true if source && /\A"?(?:pg_|information_schema"?\z)/i.match?(token)
      end
      source = false
    end
    false
  end
end
