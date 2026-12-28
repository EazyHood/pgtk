# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'rake'
require 'tmpdir'
require 'yaml'
require_relative '../lib/pgtk/liquibase_task'
require_relative '../lib/pgtk/pgsql_task'
require_relative 'test__helper'

# Liquibase rake task test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2017-2026 Yegor Bugayenko
# License:: MIT
class TestLiquibaseTask < Pgtk::Test
  def test_basic
    Dir.mktmpdir do |dir|
      Pgtk::PgsqlTask.new(:pgsql2) do |t|
        t.dir = File.join(dir, 'pgsql')
        t.user = 'hello'
        t.password = 'A B C привет ! & | !'
        t.dbname = 'test'
        t.yaml = File.join(dir, 'cfg.yml')
        t.quiet = true
      end
      Rake::Task['pgsql2'].invoke
      Pgtk::LiquibaseTask.new(:liquibase2) do |t|
        t.master = File.join(__dir__, '../test-resources/master.xml')
        t.yaml = ['file-is-absent', File.join(dir, 'cfg.yml'), 'another']
        t.quiet = true
        t.postgresql = '42.7.0'
        t.liquibase = '3.2.2'
        t.contexts = '!test'
      end
      Rake::Task['liquibase2'].invoke
    end
  end

  def test_latest_version
    Dir.mktmpdir do |dir|
      Pgtk::PgsqlTask.new(:pgsql) do |t|
        t.dir = File.join(dir, 'pgsql')
        t.user = 'xxx'
        t.password = 'xxx'
        t.dbname = 'xxx'
        t.yaml = File.join(dir, 'xxx.yml')
        t.quiet = true
      end
      Rake::Task['pgsql'].invoke
      Pgtk::LiquibaseTask.new(:liquibase) do |t|
        t.master = File.join(__dir__, '../test-resources/master.xml')
        t.yaml = File.join(dir, 'xxx.yml')
        t.postgresql = '42.7.15'
        t.liquibase = '5.0.5'
        t.quiet = true
      end
      Rake::Task['liquibase'].invoke
    end
  end

  def test_with_invalid_master_file
    Pgtk::LiquibaseTask.new(:lb) do |t|
      t.master = 'the-file-doesnt-exist.xml'
      t.yaml = { 'pgsql' => {} }
      t.quiet = true
    end
    assert_includes(
      assert_raises(StandardError) do
        Rake::Task['lb'].invoke
      end.message,
      'the-file-doesnt-exist.xml'
    )
  end

  def test_schema_dump
    Dir.mktmpdir do |dir|
      schema = File.join(dir, 'schema.sql')
      Pgtk::PgsqlTask.new(:pgsql_schema) do |t|
        t.dir = File.join(dir, 'pgsql')
        t.user = 'user'
        t.password = 'pass'
        t.dbname = 'db'
        t.yaml = File.join(dir, 'config.yml')
        t.quiet = true
      end
      Rake::Task['pgsql_schema'].invoke
      refute_path_exists(schema)
      Pgtk::LiquibaseTask.new(:liquibase_schema) do |t|
        t.master = File.join(__dir__, '../test-resources/master.xml')
        t.yaml = File.join(dir, 'config.yml')
        t.docker = ENV['GITHUB_WORKFLOW'] == 'docker' ? :always : :maybe
        t.schema = schema
        t.quiet = true
      end
      Rake::Task['liquibase_schema'].invoke
      assert_path_exists(schema)
      assert_match('CREATE TABLE public.book', File.read(schema))
    end
  end

  def test_dumps_the_migrated_database
    fake_config do |file|
      cfg = YAML.load_file(file).fetch('pgsql').slice('url', 'user', 'password')
      schema = File.join(File.dirname(file), 'url-schema.sql')
      configure(cfg, schema)
      assert_includes(File.read(schema), 'CREATE TABLE public.book')
      assert_equal(%w[password url user], cfg.keys.sort)
    end
  end

  def test_fills_missing_fields_only
    [
      ['jdbc:postgresql://[::1]:5540/blue%2Bgreen', { 'port' => 6543 }, ['::1', 6543, 'blue+green']],
      ['jdbc:postgresql:reports', { 'host' => '/tmp/postgres' }, ['/tmp/postgres', 5432, 'reports']],
      ['jdbc:postgresql://:5433/reports', {}, ['localhost', 5433, 'reports']],
      ['jdbc:postgresql:///reports', {}, ['localhost', 5432, 'reports']],
      ['jdbc:postgresql://db.example/', {}, ['db.example', 5432, 'reporter']],
      ['jdbc:postgresql://db.example/?user=observer', {}, ['db.example', 5432, 'observer']]
    ].each do |url, overrides, expected|
      cfg = { 'url' => url, 'user' => 'reporter', 'password' => 'secret' }.merge(overrides)
      events = []
      configure(cfg, 'unwritten.sql') do |task|
        task.define_singleton_method(:migrate) { |yml| events << yml.fetch('pgsql').fetch('url') }
        task.define_singleton_method(:dump) { |yml| events << yml.fetch('pgsql').values_at('host', 'port', 'dbname') }
      end
      assert_equal([url, expected], events)
    end
  end

  def test_rejects_ambiguous_endpoints
    [
      'jdbc:postgresql://one:5432,two:5433/reports',
      'jdbc:postgresql:reports?socketFactory=custom',
      'jdbc:postgresql://h/db?host=other&dbname=real',
      'jdbc:postgresql://h/db?PoRt=5433',
      'jdbc:postgresql://h/db?PGdbName=real'
    ].each do |url|
      cfg = { 'url' => url, 'user' => 'reporter', 'password' => 'secret' }
      events = []
      error =
        assert_raises(ArgumentError) do
          configure(cfg, 'unwritten.sql') do |task|
            task.define_singleton_method(:migrate) { |_| events << :migrate }
            task.define_singleton_method(:dump) { |_| events << :dump }
          end
        end
      assert_match(/pgsql\.host/, error.message)
      refute_includes(error.message, 'secret')
      assert_empty(events)
    end
  end

  private

  def configure(cfg, schema)
    name = SecureRandom.hex
    task =
      Pgtk::LiquibaseTask.new(name) do |t|
        t.master = File.join(__dir__, '../test-resources/master.xml')
        t.yaml = { 'pgsql' => cfg }
        t.schema = schema
        t.docker = ENV['GITHUB_WORKFLOW'] == 'docker' ? :always : :maybe
        t.quiet = true
      end
    yield(task) if block_given?
    Rake::Task[name].invoke
  end
end
