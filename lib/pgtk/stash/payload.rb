# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../../pgtk'

class Pgtk::Stash; end

# Size of the variable-length data retained in cached PostgreSQL results.
#
# Author:: https://github.com/EazyHood
# Copyright:: Copyright (c) 2019-2026 Yegor Bugayenko
# License:: MIT
class Pgtk::Stash::Payload
  def initialize(results)
    @results = results
  end

  # Count each distinct string once, including strings in nested rows.
  # @return [Integer] Total number of bytes
  def bytes
    pending = [@results]
    seen = {}.compare_by_identity
    bytes = 0
    until pending.empty?
      value = pending.pop
      next if seen.key?(value)
      seen[value] = true
      case value
      when String then bytes += value.bytesize
      when Array then pending.concat(value)
      when Hash then pending.concat(value.values)
      end
    end
    bytes
  end
end
