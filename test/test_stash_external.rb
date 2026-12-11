# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashExternal < Pgtk::Test
  def test_reads_externally_written_rows
    fake_pool do |pool|
      pool.exec('CREATE TABLE shelf (id INT)')
      pool.exec('INSERT INTO shelf VALUES (1)')
      pool.exec("INSERT INTO book (title) VALUES ('first')")
      stash = Pgtk::Stash.new(pool, volatile: [:book])
      queries = [
        'SELECT title FROM book',
        'SELECT title FROM shelf JOIN public."book" ON true',
        'SELECT title FROM shelf, public.Book',
        'SELECT title FROM shelf JOIN ONLY public.book ON true'
      ]
      queries.each { |q| assert_equal(['first'], stash.exec(q).map { |r| r.fetch('title') }) }
      pool.exec("UPDATE book SET title = 'second'")
      queries.each { |q| assert_equal(['second'], stash.exec(q).map { |r| r.fetch('title') }) }
    end
  end

  def test_preserves_unrelated_cached_reads
    fake_pool do |pool|
      pool.exec('CREATE TABLE shelf (book TEXT)')
      pool.exec("INSERT INTO shelf VALUES ('book')")
      stash = Pgtk::Stash.new(pool, volatile: ['book'])
      q = "SELECT book AS title FROM shelf WHERE book = 'FROM book'"
      assert_same(stash.exec(q), stash.exec(q))
      ordinary = Pgtk::Stash.new(pool)
      query = 'SELECT title FROM book'
      assert_same(ordinary.exec(query), ordinary.exec(query))
    end
  end

  def test_preserves_the_exclusion_in_transactions
    fake_pool(2) do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('old')")
      Pgtk::Stash.new(pool, volatile: ['book']).transaction do |tx|
        query = 'SELECT title FROM book'
        assert_equal([{ 'title' => 'old' }], tx.exec(query))
        pool.exec("UPDATE book SET title = 'new'")
        assert_equal([{ 'title' => 'new' }], tx.exec(query))
        true
      end
    end
  end
end
