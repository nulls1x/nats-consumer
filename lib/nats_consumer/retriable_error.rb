# frozen_string_literal: true

module NatsConsumer
  # Raising RetriableError from within a consumer NAKs the message with the
  # consumer's retry delay, like any other StandardError, but the attempt is
  # not passed to error_handler: only an exhausted or stuck message is reported.
  class RetriableError < StandardError; end
end
