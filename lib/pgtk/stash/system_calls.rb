# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

# Recognize PostgreSQL function reads without treating them as table writes.
module Pgtk::Stash::SystemCalls
  CALL = /(?<![[:alnum:]_$])pg_[[:alnum:]_]+"?\s*\(/i
  SELECT = /\A\s*SELECT\b/i
  private_constant :CALL, :SELECT

  def self.read?(query)
    return false unless SELECT.match?(query) && CALL.match?(query)
    return true if %r{--|/\*|\\|\$[[:alnum:]_]*\$}.match?(query)
    CALL.match?(
      query.gsub(/'(?:''|[^'])*'|"(?:[^"]|"")*"/) do |token|
        token.match?(/\A"pg_[[:alnum:]_]+"\z/i) ? token : ' '
      end
    )
  end

  def self.modification?(query)
    !SELECT.match?(query) && /(^|\s)pg_[a-z_]+\(/.match?(query)
  end
end
