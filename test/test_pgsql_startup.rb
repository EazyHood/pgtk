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
class TestPgsqlStartup < Pgtk::Test
  def test_waits_for_both_backends
    task = Pgtk::PgsqlTask.new(:startup_window)
    assert_equal([10, 10], windows(task))
    task.timeout = 60
    assert_equal([60, 60], windows(task))
  end

  def test_rejects_invalid_waits
    task = Pgtk::PgsqlTask.new(:invalid_window)
    task.dir = 'pgsql'
    task.yaml = 'test.yml'
    [0, -1, 1.5, nil, Float::INFINITY].each do |seconds|
      task.timeout = seconds
      assert_raises(ArgumentError) { task.__send__(:preflight, true, true) }
    end
  end

  private

  def windows(task)
    waits = []
    record = ->(_name, timeout_sec:, **) { waits << timeout_sec }
    Dir.mktmpdir do |dir|
      task.dir = dir
      task.stub(:qbash, 'abc123') do
        task.stub(:at_exit, ->(&block) {}) do
          WaitUtil.stub(:wait_for_condition, record) do
            task.__send__(:dockerize, dir, nil, 54_321)
            Process.stub(:spawn, 123) { task.__send__(:localize, dir, nil, 54_321) }
          end
        end
      end
    end
    waits
  end
end
