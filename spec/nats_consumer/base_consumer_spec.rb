# frozen_string_literal: true

RSpec.describe NatsConsumer::BaseConsumer do
  subject(:consumer) { consumer_cls.new(conn, logger) }

  let(:consumer_config) do
    {
      stream_name: 'example_stream',
      durable_name: 'example_consumer',
      filter_subjects: ['examples.created']
    }
  end
  let(:processing_error) { nil }
  let(:consumer_cls) do
    config = consumer_config
    error = processing_error

    Class.new(NatsConsumer::BaseConsumer) do
      define_method(:config) { config }
      define_method(:messages) { @messages ||= [] }
      define_method(:process_message) { |msg| error ? raise(error) : messages << msg }
    end
  end
  let(:conn) { instance_double(NATS::Client, jetstream: js) }
  let(:js) { instance_double(NATS::JetStream, pull_subscribe: subscription) }
  let(:ensure_consumer) { instance_double(NatsConsumer::EnsureConsumer, call: nil) }
  let(:subscription) { double('NATS::JetStream::PullSubscription', fetch: [msg]) } # rubocop:disable RSpec/VerifiedDoubles
  let(:msg) { nil }
  let(:logger) { instance_double(NatsConsumer::Logger, info: nil, error: nil) }

  let(:consumer_limits) { { max_ack_pending: 1, max_deliver: -1 } }
  let(:exhausted) { false }
  let(:stuck) { false }
  let(:retry_in) { 30 }
  let(:delay_ns) { 30_000 }
  let(:policy) do
    instance_double(
      NatsConsumer::RetryPolicy,
      consumer_limits:, exhausted?: exhausted, stuck?: stuck, delay: retry_in, delay_ns:
    )
  end

  before do
    stub_const('ExampleConsumer', consumer_cls)
  end

  describe '#prepare' do
    before do
      allow(NatsConsumer::RetryPolicy).to receive(:new).and_return(policy)
      allow(NatsConsumer::EnsureConsumer).to receive_messages(new: ensure_consumer)

      consumer.prepare
    end

    it 'ensures consumer is configured with the limits of its retry policy' do
      expect(NatsConsumer::EnsureConsumer).to have_received(:new).with(js, consumer_config.merge(consumer_limits))
      expect(ensure_consumer).to have_received(:call)
    end

    it 'subsribes to the stream' do
      expect(js).to have_received(:pull_subscribe).with(nil, 'example_consumer', stream: 'example_stream')
    end
  end

  describe '#retry_policy' do
    let(:consumer_config) do
      { stream_name: 'example_stream', durable_name: 'example_consumer', retry: { mode: :ordered } }
    end

    before do
      allow(NatsConsumer::RetryPolicy).to receive(:new).and_return(policy)
    end

    it 'builds the policy from the defaults overridden by the consumer config' do
      expect(consumer.retry_policy).to eq(policy)

      expect(NatsConsumer::RetryPolicy).to have_received(:new).with(
        NatsConsumer.config.retry_policy.merge(mode: :ordered)
      )
    end
  end

  describe '#process_message' do
    let(:conn) { NATS.connect(servers: NatsConsumer.config.servers) }
    let(:js) { conn.jetstream }

    let(:msg) do
      {
        id: '4b16e50e-f067-4209-b656-a7cfeecbd88c',
        source: 'atlas',
        time: '2024-04-17T13:01:23+00:00',
        type: 'Events::Examples::ExampleCreated',
        datacontenttype: 'application/json',
        data: {
          account_id: 777,
          account_fullname: 'John Doe',
          account_role: 'agent',
          lead_id: 999
        }
      }
    end

    before do
      js.add_stream(name: 'example_stream', subjects: ['examples.>'], storage: :memory)
      js.publish('examples.created', msg.to_json)

      consumer.prepare
      consumer.process
    end

    after do
      js.delete_consumer('example_stream', 'example_consumer')
      js.delete_stream('example_stream')
    end

    it 'fetches message and passes to proccess event hook' do
      expect(consumer.messages).to contain_exactly(
        have_attributes(
          type: 'Events::Examples::ExampleCreated',
          time: Time.parse('2024-04-17T13:01:23+00:00'),
          data: {
            account_id: 777,
            account_fullname: 'John Doe',
            account_role: 'agent',
            lead_id: 999
          }
        )
      )

      expect(logger).to have_received(:info).with(
        nil,
        include(:@subject => 'examples.created', :@consumer => 'example_consumer')
      )
    end
  end

  describe '#process errors' do
    let(:error_handler) { instance_double(Proc, call: nil) }
    let(:num_delivered) { 2 }
    let(:metadata) { instance_double(NATS::JetStream::Msg::Metadata, num_delivered:) }
    let(:msg) do
      instance_double(
        NATS::Msg,
        data: { type: 'Examples::Created', data: {} }.to_json,
        subject: 'subj',
        metadata:,
        ack: nil, nak: nil, term: nil
      )
    end
    let(:base_context) { { '@consumer': 'example_consumer', '@subject': 'subj', msg: msg.data } }
    let(:exhausted_error) { NatsConsumer::DeliveriesExhausted.new('deliveries exhausted') }

    before do
      allow(NatsConsumer::RetryPolicy).to receive(:new).and_return(policy)
      allow(NatsConsumer::EnsureConsumer).to receive_messages(new: ensure_consumer)
      allow(NatsConsumer::DeliveriesExhausted).to receive(:from).with(processing_error).and_return(exhausted_error)
      NatsConsumer.config.error_handler = error_handler.method(:call)

      consumer.prepare
    end

    after do
      NatsConsumer.config.error_handler = ->(_error, **_ctx) {}
    end

    context 'with timeout' do
      before do
        allow(subscription).to receive(:fetch).and_raise(NATS::IO::Timeout)
      end

      it 'does not crash on timeout' do
        expect { consumer.process }.not_to raise_error
      end
    end

    context 'with invalid JSON' do
      let(:msg) { instance_double(NATS::Msg, data: 'invalid json', subject: 'subj', ack: nil, nak: nil, term: nil) }

      before do
        consumer.process
      end

      it 'terms the message and reports the error' do
        expect(msg).not_to have_received(:ack)
        expect(msg).not_to have_received(:nak)
        expect(msg).to have_received(:term)

        expect(logger).to have_received(:error).with(kind_of(JSON::ParserError), **base_context, outcome: :terminated)
        expect(error_handler).to have_received(:call).with(
          kind_of(JSON::ParserError), **base_context, outcome: :terminated
        )
      end
    end

    context 'with unexpected error' do
      let(:processing_error) { ArgumentError.new('boom') }

      context 'when the policy allows another delivery' do
        it 'naks the message with the policy delay and reports a retry' do
          expect { consumer.process }.not_to raise_error

          expect(msg).to have_received(:nak).with(delay: delay_ns)
          expect(msg).not_to have_received(:ack)
          expect(msg).not_to have_received(:term)

          expect(error_handler).to have_received(:call).with(
            processing_error, **base_context, num_delivered:, outcome: :retry, retry_in:, stuck: false
          )

          expect(policy).to have_received(:exhausted?).with(num_delivered)
          expect(policy).to have_received(:delay_ns).with(num_delivered)
        end
      end

      context 'when the policy reports the message as stuck' do
        let(:stuck) { true }

        it 'naks the message and reports it as stuck' do
          consumer.process

          expect(msg).to have_received(:nak).with(delay: delay_ns)
          expect(msg).not_to have_received(:term)

          expect(error_handler).to have_received(:call).with(
            processing_error, **base_context, num_delivered:, outcome: :retry, retry_in:, stuck: true
          )
        end
      end

      context 'when the policy has exhausted deliveries' do
        let(:exhausted) { true }

        it 'terms the message and reports exhausted deliveries' do
          consumer.process

          expect(msg).to have_received(:term)
          expect(msg).not_to have_received(:nak)

          expect(error_handler).to have_received(:call).with(
            exhausted_error, **base_context, num_delivered:, outcome: :terminated
          )
        end
      end
    end

    context 'with retriable error' do
      let(:processing_error) { NatsConsumer::RetriableError.new }

      context 'when the policy allows another delivery' do
        it 'naks the message with the policy delay and only logs it' do
          consumer.process

          expect(msg).to have_received(:nak).with(delay: delay_ns)
          expect(msg).not_to have_received(:ack)
          expect(msg).not_to have_received(:term)

          expect(logger).to have_received(:error)
          expect(error_handler).not_to have_received(:call)
        end
      end

      context 'when the policy reports the message as stuck' do
        let(:stuck) { true }

        it 'naks the message and reports it as stuck' do
          consumer.process

          expect(msg).to have_received(:nak).with(delay: delay_ns)

          expect(error_handler).to have_received(:call).with(
            processing_error, **base_context, num_delivered:, outcome: :retry, retry_in:, stuck: true
          )
        end
      end

      context 'when the policy has exhausted deliveries' do
        let(:exhausted) { true }

        it 'terms the message and reports exhausted deliveries' do
          consumer.process

          expect(msg).to have_received(:term)

          expect(error_handler).to have_received(:call).with(
            exhausted_error, **base_context, num_delivered:, outcome: :terminated
          )
        end
      end
    end
  end
end
