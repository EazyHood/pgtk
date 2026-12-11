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
      reads = ['SELECT count(*) FROM ONLY book', 'SELECT count(*) FROM ONLY (public.book)']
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
      query = 'SELECT count(*) FROM book CROSS join only category'
      assert_equal('0', stash.exec(query).first.fetch('count'))
      stash.exec('INSERT INTO category VALUES (1)')
      assert_equal('1', stash.exec(query).first.fetch('count'))
    end
  end
end
