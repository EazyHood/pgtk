# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'strscan'

# Locate the target of each MERGE command, including commands following WITH or another statement.
module Pgtk::Stash::Merges
  IDENT = /"(?:[^"]|"")*"|[[:alpha:]_][[:alnum:]_$]*/
  private_constant :IDENT

  def self.targets(sql)
    parts = tokens(sql)
    parts.each_index.filter_map do |i|
      next unless parts[i].casecmp?('merge') && parts[i + 1]&.casecmp?('into')
      i += 2
      if parts[i]&.casecmp?('only')
        i += 1
        i += 1 if parts[i] == '('
      end
      i += 2 while parts[i + 1] == '.'
      name = parts[i]
      next unless name && /\A(?:#{IDENT})\z/o.match?(name)
      name.start_with?('"') ? name[1...-1].gsub('""', '"') : name.downcase
    end
  end

  def self.tokens(sql)
    scan = StringScanner.new(sql)
    parts = []
    until scan.eos?
      next if scan.skip(/\s+|--[^\r\n]*/)
      if scan.skip(%r{/\*})
        comment(scan)
      elsif (tag = scan.scan(/\$(?:[[:alpha:]_][[:alnum:]_]*)?\$/))
        scan.terminate unless scan.skip_until(Regexp.new(Regexp.escape(tag)))
        parts << '?'
      else
        parts << (scan.scan(/[Ee]'(?:''|\\.|[^'\\])*'|'(?:''|[^'])*'|#{IDENT}/mo) || scan.getch)
      end
    end
    parts
  end

  def self.comment(scan)
    depth = 1
    depth += scan.matched == '/*' ? 1 : -1 while depth.positive? && scan.scan_until(%r{/\*|\*/})
    scan.terminate unless depth.zero?
  end
  private_class_method :comment, :tokens
end
