# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/stash'
require_relative 'test__helper'

class TestStashTransaction < Pgtk::Test
  COUNT = 'SELECT count(*) FROM book'
  INSERT = "INSERT INTO book (title) VALUES ('transaction')"

  def test_isolates_rolled_back_rows
    fake_pool(2) do |pool|
      stash = Pgtk::Stash.new(pool)
      assert_raises(RuntimeError) do
        stash.transaction do |tx|
          tx.exec(INSERT)
          assert_equal('1', tx.exec(COUNT).first.fetch('count'))
          assert_equal('0', stash.exec(COUNT).first.fetch('count'))
          raise(RuntimeError, 'roll back')
        end
      end
      assert_equal('0', stash.exec(COUNT).first.fetch('count'))
    end
  end

  def test_reads_committed_rows
    fake_pool(2) do |pool|
      stash = Pgtk::Stash.new(pool)
      stash.transaction do |tx|
        tx.exec(INSERT)
        assert_equal('0', stash.exec(COUNT).first.fetch('count'))
        tx.exec(COUNT).first.fetch('count')
      end.then { |count| assert_equal('1', count) }
      assert_equal('1', stash.exec(COUNT).first.fetch('count'))
      assert_same(stash.exec(COUNT), stash.exec(COUNT))
    end
  end

  def test_refreshes_overlapping_reads
    fake_pool(2) do |pool|
      stash = Pgtk::Stash.new(pool)
      writer =
        Fiber.new do
          stash.transaction do |tx|
            tx.exec(INSERT)
            Fiber.yield
          end
        end
      writer.resume
      read = pool.method(:exec)
      pool.stub(:exec, ->(*args) { read.call(*args).tap { writer.resume } }) do
        assert_equal('0', stash.exec(COUNT).first.fetch('count'))
      end
      assert_equal('1', stash.exec(COUNT).first.fetch('count'))
    end
  end
end
