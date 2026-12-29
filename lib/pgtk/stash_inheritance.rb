# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../pgtk'

class Pgtk::Stash
  private

  # Discover table inheritance. A write to a partition can affect
  # reads on its ancestors, and a parent write can reach any descendant.
  def inheritance!
    ticket = Object.new
    @entrance.with_write_lock { @stash[:discovery] = ticket }
    parents = Hash.new { |h, k| h[k] = [] }
    children = Hash.new { |h, k| h[k] = [] }
    @pool.exec(<<~SQL).each do |row|
      SELECT p.relname AS parent, c.relname AS child
      FROM pg_catalog.pg_inherits i
      JOIN pg_catalog.pg_class p ON i.inhparent = p.oid
      JOIN pg_catalog.pg_class c ON i.inhrelid = c.oid
      WHERE p.relkind IN ('r', 'p')
    SQL
      parents[row['child']] << row['parent']
      children[row['parent']] << row['child']
    end
    links =
      (parents.keys | children.keys).to_h do |table|
        [table, transitive(table, parents, []) | transitive(table, children, [])]
      end
    @entrance.with_write_lock do
      @stash[:inheritance] = links if @stash[:discovery].equal?(ticket)
    end
  end

  # A new link can route writes through a relation absent at startup.
  def repartitioned?(sql)
    sql.match?(/\A(?:CREATE|ALTER) TABLE .*?\b(?:PARTITION OF|ATTACH PARTITION|DETACH PARTITION|INHERITS?)\b/i)
  end

  # A line comment must end before Stash folds whitespace.
  def unprefixed(sql)
    return sql unless sql.lstrip.start_with?('/*', '--')
    statement = sql
    loop do
      rest = statement.sub(%r{\A\s*(?:(?<block>/\*(?:[^*/]++|/(?!\*)|\*(?!/)|\g<block>)*\*/)|--[^\r\n]*)}, '')
      break if rest == statement
      statement = rest
    end
    statement.match?(/\A\s*(?:CREATE|ALTER)\s+TABLE\b/i) ? statement : sql
  end

  def related(tables)
    maps = [@stash[:inheritance]]
    maps << @stash[:shared][:inheritance] if @stash[:shared]
    tables | maps.flat_map { |links| tables.flat_map { |table| links.fetch(table, []) } }
  end
end
