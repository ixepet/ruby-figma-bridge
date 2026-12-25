# frozen_string_literal: true

module RubyFigmaBridge
  # Shared, side-effect-free readers for metrics crossing Ruby/JSON boundaries.
  module Metric
    module_function

    def fetch(hash, key)
      return nil unless hash.respond_to?(:key?)
      return hash[key] if hash.key?(key)
      string_key = key.to_s
      return hash[string_key] if hash.key?(string_key)
      nil
    end

    # Only real, finite Numeric values are valid metrics. Numeric strings are
    # deliberately rejected: silently coercing them has caused false DIFF_PASS.
    def number(hash, key)
      value = fetch(hash, key)
      return nil unless value.is_a?(Numeric)
      return nil unless value.to_f.finite?
      value
    rescue ArgumentError, RangeError, TypeError
      nil
    end

    # mismatch_pct and pass_threshold are percentages, not arbitrary numbers.
    # Negative or over-100 values must never turn into a passing acceptance state.
    def percentage(hash, key)
      value = number(hash, key)
      return nil unless value && value >= 0 && value <= 100
      value
    rescue ArgumentError, RangeError, TypeError
      nil
    end
  end
end
