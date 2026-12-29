# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../pgtk'

class Pgtk::Stash
  private

  # A user trigger can write to a table not named in the triggering SQL.
  # Discover trigger sources with the other dependencies at startup.
  def triggers!
    sources = @pool.exec(<<~SQL).map { |row| row['relname'] }
      SELECT DISTINCT c.relname
      FROM pg_catalog.pg_trigger t
      JOIN pg_catalog.pg_class c ON t.tgrelid = c.oid
      WHERE NOT t.tgisinternal
    SQL
    @entrance.with_write_lock do
      @stash[:triggers] = sources
      @stash[:tables][:trigger] = @stash[:queries].keys unless sources.empty?
    end
  end

  # A refill can read the pre-commit rows on another connection.
  def committed(state)
    @entrance.with_write_lock { expire(:trigger, Time.now) } if state[:triggered]
  end

  # Share a single dependency across reads when trigger targets are unknown.
  def dependencies(query)
    tables = query.scan(READS_RE).flatten
    tables.uniq!
    tables << :trigger unless tables.empty? || @stash[:triggers].to_a.empty?
    tables
  end
end
