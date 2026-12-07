describe FroniusAdapter do
  subject(:adapter) { described_class.new(headers, config:) }

  let(:config) do
    Config.from_env(
      influx_sensor_inverter_power: 'Fronius:inverter_power',
      influx_sensor_house_power: 'Fronius:house_power',
      influx_sensor_grid_import_power: 'Fronius:grid_import_power',
      influx_sensor_grid_export_power: 'Fronius:grid_export_power',
      influx_sensor_battery_charging_power: 'Fronius:battery_charging_power',
      influx_sensor_battery_discharging_power:
        'Fronius:battery_discharging_power',
      influx_sensor_battery_soc: 'Fronius:battery_soc',
    )
  end

  let(:headers) do
    [
      'Datum und Uhrzeit',
      'Direkt verbraucht',
      'Energie aus Batterie bezogen',
      'Energie in Batterie gespeichert',
      'Energie ins Netz eingespeist',
      'Energie vom Netz bezogen',
      'PV Produktion',
      'Verbrauch',
      'State of Charge | BatteryManagementSystem',
      'Verbrauch | Gerät',
    ]
  end

  let(:row) do
    ['01.12.2026 11:20', '22.68', '0.0', '0.1', '0.0', '7.0', '22.78', '29.68', '6.3', '1.0']
  end

  describe '.probe?' do
    subject(:probe) { described_class.probe?(first_line) }

    let(:first_line) { File.open(sample, &:readline).chomp }
    let(:sample) { Dir['spec/data/fronius/*.csv'].first }

    it { is_expected.to be(true) }

    context 'with a byte order mark' do
      let(:first_line) { "\uFEFF#{super()}" }

      it { is_expected.to be(true) }
    end

    context 'with a core column last and a CR left of the line ending' do
      let(:first_line) do
        'Datum und Uhrzeit,PV Produktion,Energie ins Netz eingespeist,' \
          "Energie vom Netz bezogen,Verbrauch\r"
      end

      it { is_expected.to be(true) }
    end

    context 'with the core columns in another order' do
      let(:first_line) do
        'Datum und Uhrzeit,Verbrauch,PV Produktion,' \
          'Energie ins Netz eingespeist,Energie vom Netz bezogen'
      end

      it { is_expected.to be(true) }
    end

    context 'without a core column' do
      let(:first_line) { super().sub('PV Produktion,', '') }

      it { is_expected.to be(false) }
    end

    context 'with a core column only as part of another' do
      let(:first_line) do
        'Datum und Uhrzeit,Verbrauch | Gerät,PV Produktion,' \
          'Energie ins Netz eingespeist,Energie vom Netz bezogen'
      end

      it { is_expected.to be(false) }
    end

    context 'when the time is not the first column' do
      let(:first_line) do
        'PV Produktion,Datum und Uhrzeit,Verbrauch,' \
          'Energie ins Netz eingespeist,Energie vom Netz bezogen'
      end

      it { is_expected.to be(false) }
    end

    context 'with the export of another vendor' do
      let(:first_line) { File.open('spec/data/sungrow/Tagesbericht_20230621.csv', &:readline).chomp }

      it { is_expected.to be(false) }
    end
  end

  describe '#points' do
    subject(:points) { adapter.points(row) }

    def row_at(stamp)
      [stamp, *row.drop(1)]
    end

    let(:expected_fields) do
      {
        battery_charging_power: 1,
        battery_discharging_power: 0,
        battery_soc: 6.3,
        grid_export_power: 0,
        grid_import_power: 84,
        house_power: 356,
        inverter_power: 273,
      }
    end

    it 'reads the energy of a step as the average power over it' do
      expect(points).to eq(
        [{ name: 'Fronius', time: 1_796_120_400, fields: expected_fields }],
      )
    end

    context 'without battery columns' do
      let(:headers) do
        [
          'Datum und Uhrzeit',
          'Energie ins Netz eingespeist',
          'Energie vom Netz bezogen',
          'PV Produktion',
          'Verbrauch',
        ]
      end
      let(:row) { ['01.12.2026 11:20', '0.0', '7.0', '22.78', '29.68'] }

      it 'leaves the battery out' do
        expect(points.first[:fields].keys).to contain_exactly(
          :grid_export_power,
          :grid_import_power,
          :house_power,
          :inverter_power,
        )
      end
    end

    context 'with English column names' do
      let(:headers) do
        [
          'Date and time',
          'Consumed directly',
          'Energy from battery',
          'Energy to battery',
          'Energy to grid',
          'Energy from grid',
          'PV production',
          'Consumption',
          'State of charge combined',
        ]
      end

      it 'reads the same sensors and timestamp' do
        expect(points).to eq(
          [{ name: 'Fronius', time: 1_796_120_400, fields: expected_fields }],
        )
      end
    end

    context 'with a stamp in the hour the clock repeats' do
      let(:row) do
        ['26.10.2025 02:00', '0.0', '0.0', '0.0', '0.0', '36.0', '0.0', '36.0', '11.4', '0.0']
      end

      let(:half) do
        {
          battery_charging_power: 0,
          battery_discharging_power: 0,
          battery_soc: 5.7,
          grid_export_power: 0,
          grid_import_power: 216,
          house_power: 216,
          inverter_power: 0,
        }
      end

      it 'splits the summed readings over both hours' do
        expect(points).to eq(
          [
            { name: 'Fronius', time: 1_761_436_800, fields: half },
            { name: 'Fronius', time: 1_761_440_400, fields: half },
          ],
        )
      end
    end

    context 'with a step of 5 minutes' do
      it 'accepts a later gap in the readings' do
        adapter.points(row_at('01.12.2026 11:20'))
        adapter.points(row_at('01.12.2026 11:25'))

        expect { adapter.points(row_at('01.12.2026 13:00')) }.not_to raise_error
      end

      it 'accepts the jump of the clock in spring' do
        adapter.points(row_at('30.03.2025 01:55'))

        expect { adapter.points(row_at('30.03.2025 03:00')) }.not_to raise_error
      end

      it 'accepts the end of the repeated hour in autumn' do
        adapter.points(row_at('26.10.2025 02:55'))

        expect { adapter.points(row_at('26.10.2025 03:00')) }.not_to raise_error
      end
    end

    context 'with a step of 15 minutes' do
      it 'fails' do
        adapter.points(row_at('01.12.2026 11:15'))

        expect { adapter.points(row_at('01.12.2026 11:30')) }.to raise_error(
          ArgumentError,
          'Fronius report has steps of 15 minutes, but the importer reads steps of 5 minutes only',
        )
      end
    end

    context 'with the combined SoC right of a device SoC' do
      let(:headers) { [*super().first(9), 'State of charge combined'] }
      let(:row) { [*super().first(9), '7.5'] }

      it 'reads the combined SoC' do
        expect(points.first[:fields]).to include(battery_soc: 7.5)
      end
    end

    context 'with empty cells' do
      let(:row) do
        CSV.parse_line(
          '01.12.2026 11:20,22.68,,0.1,0.0,7.0,22.78,29.68,,1.0',
          **described_class.csv_options,
        )
      end

      it 'has no value for them' do
        expect(points.first[:fields]).to include(
          battery_discharging_power: nil,
          battery_soc: nil,
        )
      end
    end

    context 'with unavailable readings' do
      let(:row) do
        ['01.12.2026 11:20', '22.68', 'n/a', '0.1', '0.0', '7.0', '22.78', '29.68', 'n/a', '1.0']
      end

      it 'has no value for them' do
        expect(points.first[:fields]).to include(
          battery_discharging_power: nil,
          battery_soc: nil,
        )
      end
    end

    context 'when a column is missing from the header row' do
      let(:headers) { ['Datum und Uhrzeit', 'Verbrauch'] }

      it 'fails for the whole file' do
        expect { adapter }.to raise_error(KeyError, /Column PV Produktion or PV production not found/)
      end
    end

    context 'when a row is too short to reach a column' do
      let(:row) { ['01.12.2026 11:20', '22.68'] }

      it 'fails' do
        expect { points }.to raise_error(KeyError, /Column PV Produktion is missing/)
      end
    end

    context 'when a row is too short to reach the state of charge' do
      let(:row) do
        ['01.12.2026 11:20', '22.68', '0.0', '0.1', '0.0', '7.0', '22.78', '29.68']
      end

      it 'fails' do
        expect { points }.to raise_error(
          KeyError,
          /Column State of Charge \| BatteryManagementSystem is missing/,
        )
      end
    end

    context 'when the timestamp has an unknown shape' do
      let(:row) { ['01.12.2026', *super().drop(1)] }

      it 'fails' do
        expect { points }.to raise_error(
          ArgumentError,
          /Not a Fronius timestamp/,
        )
      end
    end
  end
end
