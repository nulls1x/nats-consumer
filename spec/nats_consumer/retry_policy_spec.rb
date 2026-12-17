# frozen_string_literal: true

RSpec.describe NatsConsumer::RetryPolicy do
  subject(:policy) { described_class.new(mode:, delays: [1, 5], max_deliveries:, stuck_after:) }

  let(:mode) { :skip }
  let(:max_deliveries) { 3 }
  let(:stuck_after) { 2 }

  describe '#delay_ns' do
    before { stub_const('NatsConsumer::RetryPolicy::NANOSECONDS', 1_000) }

    it 'converts the delay of each attempt to nanoseconds and repeats the last delay' do
      expect([policy.delay_ns(1), policy.delay_ns(2), policy.delay_ns(3)]).to eq([1_000, 5_000, 5_000])
    end
  end

  describe '#exhausted?' do
    context 'with skip mode' do
      it 'is true from the last allowed delivery' do
        expect(policy.exhausted?(max_deliveries - 1)).to be(false)
        expect(policy.exhausted?(max_deliveries)).to be(true)
      end
    end

    context 'with ordered mode' do
      let(:mode) { :ordered }

      it 'is never true' do
        expect(policy.exhausted?(max_deliveries * 10)).to be(false)
      end
    end
  end

  describe '#stuck?' do
    context 'with skip mode' do
      it 'is never true' do
        expect(policy.stuck?(stuck_after * 10)).to be(false)
      end
    end

    context 'with ordered mode' do
      let(:mode) { :ordered }

      it 'is true from the stuck threshold' do
        expect(policy.stuck?(stuck_after - 1)).to be(false)
        expect(policy.stuck?(stuck_after)).to be(true)
      end
    end
  end

  describe '#consumer_limits' do
    context 'with skip mode' do
      it 'lets messages flow past a failed one and caps deliveries on the server' do
        expect(policy.consumer_limits).to eq(
          max_ack_pending: described_class::DEFAULT_MAX_ACK_PENDING,
          max_deliver: max_deliveries
        )
      end
    end

    context 'with ordered mode' do
      let(:mode) { 'ordered' }

      it 'holds a single unacknowledged message and does not cap deliveries' do
        expect(policy.consumer_limits).to eq(max_ack_pending: 1, max_deliver: described_class::UNLIMITED_DELIVERIES)
      end
    end

    context 'with unknown mode' do
      let(:mode) { :fifo }

      it 'raises error' do
        expect { policy }.to raise_error(Dry::Struct::Error)
      end
    end
  end
end
