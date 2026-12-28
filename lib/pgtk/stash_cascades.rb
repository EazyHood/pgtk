# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../pgtk'

class Pgtk::Stash
  private

  # Discover foreign-key cascades and ordinary view dependencies at startup.
  # Writes to a source expire cached reads of its dependents, including nested views.
  def cascade!
    direct = Hash.new { |h, k| h[k] = [] }
    @pool.exec(<<~SQL).each { |r| direct[r['parent']] << r['child'] }
      SELECT tc.table_name AS child, ccu.table_name AS parent
      FROM information_schema.table_constraints tc
      JOIN information_schema.referential_constraints rc
        ON tc.constraint_name = rc.constraint_name
        AND tc.table_schema = rc.constraint_schema
      JOIN information_schema.constraint_column_usage ccu
        ON ccu.constraint_name = tc.constraint_name
        AND ccu.table_schema = tc.table_schema
      WHERE tc.constraint_type = 'FOREIGN KEY'
        AND (rc.delete_rule = 'CASCADE' OR rc.update_rule = 'CASCADE')
        AND tc.table_schema NOT IN ('pg_catalog', 'information_schema')
      UNION
      SELECT view.relname AS child, source.relname AS parent
      FROM pg_catalog.pg_rewrite rule
      JOIN pg_catalog.pg_class view ON view.oid = rule.ev_class
      JOIN pg_catalog.pg_namespace ns ON ns.oid = view.relnamespace
      JOIN pg_catalog.pg_depend dep ON dep.objid = rule.oid
        AND dep.classid = 'pg_catalog.pg_rewrite'::regclass
        AND dep.refclassid = 'pg_catalog.pg_class'::regclass
      JOIN pg_catalog.pg_class source ON source.oid = dep.refobjid
      WHERE view.relkind = 'v' AND rule.rulename = '_RETURN'
        AND source.oid <> view.oid
        AND ns.nspname NOT IN ('pg_catalog', 'information_schema')
    SQL
    @stash[:cascades] = direct.keys.to_h { |p| [p, transitive(p, direct, []).uniq] }
  end
end
