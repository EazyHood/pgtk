# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'delegate'
require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashProcedures < Pgtk::Test
  BOOKS = 'SELECT title FROM book ORDER BY id'
  PROCEDURE = <<~SQL
    CREATE PROCEDURE add_book(text) LANGUAGE SQL AS $body$
      INSERT INTO book (title) VALUES ($1)
    $body$
  SQL

  def test_reads_the_result_and_expiration_together
    fake_pool do |pool|
      pool.exec(PROCEDURE)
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
              stash.exec("CALL add_book('later')")
            end
          writer.value if available.pop
        end
      end
      assert_equal('current', stash.exec(BOOKS).first['title'])
      writer.value
      assert_equal(%w[current later], stash.exec(BOOKS).map { |row| row['title'] })
    end
  end

  def test_rejects_dispatch_from_another_thread
    fake_pool do |pool|
      pool.exec(PROCEDURE)
      ready = Queue.new
      resume = Queue.new
      stash = Pgtk::Stash.new(paused(pool, ready, resume))
      writer = nil
      stash.transaction do |session|
        writer =
          Thread.new do
            session.exec("CALL add_book('delayed')")
            :executed
          rescue IOError
            ready << :rejected
            :rejected
          end
        ready.pop(timeout: 5)
      end
      assert_empty(stash.exec(BOOKS))
      resume << true
      assert_equal(:rejected, writer.value)
      assert_empty(pool.exec(BOOKS))
    ensure
      resume << true if resume
    end
  end

  def test_executes_every_call_and_expires_its_writes
    fake_pool do |pool|
      pool.exec(PROCEDURE)
      stash = Pgtk::Stash.new(pool)
      assert_empty(stash.exec(BOOKS))
      2.times { stash.exec(['/* execute */ CaLl', 'public.add_book($1)'], ['A  B']) }
      assert_equal([{ 'title' => 'A  B' }] * 2, stash.exec(BOOKS))
      stash.exec("SELECT 1; -- another statement\n CALL add_book('C')")
      assert_equal('C', stash.exec(BOOKS).last.fetch('title'))
      assert_equal(3, stash.exec(BOOKS).size)
    end
  end

  def test_expires_anonymous_writes
    fake_pool do |pool|
      pool.exec(PROCEDURE)
      stash = Pgtk::Stash.new(pool)
      assert_empty(stash.exec(BOOKS))
      stash.exec("DO $body$ BEGIN CALL add_book('two  spaces'); END $body$")
      assert_equal([{ 'title' => 'two  spaces' }], stash.exec(BOOKS))
      query = "SELECT '; CALL add_book()' AS note, $$; DO$$ FROM book /* ; CALL ignored() */"
      assert_same(stash.exec(query), stash.exec(query))
      assert_same(stash.exec(BOOKS), stash.exec(BOOKS))
    end
  end

  def test_respects_the_transaction_boundary
    fake_pool(2) do |pool|
      pool.exec(PROCEDURE)
      stash = Pgtk::Stash.new(pool)
      assert_empty(stash.exec(BOOKS))
      stash.transaction do |session|
        session.exec("CALL add_book('committed')")
        assert_equal([{ 'title' => 'committed' }], session.exec(BOOKS))
        assert_empty(stash.exec(BOOKS))
      end
      assert_equal([{ 'title' => 'committed' }], stash.exec(BOOKS))
      catch(:cancel) do
        stash.transaction do |session|
          session.exec("CALL add_book('temporary')")
          assert_equal(2, session.exec(BOOKS).size)
          throw(:cancel)
        end
      end
      assert_equal([{ 'title' => 'committed' }], stash.exec(BOOKS))
      assert_same(stash.exec(BOOKS), stash.exec(BOOKS))
    end
  end

  def test_rejects_a_call_after_a_transaction
    fake_pool do |pool|
      pool.exec(PROCEDURE)
      stash = Pgtk::Stash.new(pool)
      previous = stash.transaction { |session| session }
      assert_raises(IOError) { previous.exec("CALL add_book('late')") }
      assert_empty(stash.exec(BOOKS))
      assert_same(stash.exec(BOOKS), stash.exec(BOOKS))
    end
  end

  def test_discards_a_read_fetched_before_the_call
    fake_pool do |pool|
      pool.exec(PROCEDURE)
      proxy = SimpleDelegator.new(pool)
      stash = Pgtk::Stash.new(proxy)
      pending = true
      proxy.define_singleton_method(:exec) do |query, *args|
        pool.exec(query, *args).tap do
          if pending && query == BOOKS
            pending = false
            stash.exec("CALL add_book('later')")
          end
        end
      end
      assert_empty(stash.exec(BOOKS))
      assert_equal([{ 'title' => 'later' }], stash.exec(BOOKS))
    end
  end

  def test_expires_partial_commits_on_failure
    fake_pool do |pool|
      pool.exec(<<~SQL)
        CREATE PROCEDURE partial() LANGUAGE plpgsql AS $body$
          BEGIN
            INSERT INTO book (title) VALUES ('earlier');
            COMMIT;
            RAISE EXCEPTION 'second step failed';
          END
        $body$
      SQL
      stash = Pgtk::Stash.new(pool)
      assert_empty(stash.exec(BOOKS))
      assert_raises(PG::RaiseException) { stash.exec('CALL partial()') }
      assert_equal([{ 'title' => 'earlier' }], stash.exec(BOOKS))
      assert_same(stash.exec(BOOKS), stash.exec(BOOKS))
    end
  end

  private

  def paused(pool, ready, resume)
    SimpleDelegator.new(pool).tap do |proxy|
      proxy.define_singleton_method(:transaction) do |&block|
        pool.transaction do |txn|
          session = SimpleDelegator.new(txn)
          session.define_singleton_method(:exec) do |*args|
            ready << :paused
            resume.pop
            txn.exec(*args)
          end
          block.call(session)
        end
      end
    end
  end
end
