# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/pgtk/pool'
require_relative '../lib/pgtk/retry'
require_relative 'test__helper'

class TestRetryCte < Pgtk::Test
  def test_retries_recursive_reads
    fake_pool do |pool|
      sql = [
        'with recursive nums(n) as (select 1 union all select n + 1 from nums where n < $1)',
        'select pg_catalog.sum(n) as total from nums;'
      ]
      calls = []
      assert_equal([{ 'total' => '6' }], interrupted(pool, calls).exec(sql, [3]))
      assert_equal([sql, sql], calls)
    end
  end

  def test_propagates_lost_write_results
    fake_pool do |pool|
      [
        "WITH books AS (INSERT INTO book (title) VALUES ('first') RETURNING title) SELECT title FROM books",
        "WITH books AS (SELECT 'second' AS title) INSERT INTO book (title) SELECT title FROM books",
        "WITH books AS (SELECT title FROM book) SELECT * FROM books; INSERT INTO book (title) VALUES ('third')"
      ].each do |sql|
        calls = []
        assert_raises(PG::ConnectionBad) { interrupted(pool, calls).exec(sql) }
        assert_equal([sql], calls)
      end
      assert_equal(%w[first second third], pool.exec('SELECT title FROM book ORDER BY title').map { |r| r['title'] })
    end
  end

  def test_sends_table_creation_once
    fake_pool do |pool|
      sql = 'WITH books AS (SELECT 7 AS id) SELECT id INTO snapshot FROM books'
      calls = []
      assert_raises(PG::ConnectionBad) { interrupted(pool, calls).exec(sql) }
      assert_equal([sql], calls)
      assert_equal([{ 'id' => '7' }], pool.exec('SELECT id FROM snapshot'))
    end
  end

  def test_preserves_function_side_effects
    fake_pool do |pool|
      pool.exec(<<~SQL)
        CREATE FUNCTION add_book() RETURNS void LANGUAGE SQL VOLATILE AS
        $$ INSERT INTO book (title) VALUES ('only once') $$
      SQL
      sql = 'WITH books AS (SELECT add_book()) SELECT * FROM books'
      calls = []
      assert_raises(PG::ConnectionBad) { interrupted(pool, calls).exec(sql) }
      assert_equal([sql], calls)
      assert_equal([{ 'title' => 'only once' }], pool.exec('SELECT title FROM book'))
    end
  end

  def test_distinguishes_a_function_named_materialized
    fake_pool do |pool|
      pool.exec(<<~SQL)
        CREATE FUNCTION materialized() RETURNS void LANGUAGE SQL VOLATILE AS
        $$ INSERT INTO book (title) VALUES ('once') $$
      SQL
      single(pool, 'WITH x AS (SELECT 1) SELECT materialized() FROM x')
    end
  end

  def test_preserves_side_effects_of_field_notation
    fake_pool do |pool|
      pool.exec(<<~SQL)
        CREATE FUNCTION add_book(record) RETURNS integer LANGUAGE plpgsql VOLATILE AS $$
        BEGIN
          INSERT INTO book (title) VALUES ('once');
          RETURN 1;
        END
        $$
      SQL
      single(pool, 'WITH x AS (SELECT 1 AS n) SELECT x.add_book FROM x')
    end
  end

  def test_preserves_side_effects_of_a_custom_operator
    fake_pool do |pool|
      pool.exec(<<~SQL)
        CREATE FUNCTION add_book(integer, integer) RETURNS integer LANGUAGE SQL VOLATILE AS $$
          INSERT INTO book (title) VALUES ('once');
          SELECT $1 + $2
        $$
      SQL
      pool.exec('CREATE OPERATOR ### (FUNCTION = add_book, LEFTARG = integer, RIGHTARG = integer)')
      single(pool, 'WITH x AS (SELECT 1 AS n) SELECT n ### 2 FROM x')
    end
  end

  def test_retries_materialization_hints_in_the_header
    fake_pool do |pool|
      ['MATERIALIZED', 'NOT MATERIALIZED'].each do |hint|
        sql = "WITH x AS #{hint} (SELECT 1 AS n) SELECT n FROM x"
        calls = []
        assert_equal([{ 'n' => '1' }], interrupted(pool, calls).exec(sql))
        assert_equal([sql, sql], calls)
      end
    end
  end

  def test_preserves_indirect_sequence_advances
    fake_pool do |pool|
      pool.exec('CREATE SEQUENCE ticket')
      pool.exec("CREATE VIEW issued AS SELECT nextval('ticket') AS number")
      sql = 'WITH tickets AS (SELECT number FROM issued) SELECT number FROM tickets'
      calls = []
      assert_raises(PG::ConnectionBad) { interrupted(pool, calls).exec(sql) }
      assert_equal([sql], calls)
      assert_equal([{ 'last_value' => '1' }], pool.exec('SELECT last_value FROM ticket'))
      shadowed = 'WITH issued AS (SELECT number FROM issued) SELECT number FROM issued'
      attempts = []
      assert_raises(PG::ConnectionBad) { interrupted(pool, attempts).exec(shadowed) }
      assert_equal([shadowed], attempts)
      assert_equal([{ 'last_value' => '2' }], pool.exec('SELECT last_value FROM ticket'))
    end
  end

  def test_propagates_permanent_statement_errors
    fake_pool do |pool|
      calls = []
      sql = 'WITH numbers AS (SELECT 1 AS n) SELECT n / 0 FROM numbers'
      assert_raises(PG::DivisionByZero) { interrupted(pool, calls).exec(sql) }
      assert_equal([sql], calls)
    end
  end

  def test_retries_a_constant_cte
    fake_pool do |pool|
      calls = []
      sql = 'WITH answer AS (SELECT 42 AS n) SELECT n FROM answer'
      assert_equal([{ 'n' => '42' }], interrupted(pool, calls).exec(sql))
      assert_equal([sql, sql], calls)
    end
  end

  private

  def interrupted(pool, calls, failure = PG::ConnectionBad.new('response lost after execution'))
    proxy = Object.new
    proxy.define_singleton_method(:exec) do |sql, *args|
      calls << sql
      pool.exec(sql, *args).tap do
        raise(failure) if calls.one?
      end
    end
    Pgtk::Retry.new(proxy)
  end

  def single(pool, sql)
    calls = []
    failure = PG::ConnectionBad.new('response lost after execution')
    assert_raises(PG::ConnectionBad) do
      interrupted(pool, calls, failure).exec(sql)
    end.then { |raised| assert_same(failure, raised) }
    assert_equal([sql], calls)
    assert_equal([{ 'title' => 'once' }], pool.exec('SELECT title FROM book'))
  end
end
