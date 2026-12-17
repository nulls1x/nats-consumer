# frozen_string_literal: true

module NatsConsumer
  # Decides what happens to a message whose processing failed.
  #
  # skip    - the message is redelivered with a delay while the following
  #           messages keep flowing; after max_deliveries it is terminated.
  # ordered - the consumer holds one unacknowledged message at a time, so the
  #           failed message blocks only its own consumer and is redelivered
  #           until it succeeds; from stuck_after on the failure is reported as stuck.
  class RetryPolicy < Dry::Struct
    NANOSECONDS = 1_000_000_000
    DEFAULT_MAX_ACK_PENDING = 1000
    UNLIMITED_DELIVERIES = -1

    transform_keys(&:to_sym)

    attribute :mode, Types::Coercible::Symbol.enum(:skip, :ordered)
    attribute :delays, Types::Array.of(Types::Integer).constrained(min_size: 1)
    attribute :max_deliveries, Types::Integer
    attribute :stuck_after, Types::Integer

    def ordered? = mode == :ordered

    def exhausted?(num_delivered) = !ordered? && num_delivered >= max_deliveries
    def stuck?(num_delivered) = ordered? && num_delivered >= stuck_after

    def delay(num_delivered) = delays.fetch(num_delivered - 1, delays.last)
    def delay_ns(num_delivered) = delay(num_delivered) * NANOSECONDS

    def consumer_limits
      return { max_ack_pending: 1, max_deliver: UNLIMITED_DELIVERIES } if ordered?

      { max_ack_pending: DEFAULT_MAX_ACK_PENDING, max_deliver: max_deliveries }
    end
  end
end
