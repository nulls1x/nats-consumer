# frozen_string_literal: true

module NatsConsumer
  class HandlerList
    # TEMP: while consumers migrate, both handler styles are supported at once
    # and we detect new- vs old-style handlers by their constructor signature.
    # New style receives the message through the constructor and declares a
    # positional parameter; old style receives it through #call and keeps a
    # keyword-only or no-arg constructor (e.g. dry-auto_inject dependency
    # injection). Remove once every handler has moved to the constructor style.
    POSITIONAL_PARAM_TYPES = %i[req opt rest].freeze

    def initialize(handlers)
      @handlers = handlers
    end

    def handling?(msg_type) = handlers.key?(msg_type)

    def handle(msg)
      return unless handling?(msg.type)

      pass_to_handlers(msg)
    end

    private

    attr_reader :handlers

    def pass_to_handlers(msg)
      handlers[msg.type].each { |handler| dispatch(handler, msg) }
    end

    def dispatch(handler, msg)
      initializes_with_message?(handler) ? handler.new(msg).() : handler.new.(msg)
    end

    def initializes_with_message?(handler)
      handler.instance_method(:initialize).parameters.any? { |type, _| POSITIONAL_PARAM_TYPES.include?(type) }
    end
  end
end
