# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'json'
require 'open3'
require 'tmpdir'
require_relative 'test__helper'

class TestPackage < Pgtk::Test
  def test_loads_the_manifest_outside_the_checkout
    Dir.mktmpdir do |dir|
      output, status = Open3.capture2(
        RbConfig.ruby, '-rjson', '-e', <<~RUBY, File.expand_path('../pgtk.gemspec', __dir__), chdir: dir
          spec = Gem::Specification.load(ARGV.fetch(0))
          puts JSON.generate([spec.files, spec.runtime_dependencies.map(&:name)])
        RUBY
      )
      assert_predicate(status, :success?)
      files, dependencies = JSON.parse(output)
      assert_includes(files, 'lib/pgtk/liquicheck_task.rb')
      assert_includes(files, 'lib/pgtk/liquibase_task.rb')
      assert_includes(files, 'lib/pgtk/pgsql_task.rb')
      assert_includes(files, 'resources/pom.xml')
      assert_includes(dependencies, 'rake')
      assert_includes(dependencies, 'nokogiri')
    end
  end
end
