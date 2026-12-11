# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

# Identify every relation named by a PostgreSQL DROP TABLE statement.
module Pgtk::Stash::DropTables
  IDENT = /"(?:[^"]|"")+"|[[:alpha:]_][[:alnum:]_$]*/
  RELATION = /(?:\A|,)\s*(?:#{IDENT}\s*\.\s*)?(#{IDENT})/
  PREFIX = /\ADROP\s+TABLE\s+(?:IF\s+EXISTS\s+)?/i
  private_constant :IDENT, :RELATION, :PREFIX

  # Get cache table names, omitting each optional schema qualifier.
  # @param [String] sql Normalized SQL statement
  # @return [Array<String>, nil] Names in the statement, or nil for a different command
  def self.names(sql)
    prefix = PREFIX.match(sql)
    return unless prefix
    sql[prefix.end(0)..].scan(RELATION).map do |(name)|
      name.start_with?('"') ? name[1...-1].gsub('""', '"') : name.downcase
    end
  end
end
