# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

# A database transaction has its own view of the rows. Its reads and writes
# must reach the same connection until PostgreSQL commits or rolls them back.
class Pgtk::Stash::Txn < Pgtk::Stash
  def exec(query, params = [], result = 0)
    @pool.exec(query, params, result)
  end

  # Drop cached results after a commit and invalidate in-flight snapshots.
  def self.expire(stash, entrance)
    entrance.with_write_lock do
      stash[:table_mod][:transaction] = (stash[:table_mod][:transaction] || 0) + 1
      stash[:queries].clear
      stash[:tables].clear
    end
  end
end
