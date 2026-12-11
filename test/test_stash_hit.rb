# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashHit < Pgtk::Test
  def test_returns_an_evicted_hit
    fake_pool do |pool|
      entrance = Concurrent::ReentrantReadWriteLock.new
      stash = Pgtk::Stash.new(pool, entrance:)
      query = 'SELECT count(*) FROM book'
      result = stash.exec(query)
      lock = entrance.method(:with_write_lock)
      evict =
        lambda do |&operation|
          lock.call { stash.__send__(:evict, query) }
          lock.call(&operation)
        end
      entrance.stub(:with_write_lock, evict) { assert_same(result, stash.exec(query)) }
      refute_same(result, stash.exec(query))
    end
  end

  def test_reports_new_entries
    fake_pool do |pool|
      stash = Pgtk::Stash.new(pool)
      report = nil
      record = stash.method(:bump)
      inspect =
        lambda do |query, key|
          report = stash.dump
          record.call(query, key)
        end
      stash.stub(:bump, inspect) { stash.exec('SELECT count(*) FROM book') }
      assert_includes(report, 'SELECT count(*) FROM book')
    end
  end
end
