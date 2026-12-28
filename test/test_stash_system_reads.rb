# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashSystemReads < Pgtk::Test
  def test_reads_system_state_without_cache_locks
    fake_pool do |pool|
      calls = []
      lock = Concurrent::ReentrantReadWriteLock.new
      lock.define_singleton_method(:with_write_lock) do |&block|
        calls << :write
        super(&block)
      end
      stash = Pgtk::Stash.new(pool, entrance: lock)
      queries = [
        '(SELECT pg_backend_pid())',
        'WITH x AS (SELECT 1) SELECT pg_backend_pid()',
        'WITH x AS (SELECT 1) SELECT pg_catalog.pg_backend_pid()',
        'SELECT pg_backend_pid() AS value',
        'select (pg_catalog.PG_BACKEND_PID ()) AS value',
        'SELECT pg_catalog."pg_backend_pid"() AS value',
        '/* diagnostics */ SELECT pg_catalog.pg_backend_pid() AS value',
        'SELECT pg_backend_pid /* outer /* inner */ comment */ () AS value'
      ]
      queries.each do |sql|
        first = stash.exec(sql)
        assert_operator(Integer(first.first.values.first, 10), :>, 0)
        refute_same(first, stash.exec(sql))
      end
      assert_empty(calls)
    end
  end

  def test_detects_writes_after_system_calls
    statements = [
      "insert into book (title) values ('one')",
      "update book set title = 'one'",
      'delete from book',
      'merge into book using x on true when matched then delete'
    ]
    statements.each do |sql|
      assert_equal(:modify, Pgtk::Stash::SystemCalls.route("WITH x AS (SELECT pg_backend_pid()) #{sql}"))
    end
  end

  def test_preserves_write_invalidation
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('start')")
      stash = Pgtk::Stash.new(pool)
      query = "SELECT title, 'example pg_backend_pid()' AS doc FROM book"
      assert_same(stash.exec(query), stash.exec(query))
      stash.exec('UPDATE book SET title = pg_backend_pid()::text')
      assert_operator(Integer(stash.exec(query).first.fetch('title'), 10), :>, 0)
    end
  end
end
