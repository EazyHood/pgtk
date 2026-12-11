# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'strscan'

# Recognize plain reads whose apparent write keyword occurs in SQL data or a comment.
module Pgtk::Stash::ReadStatement
  BOUNDARY = /[[:alpha:]_][[:alnum:]_$]*/
  COMMAND = /
    \b(?:insert|delete|update|lock|vacuum|transaction|commit|rollback|reindex|truncate|create|alter|drop|set|
    into|for|call|merge|refresh|current_[a-z_]+|localtime|localtimestamp|session_user|user)\b
  /ix
  private_constant :BOUNDARY, :COMMAND

  def self.code(sql)
    scan = StringScanner.new(sql)
    visible = +''
    until scan.eos?
      if scan.skip(/--[^\r\n]*|[Ee]'(?:''|\\.|[^'\\])*'|'(?:''|[^'])*'|"(?:[^"]|"")*"/m)
        visible << ' '
      elsif scan.skip(%r{/\*})
        return unless comment(scan)
        visible << ' '
      elsif (tag = scan.scan(/\$(?:[[:alpha:]_][[:alnum:]_]*)?\$/))
        return unless scan.scan_until(Regexp.new(Regexp.escape(tag)))
        visible << ' '
      else
        visible << (scan.scan(BOUNDARY) || scan.getch)
      end
    end
    return unless /\A\s*SELECT\b/i.match?(visible)
    return if COMMAND.match?(visible) || /;\s*\S|\(/.match?(visible)
    visible
  end

  def self.comment(scan)
    depth = 1
    until depth.zero?
      return unless scan.scan_until(%r{/\*|\*/})
      depth += scan.matched == '/*' ? 1 : -1
    end
    true
  end
  private_class_method :comment
end
