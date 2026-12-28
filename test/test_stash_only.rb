# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashOnly < Pgtk::Test
  def test_reads_only_parent_rows
    fake_pool do |pool|
      pool.exec('CREATE TABLE excerpt () INHERITS (book)')
      pool.exec("INSERT INTO excerpt (title) VALUES ('child')")
      stash = Pgtk::Stash.new(pool)
      assert_equal('1', pool.exec('SELECT count(*) FROM book').first.fetch('count'))
      reads = ['SELECT count(*) FROM ONLY book', 'SELECT count(*) FROM ONLY (book)']
      reads.each do |query|
        assert_equal('0', stash.exec(query).first.fetch('count'))
        assert_same(stash.exec(query), stash.exec(query))
      end
      stash.exec("INSERT INTO book (title) VALUES ('parent')")
      reads.each { |query| assert_equal('1', stash.exec(query).first.fetch('count')) }
    end
  end

  def test_refreshes_only_joins
    fake_pool do |pool|
      pool.exec('CREATE TABLE category (id int)')
      pool.exec("INSERT INTO book (title) VALUES ('book')")
      stash = Pgtk::Stash.new(pool)
      query = 'SELECT count(*) FROM book CROSS JOIN ONLY category'
      assert_same(stash.exec(query), stash.exec(query))
      assert_equal('0', stash.exec(query).first.fetch('count'))
      stash.exec('INSERT INTO category VALUES (1)')
      assert_equal('1', stash.exec(query).first.fetch('count'))
    end
  end

  def test_keeps_ordinary_reads_and_writes_unchanged
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      2.times do
        pool.exec("INSERT INTO book (title) VALUES ('old')")
        assert_raises(ArgumentError) { stash.exec("delete from book where title = 'old'") }
        assert_empty(pool.exec('SELECT title FROM book'))
      end
      assert_raises(ArgumentError) { stash.exec('SELECT EXTRACT(YEAR FROM created) FROM public.book') }
    end
  end

  def test_bypasses_untracked_only_reads
    fake_pool do |pool|
      pool.exec('CREATE TABLE category (id int)')
      pool.exec('INSERT INTO category VALUES (1)')
      stash = Pgtk::Stash.new(pool)
      reads = [
        'SELECT count(*) FROM ONLY public.book',
        'SELECT count(*) FROM ONLY (public.book)',
        'SELECT count(*) FROM ONLY category c, ONLY book b',
        'SELECT count(*) FROM category c, only book b',
        'SELECT count(*) FROM category CROSS join only book'
      ]
      reads.each { |q| assert_equal('0', stash.exec(q).first.fetch('count')) }
      stash.exec("INSERT INTO public.book (title) VALUES ('parent')")
      reads.each { |q| assert_equal('1', stash.exec(q).first.fetch('count')) }
    end
  end

  def test_bypasses_untracked_targets
    fake_pool do |pool|
      pool.exec('CREATE TABLE "Category" (id int)')
      stash = Pgtk::Stash.new(pool)
      parent = 'SELECT count(*) FROM only Book'
      joined = 'SELECT count(*) FROM book CROSS JOIN only (public . "Category")'
      assert_equal('0', stash.exec(parent).first.fetch('count'))
      stash.exec("INSERT INTO book (title) VALUES ('parent')")
      assert_equal('1', stash.exec(parent).first.fetch('count'))
      assert_equal('0', stash.exec(joined).first.fetch('count'))
      stash.exec('INSERT INTO "Category" VALUES (1)')
      assert_equal('1', stash.exec(joined).first.fetch('count'))
    end
  end
end
