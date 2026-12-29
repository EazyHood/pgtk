# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'rake'
require 'tmpdir'
require 'yaml'
require_relative '../lib/pgtk/pgsql_task'
require_relative 'test__helper'

# Pgsql rake task test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2017-2026 Yegor Bugayenko
# License:: MIT
class TestPgsqlTask < Pgtk::Test
  def test_failed_initialization
    pool = RandomPort::Pool::SINGLETON
    pool.acquire do |caller_port|
      [nil, caller_port].each do |port|
        before = pool.count
        Dir.mktmpdir do |dir|
          name = :"pgsql_failed_init_#{port || 'random'}"
          task =
            Pgtk::PgsqlTask.new(name) do |t|
              t.port = port
              t.dir = File.join(dir, 'pgsql')
              t.yaml = File.join(dir, 'cfg.yml')
              t.docker = :never
              t.quiet = true
            end
          task.stub(:detect, true) do
            task.stub(:qbash, ->(*) { raise(IOError, 'initdb failed') }) do
              assert_equal('initdb failed', assert_raises(IOError) { Rake::Task[name].invoke }.message)
            end
          end
          assert_equal(before, pool.count)
          refute_path_exists(task.yaml)
        end
      end
    end
  end

  def test_releases_on_failed_docker_run
    startup(:always, :run) do |ports, err|
      assert_equal('docker run failed', err.message)
      assert_equal([54_321], ports)
    end
  end

  def test_checks_the_child_after_a_timeout
    { exited: [54_321], running: [], unknown: [] }.each do |state, expected|
      startup(:never, state) do |ports, err|
        assert_includes(err.message, 'Failed to start PostgreSQL database server')
        assert_equal(expected, ports, state.to_s)
      end
    end
  end

  def test_checks_the_container_after_a_timeout
    { removed: [54_321], exited: [54_321], running: [], unknown: [] }.each do |state, expected|
      startup(:always, state) do |ports, err|
        assert_includes(err.message, 'Failed to start PostgreSQL Docker container')
        assert_equal(expected, ports, state.to_s)
      end
    end
  end

  def test_spawned_port
    pool = RandomPort::Pool::SINGLETON
    pool.acquire do |port|
      before = pool.count
      Dir.mktmpdir do |dir|
        task =
          Pgtk::PgsqlTask.new(:pgsql_failed_pid_file) do |t|
            t.dir = File.join(dir, 'missing')
            t.yaml = File.join(dir, 'cfg.yml')
            t.docker = :never
            t.quiet = true
          end
        task.stub(:detect, true) do
          task.stub(:qbash, '') do
            pool.stub(:acquire, port) do
              Process.stub(:spawn, 123) do
                assert_raises(Errno::ENOENT) { Rake::Task[:pgsql_failed_pid_file].invoke }
              end
            end
          end
        end
        assert_equal(before, pool.count)
      end
    end
  end

  def test_rejects_missing_local_postgresql
    Dir.mktmpdir do |dir|
      home = File.join(dir, 'pgsql')
      Dir.mkdir(home)
      task = Pgtk::PgsqlTask.new(:requires_local_postgres)
      task.dir = home
      task.yaml = File.join(dir, 'config.yml')
      task.docker = :never
      task.fresh = true
      task.stub(:detect, ->(backend) { backend == :docker }) do
        task.stub(:acquire, -> { flunk('port allocation should follow backend validation') }) do
          assert_raises(ArgumentError) { task.__send__(:run) }
        end
      end
      assert_path_exists(home)
    end
  end

  def test_docker_waits_for_database_connection
    task = Pgtk::PgsqlTask.new(:docker_readiness)
    connection = Minitest::Mock.new
    connection.expect(:close, nil)
    attempts = []
    connect =
      lambda do |**options|
        attempts << options
        raise(PG::ConnectionBad, 'the database system is starting up') if attempts.size == 1
        connection
      end
    Dir.mktmpdir do |dir|
      task.stub(:qbash, 'abc123') do
        task.stub(:at_exit, ->(&block) {}) do
          PG.stub(:connect, connect) do
            assert_equal('abc123', task.__send__(:dockerize, dir, nil, 54_321))
          end
        end
      end
    end
    assert_equal(2, attempts.size)
    assert_equal(
      { host: 'localhost', port: 54_321, user: 'test', password: 'test', dbname: 'test', connect_timeout: 1 },
      attempts.last
    )
    connection.verify
  end

  def test_local_waits_for_database_connection
    task = Pgtk::PgsqlTask.new(:local_readiness)
    connection = Minitest::Mock.new
    connection.expect(:close, nil)
    attempts = []
    connect =
      lambda do |**options|
        attempts << options
        raise(PG::ConnectionBad, 'the database system is starting up') if attempts.size == 1
        connection
      end
    Dir.mktmpdir do |dir|
      task.dir = dir
      command =
        lambda do |*args, **_options|
          assert_equal(2, attempts.size) if args.first == 'createdb'
          ''
        end
      task.stub(:qbash, command) do
        task.stub(:at_exit, ->(&block) {}) do
          Process.stub(:spawn, 123) do
            PG.stub(:connect, connect) do
              WaitUtil.stub(:wait_for_service, nil) do
                assert_equal(123, task.__send__(:localize, dir, nil, 54_321))
              end
            end
          end
        end
      end
    end
    assert_equal(2, attempts.size)
    assert_equal(
      { host: 'localhost', port: 54_321, user: 'test', password: 'test', dbname: 'postgres', connect_timeout: 1 },
      attempts.last
    )
    connection.verify
  end

  def test_only_the_owner_stops_the_local_server
    shutdown(:local_shutdown, 'kill -TERM 123') do |task, dir|
      task.dir = dir
      Process.stub(:spawn, 123) { task.__send__(:localize, dir, nil, 54_321) }
    end
  end

  def test_only_the_owner_stops_the_container
    shutdown(:docker_shutdown, 'docker stop abc123') do |task, dir|
      task.__send__(:dockerize, dir, nil, 54_321)
    end
  end

  def test_basic
    Dir.mktmpdir do |dir|
      Pgtk::PgsqlTask.new(:p2) do |t|
        t.dir = File.join(dir, 'pgsql')
        t.user = 'hello'
        t.password = 'A B C привет ! & | !'
        t.dbname = 'test'
        t.yaml = File.join(dir, 'cfg.yml')
        t.quiet = true
        t.config = { log_min_error_statement: 'ERROR' }
      end
      Rake::Task['p2'].invoke
      assert(YAML.load_file(File.join(dir, 'cfg.yml'))['pgsql']['url'].start_with?('jdbc:postgresql://localhost'))
    end
  end

  def test_not_quiet
    Dir.mktmpdir do |dir|
      Pgtk::PgsqlTask.new(:p3) do |t|
        t.dir = File.join(dir, 'pgsql')
        t.user = 'hello'
        t.password = 'the password'
        t.dbname = 'test'
        t.yaml = File.join(dir, 'cfg.yml')
        t.quiet = true
        t.config = { log_directory: dir, logging_collector: 'on', log_statement: 'all', log_filename: 'pgsql.log' }
      end
      Rake::Task['p3'].invoke
      assert(YAML.load_file(File.join(dir, 'cfg.yml'))['pgsql']['url'].start_with?('jdbc:postgresql://localhost'))
      if File.exist?(File.join(dir, 'pid'))
        assert_path_exists(File.join(dir, 'pgsql.log'))
      elsif File.exist?(File.join(dir, 'docker-container'))
        File.read(File.join(dir, 'docker-container')).then do |container|
          assert_equal('ok', qbash("docker exec #{container} bash -c \"test -f #{dir}/pgsql.log && echo 'ok'\""))
        end
      end
    end
  end

  def test_docker
    Dir.mktmpdir do |dir|
      Pgtk::PgsqlTask.new(:pgsql_docker) do |t|
        t.dir = File.join(dir, 'pgsql')
        t.user = 'user'
        t.password = 'pass'
        t.dbname = 'db'
        t.yaml = File.join(dir, 'config.yml')
        t.quiet = true
        t.docker = :always
        t.config = { log_min_error_statement: 'ERROR' }
      end
      Rake::Task['pgsql_docker'].invoke
      assert(YAML.load_file(File.join(dir, 'config.yml'))['pgsql']['url'].start_with?('jdbc:postgresql://localhost'))
      assert_match(
        'true',
        qbash(
          "docker inspect --format=\"{{.State.Running}}\" #{File.read(
            File.join(
              dir, 'pgsql',
              'docker-container'
            )
          ).strip}"
        )
      )
    end
  end

  private

  def startup(docker, state)
    Dir.mktmpdir do |dir|
      name = :"pgsql_timeout_#{docker}_#{state}"
      task = Pgtk::PgsqlTask.new(name)
      task.dir = File.join(dir, 'pgsql')
      task.yaml = File.join(dir, 'db.yml')
      task.docker = docker
      task.quiet = true
      released = []
      task.stub(:detect, true) do
        task.stub(:at_exit, ->(&block) {}) do
          task.stub(:qbash, shell(state, task.dir)) do
            simulate(state, released) do
              capture_io do
                yield(released, assert_raises(IOError) { Rake::Task[name].invoke })
                refute_path_exists(task.yaml)
              end
            end
          end
        end
      end
    end
  end

  def simulate(state, released, &)
    pool = RandomPort::Pool::SINGLETON
    wait =
      lambda do |pid, flag|
        assert_equal([123, Process::WNOHANG], [pid, flag])
        raise(Errno::ECHILD) if state == :unknown
        pid if state == :exited
      end
    pool.stub(:acquire, 54_321) do
      pool.stub(:release, ->(port) { released << port }) do
        Process.stub(:spawn, 123) do
          Process.stub(:waitpid, wait) do
            WaitUtil.stub(:wait_for_condition, ->(*) { raise(WaitUtil::TimeoutError, 'not ready') }, &)
          end
        end
      end
    end
  end

  def shell(state, home)
    lambda do |cmd, *args, **|
      case cmd
      when 'initdb'
        Dir.mkdir(home)
        %w[stdout stderr].each { |f| File.write(File.join(home, "#{f}.txt"), '') }
      when 'docker'
        assert_equal('run', args.first)
        raise(IOError, 'docker run failed') if state == :run
        'abc123'
      else
        assert_includes(cmd, '--filter id=abc123')
        next ['', 1] if state == :unknown
        [state == :removed ? '' : state.to_s, 0]
      end
    end
  end

  def shutdown(name, expected)
    task = Pgtk::PgsqlTask.new(name)
    task.quiet = true
    stop = nil
    connection = Minitest::Mock.new
    connection.expect(:close, nil)
    Dir.mktmpdir do |dir|
      task.stub(:at_exit, ->(&block) { stop = block }) do
        task.stub(:qbash, 'abc123') do
          PG.stub(:connect, ->(**) { connection }) { yield(task, dir) }
        end
      end
    end
    commands = []
    record =
      lambda do |cmd, **|
        commands << cmd
        ['', 0]
      end
    task.stub(:qbash, record) do
      Process.stub(:pid, Process.pid + 1) { stop.call }
      assert_empty(commands)
      stop.call
      assert_equal(expected, commands.last)
    end
  end
end
