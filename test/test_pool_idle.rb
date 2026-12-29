# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative 'test__helper'

# A returned slot must not keep a lock until its next checkout.
class TestPoolIdle < Pgtk::Test
  def test_releases_locks_from_an_unfinished_batch
    fake_pool(2) do |pool|
      pool.exec("BEGIN; INSERT INTO book (title) VALUES ('draft')")
      pool.transaction do |txn|
        txn.exec('LOCK TABLE book IN ACCESS EXCLUSIVE MODE NOWAIT')
        assert_empty(txn.exec('SELECT * FROM book'))
      end
      assert_empty(pool.exec('SELECT * FROM book'))
    end
  end

  def test_releases_locks_after_a_nonlocal_exit
    fake_pool(2) do |pool|
      assert_equal(
        :done,
        catch(:stop) do
          pool.exec('BEGIN; LOCK TABLE book IN ACCESS EXCLUSIVE MODE') { throw(:stop, :done) }
        end
      )
      pool.transaction { |txn| txn.exec('LOCK TABLE book IN ACCESS EXCLUSIVE MODE NOWAIT') }
    end
  end

  def test_returns_the_slot_when_rollback_fails
    fake_pool do |pool|
      conn = pool.instance_variable_get(:@pool).map(&:itself).first
      original = conn.method(:exec)
      failback =
        lambda do |sql, &block|
          raise(IOError, 'lost reply') if sql == 'ROLLBACK'
          original.call(sql, &block)
        end
      conn.stub(:exec, failback) do
        assert_equal(:out, catch(:quit) { pool.exec('BEGIN') { throw(:quit, :out) } })
      end
      assert_equal('7', pool.exec('SELECT 7 AS n').first['n'])
    end
  end

  def test_keeps_completed_batches_and_transactions
    fake_pool(2) do |pool|
      pool.exec("BEGIN; INSERT INTO book (title) VALUES ('one'); COMMIT")
      pool.transaction { |txn| txn.exec("INSERT INTO book (title) VALUES ('two')") }
      assert_equal(%w[one two], pool.exec('SELECT title FROM book ORDER BY title').map { |r| r['title'] })
    end
  end
end
