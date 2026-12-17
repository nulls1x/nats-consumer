# frozen_string_literal: true

RSpec.describe NatsConsumer::DeliveriesExhausted do
  describe '.from' do
    subject(:exhausted) { described_class.from(original) }

    let(:backtrace) { ['app/consumers/example_consumer.rb:10'] }
    let(:original) { ArgumentError.new('boom').tap { it.set_backtrace(backtrace) } }

    it 'keeps the class, message and backtrace of the original error' do
      expect(exhausted).to have_attributes(message: 'ArgumentError: boom', backtrace:)
    end
  end
end
