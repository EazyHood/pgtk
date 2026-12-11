# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'strscan'

# Identify every relation named by a PostgreSQL DROP TABLE statement.
module Pgtk::Stash::DropTables
  IDENT = /"(?:[^"]|"")+"|[[:alpha:]_][[:alnum:]_$]*/
  private_constant :IDENT

  # Get cache table names, omitting each optional schema qualifier.
  # @param [String] sql Normalized SQL statement
  # @return [Array<String>, nil] Names in the statement, or nil for a different command
  def self.names(sql)
    scanner = StringScanner.new(sql)
    return unless scanner.skip(/\ADROP\b/i)
    space(scanner)
    return unless scanner.skip(/TABLE\b/i)
    space(scanner)
    if scanner.skip(/IF\b/i)
      space(scanner)
      return unless scanner.skip(/EXISTS\b/i)
    end
    names = []
    loop do
      space(scanner)
      name = scanner.scan(IDENT)
      break unless name
      space(scanner)
      if scanner.skip(/\./)
        space(scanner)
        name = scanner.scan(IDENT)
        break unless name
        space(scanner)
      end
      names << (name.start_with?('"') ? name[1...-1].gsub('""', '"') : name.downcase)
      break unless scanner.skip(/,/)
    end
    names
  end

  # PostgreSQL permits nested block comments between relation names.
  def self.space(scanner)
    loop do
      scanner.skip(/\s+/)
      break unless scanner.skip(%r{/\*})
      depth = 1
      until depth.zero?
        return unless scanner.scan_until(%r{/\*|\*/})
        depth += scanner.matched == '/*' ? 1 : -1
      end
    end
  end
  private_class_method :space
end
