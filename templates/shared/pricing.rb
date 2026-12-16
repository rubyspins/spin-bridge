# frozen_string_literal: true

# Shared business logic compiled identically for CRuby, native Spinel, and browser Wasm.
# Uses integer cents bounded for wasm32 signed 32-bit integers.
# Group rule: 10+ seats receive a 10% discount, rounding total down to whole cents.
# The server always recomputes authoritative totals using this exact module.
module Pricing
  DISCOUNT_MIN_SEATS = 10
  MAX_SEATS = 100_000
  MAX_UNIT_CENTS = 20_000

  #: (Integer, Integer) -> Integer
  def self.total_cents(seats, unit_cents)
    raise ArgumentError, "seats must be >= 0" if seats < 0
    raise ArgumentError, "unit_cents must be >= 0" if unit_cents < 0
    raise RangeError, "seats exceeds max (#{MAX_SEATS})" if seats > MAX_SEATS
    raise RangeError, "unit_cents exceeds max (#{MAX_UNIT_CENTS})" if unit_cents > MAX_UNIT_CENTS

    subtotal = seats * unit_cents
    if seats >= DISCOUNT_MIN_SEATS
      (subtotal / 10) * 9 + ((subtotal % 10) * 9) / 10
    else
      subtotal
    end
  end

  #: (Integer, Integer) -> Integer
  def self.discount_cents(seats, unit_cents)
    total = total_cents(seats, unit_cents)
    (seats * unit_cents) - total
  end
end
