# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# A database transaction has its own view of the rows. Its reads and writes
# must reach the same connection until PostgreSQL commits or rolls them back.
class Pgtk::Stash::Txn < Pgtk::Stash
  def exec(query, params = [], result = 0)
    @pool.exec(query, params, result)
  end

  def self.run(pool, stash, loog, entrance)
    pending = false
    pool.transaction do |session|
      yield(new(session, stash:, loog:, entrance:)).tap do
        entrance.with_write_lock do
          stash[:committing] = stash.fetch(:committing, 0) + 1
          pending = true
        end
      end
    end.tap { expire(stash, entrance) }
  ensure
    entrance.with_write_lock { stash[:committing] -= 1 } if pending
  end

  def self.lookup(stash, pure, key)
    generation = stash[:table_mod][:transaction]
    return [generation, nil, true] if stash.fetch(:committing, 0).positive?
    entry = stash.dig(:queries, pure, key)
    rows = entry&.dig(:ret)
    return [generation, nil, false] if rows.nil? || entry[:stale] || entry[:generation] != generation
    [generation, rows, false]
  end

  def self.stale(entry, stash)
    generation = stash[:table_mod][:transaction]
    return entry[:stale] if entry[:generation] == generation
    [generation.last, entry[:stale]].compact.max
  end

  # Advance the shared generation after a commit. Its time governs delayed refills.
  def self.expire(stash, entrance)
    entrance.with_write_lock do
      stash[:table_mod][:transaction] = [(stash[:table_mod][:transaction]&.first || 0) + 1, Time.now].freeze
    end
  end
end
