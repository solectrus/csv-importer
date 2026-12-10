require_relative '../app/local_time'

describe LocalTime do
  subject(:local_time) { described_class.new(zone_name) }

  let(:zone_name) { 'Europe/Berlin' }

  describe '#epoch' do
    it 'reads a stamp in winter' do
      expect(local_time.epoch(2022, 3, 14, 0, 13, 13)).to eq(1_647_213_193)
    end

    it 'reads a stamp in summer' do
      expect(local_time.epoch(2023, 9, 22, 16, 0, 0)).to eq(1_695_391_200)
    end

    it 'reads a stamp in another zone' do
      expect(described_class.new('America/New_York').epoch(2023, 9, 22, 16, 0, 0)).to eq(
        1_695_412_800,
      )
    end

    context 'when the clock moves forward that day' do
      it 'reads the hour before the jump' do
        expect(local_time.epoch(2025, 3, 30, 1, 59, 59)).to eq(1_743_296_399)
      end

      it 'reads the hour after the jump' do
        expect(local_time.epoch(2025, 3, 30, 3, 0, 0)).to eq(1_743_296_400)
      end

      # 02:00 does not exist in Europe/Berlin on this day
      it 'reads a stamp the clock skipped as the hour it jumped to' do
        expect(local_time.epoch(2025, 3, 30, 2, 30, 0)).to eq(1_743_298_200)
      end
    end

    context 'when the clock moves back that day' do
      # 02:30 exists twice, once on CEST and once on CET
      it 'reads an hour that exists twice as the first of the two' do
        expect(local_time.epoch(2025, 10, 26, 2, 30, 0)).to eq(1_761_438_600)
      end

      it 'reads a stamp before the jump' do
        expect(local_time.epoch(2025, 10, 26, 1, 0, 0)).to eq(1_761_433_200)
      end

      it 'reads a stamp after the jump' do
        expect(local_time.epoch(2025, 10, 26, 4, 0, 0)).to eq(1_761_447_600)
      end
    end

    # Santiago moves the clock at midnight, so the day has no 00:00:00 at all
    context 'when the day starts on a stamp the clock skipped' do
      let(:zone_name) { 'America/Santiago' }

      it 'reads the stamps of that day' do
        expect(local_time.epoch(2025, 9, 7, 12, 0, 0)).to eq(1_757_257_200)
      end
    end
  end

  describe '#date' do
    it 'reads the day just before local midnight' do
      expect(local_time.date(local_time.epoch(2022, 3, 14, 23, 55, 0))).to eq(Date.new(2022, 3, 14))
    end

    # 00:05 in Berlin is 23:05 of the day before in UTC
    it 'reads the day just after local midnight' do
      expect(local_time.date(local_time.epoch(2022, 3, 15, 0, 5, 0))).to eq(Date.new(2022, 3, 15))
    end

    it 'reads the second of the repeated hour as the same day' do
      expect(local_time.date(local_time.epoch(2025, 10, 26, 2, 30, 0) + 3600)).to eq(
        Date.new(2025, 10, 26),
      )
    end
  end

  describe '.zone' do
    it 'is the zone the import runs in' do
      described_class.zone = 'Europe/Berlin'

      expect(described_class.zone.name).to eq('Europe/Berlin')
    end
  end

  describe '#repeat' do
    # 02:00 to 02:59 exists twice in Europe/Berlin on 2025-10-26
    it 'finds the second occurrence of the first stamp in the repeated hour' do
      first = local_time.epoch(2025, 10, 26, 2, 0, 0)

      expect(local_time.repeat(first)).to eq(first + 3600)
    end

    it 'finds the second occurrence of the last stamp in the repeated hour' do
      first = local_time.epoch(2025, 10, 26, 2, 55, 0)

      expect(local_time.repeat(first)).to eq(first + 3600)
    end

    it 'finds nothing for the stamp before the repeated hour' do
      expect(local_time.repeat(local_time.epoch(2025, 10, 26, 1, 55, 0))).to be_nil
    end

    it 'finds nothing for the stamp after the repeated hour' do
      expect(local_time.repeat(local_time.epoch(2025, 10, 26, 3, 0, 0))).to be_nil
    end

    it 'finds nothing on the day the clock moves forward' do
      expect(local_time.repeat(local_time.epoch(2025, 3, 30, 1, 55, 0))).to be_nil
    end

    it 'finds the repeated hour after a stamp of the summer before' do
      local_time.repeat(local_time.epoch(2025, 7, 1, 12, 0, 0))
      first = local_time.epoch(2025, 10, 26, 2, 30, 0)

      expect(local_time.repeat(first)).to eq(first + 3600)
    end

    it 'finds nothing after the repeated hour' do
      local_time.repeat(local_time.epoch(2025, 10, 26, 2, 30, 0))

      expect(local_time.repeat(local_time.epoch(2025, 10, 26, 3, 30, 0))).to be_nil
    end

    context 'with stamps in the same period of the clock' do
      let(:timezone) { TZInfo::Timezone.get(zone_name) }

      before do
        allow(TZInfo::Timezone).to receive(:get).and_return(timezone)
        allow(timezone).to receive(:period_for).and_call_original
      end

      it 'looks up the period once' do
        local_time.repeat(local_time.epoch(2025, 1, 1, 0, 0, 0))
        local_time.repeat(local_time.epoch(2025, 1, 1, 0, 5, 0))

        expect(timezone).to have_received(:period_for).twice
      end
    end

    context 'with a zone that never moves the clock' do
      let(:zone_name) { 'UTC' }

      # The only period has neither a start nor an end.
      it 'finds nothing within its open period' do
        local_time.repeat(0)

        expect(local_time.repeat(4_000_000_000)).to be_nil
      end
    end
  end
end
