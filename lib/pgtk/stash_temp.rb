# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../pgtk'

class Pgtk::Stash
  private

  def temporary(sql)
    found = %r{
    \A (?<gap>\s++|--[^\r\n]*|(?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/))*
    CREATE \g<gap>+ (?:(?:LOCAL|GLOBAL) \g<gap>+)? TEMP(?:ORARY)? \g<gap>+ TABLE \g<gap>+
    (?:IF \g<gap>+ NOT \g<gap>+ EXISTS \g<gap>+)? (?<table>#{IDENT})\b
    }iox.match(sql)
    found[:table] if found
  end
end
