# frozen_string_literal: true

module NatsConsumer
  # Reported when a message is terminated after its last allowed delivery.
  # Carries the original error's class, message and backtrace.
  class DeliveriesExhausted < StandardError
    def self.from(error)
      new("#{error.class}: #{error.message}").tap { it.set_backtrace(error.backtrace) }
    end
  end
end
