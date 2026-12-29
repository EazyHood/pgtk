# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../pgtk'

class Pgtk::Stash
  PATH_TOKEN = %r{
    (?<![a-zA-Z0-9_$\P{ASCII}])(?<tag>\$(?:[A-Za-z_\P{ASCII}][A-Za-z0-9_\P{ASCII}]*)?\$).*?\k<tag> |
    (?<![[:alnum:]_$])[eE]'(?:''|\\.|[^'\\])*' | '(?:''|[^'])*' | "(?:""|[^"])*" |
    --[^\r\n]* | (?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/)
  }mx
  private_constant :PATH_TOKEN

  private

  def masked(sql)
    sql.gsub(PATH_TOKEN) do |token|
      next ' ' if token.start_with?('--', '/*')
      token.casecmp?('"search_path"') ? ' search_path ' : '?'
    end
  end

  def relocation?(sql)
    return false unless /search_path|schema|reset|discard|u&"/i.match?(sql)
    setting = /(?:search_path\b|u&)/i
    /(?:\A|;)\s*(?:set\s+(?:(?:session|local)\s+)?(?:#{setting}|schema\b)|
      reset\s+(?:#{setting}|all\b)|discard\s+all\b)/iox.match?(masked(sql))
  end

  def expire(affected)
    now = Time.now
    @entrance.with_write_lock do
      affected.each do |t|
        @stash[:table_inflight][t] -= 1
        old = @stash[:table_mod][t]
        stamp = old && old >= now ? old + Rational(1, 1_000_000_000) : now
        @stash[:table_mod][t] = stamp
        @stash[:tables][t]&.each do |q|
          @stash[:queries][q]&.each_key do |key|
            @stash[:queries][q][key][:stale] = stamp
          end
        end
      end
    end
  end
end
