# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashCopies < Pgtk::Test
  def test_isolates_edits_to_cached_rows
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('initial')")
      stash = Pgtk::Stash.new(pool, copy: true)
      query = 'SELECT title, NULL AS absent FROM book'
      first = stash.exec(query)
      first.first.fetch('title').replace('edited')
      first.first.delete('absent')
      first.clear
      pool.exec("UPDATE book SET title = 'changed outside stash'")
      assert_equal([{ 'title' => 'initial', 'absent' => nil }], stash.exec(query))
      stash.exec("UPDATE book SET title = 'refreshed'")
      assert_equal('refreshed', stash.exec(query).first.fetch('title'))
      shared = Pgtk::Stash.new(pool)
      assert_same(shared.exec(query), shared.exec(query))
    end
  end

  def test_detaches_transaction_results
    fake_pool do |pool|
      pool.exec("INSERT INTO book (title) VALUES ('original')")
      stash = Pgtk::Stash.new(pool, copy: true)
      query = 'SELECT title FROM book WHERE title = $1'
      stash.transaction do |txn|
        first = txn.exec(query, ['original'], 1)
        assert_equal(Encoding::BINARY, first.first.fetch('title').encoding)
        first.first.fetch('title').clear
        assert_equal('original'.b, txn.exec(query, ['original'], 1).first.fetch('title'))
      end
      assert_equal('original', stash.exec(query, ['original'], 1).first.fetch('title'))
    end
  end

  def test_detaches_nested_decoded_values
    value = ['payload']
    value << value
    rows = [{ 'decoded' => { 'x' => value, 'y' => value } }]
    pool = Object.new
    pool.define_singleton_method(:exec) { |*| rows }
    stash = Pgtk::Stash.new(pool, copy: true)
    query = 'SELECT decoded FROM book'
    result = stash.exec(query).first.fetch('decoded')
    assert_same(result['x'], result['y'])
    assert_same(result['x'], result['x'].last)
    result['x'].first.replace('edited')
    assert_equal('payload', stash.exec(query).first.dig('decoded', 'x', 0))
    assert_equal('payload', rows.first.dig('decoded', 'x', 0))
  end
end
