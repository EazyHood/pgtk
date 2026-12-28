# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashPrepared < Pgtk::Test
  BOOKS = 'SELECT title FROM book ORDER BY id'

  def test_reads_the_result_and_expiration_together
    fake_pool do |pool|
      pool.exec('PREPARE add_book(text) AS INSERT INTO book (title) VALUES ($1)')
      lock = Concurrent::ReentrantReadWriteLock.new
      data = { queries: {}, tables: {} }
      stash = Pgtk::Stash.new(pool, stash: data, entrance: lock)
      stash.exec("INSERT INTO book (title) VALUES ('old')")
      assert_equal('old', stash.exec(BOOKS).first['title'])
      stash.exec("UPDATE book SET title = 'current'")
      writer = nil
      data.define_singleton_method(:dig) do |*keys|
        super(*keys).tap do
          next if writer || keys.first != :queries
          available = Queue.new
          writer =
            Thread.new do
              acquired = lock.try_write_lock
              lock.release_write_lock if acquired
              available << acquired
              stash.exec("EXECUTE add_book('later')")
            end
          writer.value if available.pop
        end
      end
      assert_equal('current', stash.exec(BOOKS).first['title'])
      writer.value
      assert_equal(%w[current later], stash.exec(BOOKS).map { |row| row['title'] })
    end
  end

  def test_expires_prepared_writes
    fake_pool do |pool|
      pool.exec('PREPARE add_book(text) AS INSERT INTO book (title) VALUES ($1)')
      stash = Pgtk::Stash.new(pool)
      assert_empty(stash.exec(BOOKS))
      2.times { stash.exec(['/* insert */ ExEcUtE', "add_book('A  B')"]) }
      assert_equal([{ 'title' => 'A  B' }] * 2, stash.exec(BOOKS))
      assert_same(stash.exec(BOOKS), stash.exec(BOOKS))
    end
  end

  def test_reuses_a_deallocated_name
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      statement = 'PREPARE books AS SELECT title FROM book'
      stash.exec(statement)
      stash.exec('DEALLOCATE books')
      stash.exec(statement)
      assert_empty(stash.exec('EXECUTE books'))
      query = "SELECT '; EXECUTE books' AS text FROM book /* ; PREPARE ignored */"
      assert_same(stash.exec(query), stash.exec(query))
    end
  end

  def test_expires_writes_at_commit
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      assert_empty(stash.exec(BOOKS))
      stash.transaction do |session|
        session.exec("PREPARE put AS INSERT INTO book (title) VALUES ('new')")
        session.exec('EXECUTE put')
        assert_equal([{ 'title' => 'new' }], session.exec(BOOKS))
      end
      assert_equal([{ 'title' => 'new' }], stash.exec(BOOKS))
    end
  end
end
