# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'strscan'

# Names of the explicit relation targets in PostgreSQL TRUNCATE.
module Pgtk::Stash::TruncateTables
  IDENT = /"(?:[^"]|"")+"|[[:alpha:]_][[:alnum:]_$]*/
  private_constant :IDENT

  def self.names(sql)
    return unless %r{\A\s*(?:TRUNCATE\b|--|/\*)}i.match?(sql)
    scan = StringScanner.new(sql)
    space(scan)
    return unless scan.skip(/TRUNCATE\b/i)
    space(scan)
    scan.skip(/TABLE\b/i)
    targets = []
    loop do
      space(scan)
      scan.skip(/ONLY\b/i)
      space(scan)
      name = relation(scan)
      break unless name
      targets << name
      scan.skip(/\*/)
      space(scan)
      break unless scan.skip(/,/)
    end
    targets
  end

  def self.relation(scan)
    loop do
      name = scan.scan(IDENT)
      return unless name
      space(scan)
      next if scan.skip(/\./) && space(scan)
      return name.start_with?('"') ? name[1...-1].gsub('""', '"') : name.downcase
    end
  end

  def self.space(scan)
    loop do
      scan.skip(/\s+/)
      next if scan.skip(/--[^\r\n]*/)
      return true unless scan.skip(%r{/\*})
      depth = 1
      until depth.zero?
        return false unless scan.scan_until(%r{/\*|\*/})
        depth += scan.matched == '/*' ? 1 : -1
      end
    end
  end

  private_class_method :relation, :space
end
