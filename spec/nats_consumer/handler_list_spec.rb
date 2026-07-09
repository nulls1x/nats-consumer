# frozen_string_literal: true

RSpec.describe NatsConsumer::HandlerList do
  subject(:list) { described_class.new(handlers) }

  let(:msg) { NatsConsumer::Message.new(type: 'MockedEvent', data: {}) }
  let(:handlers) { { 'MockedEvent' => [handler] } }

  describe '#handling?' do
    let(:handler) { Class.new }

    it { is_expected.to be_handling('MockedEvent') }
    it { is_expected.not_to be_handling('UnknownEvent') }
  end

  describe '#handle' do
    before { allow(handler).to receive(:new).and_call_original }

    context 'with a call-style handler' do
      let(:handler) { Class.new { def call(msg) = nil } }

      it 'builds it with no args and passes the message to #call' do
        list.handle(msg)

        expect(handler).to have_received(:new).with(no_args)
      end
    end

    context 'with a constructor-style handler' do
      let(:handler) { Class.new { def initialize(msg) = nil; def call = nil } }

      it 'passes the message to the constructor' do
        list.handle(msg)

        expect(handler).to have_received(:new).with(msg)
      end
    end

    context 'with a keyword-only constructor (dependency injection)' do
      let(:handler) { Class.new { def initialize(dependency: nil) = nil; def call(msg) = nil } }

      it 'builds it with no args rather than passing the message to the constructor' do
        list.handle(msg)

        expect(handler).to have_received(:new).with(no_args)
      end
    end

    context 'with an unknown event' do
      let(:handler) { Class.new { def call(msg) = nil } }
      let(:msg) { NatsConsumer::Message.new(type: 'UnknownEvent', data: {}) }

      it 'ignores the unknown event' do
        expect { list.handle(msg) }.not_to raise_error
      end
    end
  end
end
