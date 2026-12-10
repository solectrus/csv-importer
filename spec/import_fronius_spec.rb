# Real energy balance reports from the follow-up in issue #712:
# https://github.com/solectrus/csv-importer/issues/712#issuecomment-7490149103
describe Import, :aggregate_failures do
  let(:config) do
    Config.from_env(
      influx_sensor_inverter_power: 'Fronius:inverter_power',
      influx_sensor_house_power: 'Fronius:house_power',
      influx_sensor_grid_import_power: 'Fronius:grid_import_power',
      influx_sensor_grid_export_power: 'Fronius:grid_export_power',
      influx_sensor_battery_charging_power: 'Fronius:battery_charging_power',
      influx_sensor_battery_discharging_power: 'Fronius:battery_discharging_power',
      influx_sensor_battery_soc: 'Fronius:battery_soc',
    )
  end
  let(:writer) { instance_double(FluxWriter) }
  let(:file_path) { "spec/data/fronius-energy-balance/#{filename}.csv" }
  let(:points) do
    records = []
    allow(writer).to receive(:push) { |batch| records.concat(batch) }
    described_class.new(config:).process(file_path)
    records
  end

  before { allow(FluxWriter).to receive(:new).and_return(writer) }

  # The first two days of the history, from the start of the system on.
  context 'with the English report from the start of the history' do
    let(:filename) { 'start-2023-en' }

    it 'imports every row' do
      expect(points.size).to eq(390)
    end

    it 'writes only the available SoC for the initial n/a readings' do
      lines = points.first(2).map { |point| LineProtocol.new.call(point) }

      expect(lines).to eq(
        ['Fronius battery_soc=29.79 1700058600', 'Fronius battery_soc=29.79 1700058900'],
      )
    end

    it 'preserves actual zero readings alongside production' do
      expect(points[2][:fields]).to eq(
        battery_charging_power: 0,
        battery_discharging_power: 0,
        battery_soc: 29.88,
        grid_export_power: 0,
        grid_import_power: 0,
        house_power: 0,
        inverter_power: 77,
      )
    end
  end

  context 'with the spring clock change' do
    let(:filename) { 'spring-2025' }

    it 'imports the 23-hour day without a gap in elapsed time' do
      times = points.map { |point| point[:time] }

      expect(times.size).to eq(276)
      expect(times.each_cons(2).map { |a, b| b - a }.uniq).to eq([300])
    end

    it 'reads the combined SoC from the German report' do
      expect(points.first[:fields][:battery_soc]).to eq(16.09)
    end
  end

  context 'with the autumn clock change' do
    let(:filename) { 'autumn-2025' }

    it 'imports the 25-hour day without a gap in elapsed time' do
      times = points.map { |point| point[:time] }

      expect(times.size).to eq(300)
      expect(times.sort.each_cons(2).map { |a, b| b - a }.uniq).to eq([300])
    end

    it 'logs the day, once for the repeated hour as well' do
      expect(logged_line { points }).to eq(
        "Imported #{file_path} (FroniusAdapter, 2025-10-26..2025-10-26, 288 rows)",
      )
    end

    it 'halves the summed readings of the repeated hour' do
      first = points.find { |point| point[:time] == 1_761_436_800 }
      second = points.find { |point| point[:time] == 1_761_440_400 }

      expect(first[:fields]).to include(house_power: 216, battery_soc: 5.7)
      expect(second[:fields]).to eq(first[:fields])
    end
  end

  context 'with a summer day of battery charging and discharging' do
    let(:filename) { 'summer-2026' }

    it 'imports the whole day including battery readings' do
      expect(points.size).to eq(288)
      expect(points[144][:fields]).to eq(
        battery_charging_power: 1109,
        battery_discharging_power: 14,
        battery_soc: 42.49,
        grid_export_power: 12,
        grid_import_power: 0,
        house_power: 277,
        inverter_power: 1384,
      )
    end
  end

  context 'with the PV modules temporarily removed' do
    let(:filename) { 'no-pv-2024' }

    it 'keeps the house and meter readings when PV production is zero' do
      expect(points.size).to eq(288)
      expect(points[144][:fields]).to include(
        inverter_power: 0,
        house_power: 384,
        grid_import_power: 384,
        battery_soc: 41.89,
      )
    end
  end
end
