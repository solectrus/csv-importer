require 'tmpdir'
require 'fileutils'

describe Import do
  let(:config) { Config.from_env(import_pause: 0.01) }

  # A run has one config, and the config fixes the measurement of every sensor.
  # One run over all exports therefore writes every line into the same
  # measurement, whatever file the line came from - and a recorded body does not
  # say which export it holds. One run per vendor names the measurement after
  # the vendor, so the cassettes stay readable and a misread file shows up.
  describe '.run' do
    subject(:run) { described_class.run(config:) }

    let(:config) do
      Config.from_env(
        import_pause: 0.01,
        import_folder: "spec/data/#{folder}",
        **sensors_in(measurement),
      )
    end

    # The measurement of a sensor, and the field it goes under.
    def sensors_in(measurement)
      {
        influx_sensor_inverter_power: "#{measurement}:inverter_power",
        influx_sensor_house_power: "#{measurement}:house_power",
        influx_sensor_grid_import_power: "#{measurement}:grid_power_plus",
        influx_sensor_grid_export_power: "#{measurement}:grid_power_minus",
        influx_sensor_battery_charging_power: "#{measurement}:bat_power_plus",
        influx_sensor_battery_discharging_power:
          "#{measurement}:bat_power_minus",
        influx_sensor_battery_soc: "#{measurement}:bat_fuel_charge",
      }
    end

    context 'with the SENEC exports', vcr: { cassette_name: 'import_senec' } do
      let(:folder) { 'senec' }
      let(:measurement) { 'SENEC' }

      it { is_expected.to eq(5) }
    end

    context 'with the SolarEdge export',
            vcr: { cassette_name: 'import_solaredge' } do
      let(:folder) { 'solaredge' }
      let(:measurement) { 'SolarEdge' }

      it { is_expected.to eq(1) }
    end

    context 'with the Sungrow exports',
            vcr: { cassette_name: 'import_sungrow' } do
      let(:folder) { 'sungrow' }
      let(:measurement) { 'Sungrow' }

      it { is_expected.to eq(2) }
    end

    context 'with the Fronius export',
            vcr: { cassette_name: 'import_fronius' } do
      let(:folder) { 'fronius' }
      let(:measurement) { 'Fronius' }

      it { is_expected.to eq(1) }
    end
  end

  describe '#process' do
    subject(:process) { import.process(file_path) }

    let(:import) { described_class.new(config:) }
    let(:writer) { instance_double(FluxWriter, push: nil) }

    let(:line) { logged_line { process } }

    before { allow(FluxWriter).to receive(:new).and_return(writer) }

    # The pattern released versions of HELIOS count the files done with.
    # They pull the `latest` image, so the line must match it still.
    shared_examples 'a line HELIOS counts as a file done' do
      it { expect(line).to match(/Imported .+ \(.+, \d+ (?:rows|points)\)/) }
    end

    # A file written for the example, from its `content`
    shared_context 'with a file of its own' do
      let(:file_path) { "#{tmp_dir}/import.csv" }
      let(:tmp_dir) { Dir.mktmpdir }
      let(:senec_header) { File.open('spec/data/senec/week-11-2022.csv', &:readline).chomp }

      before { File.write(file_path, content) }

      after { FileUtils.remove_entry(tmp_dir) }
    end

    context 'with a file that holds rows' do
      let(:file_path) { 'spec/data/senec/week-11-2022.csv' }

      it 'sends its points' do
        process
        expect(writer).to have_received(:push).once
      end
    end

    context 'with a file over several days' do
      let(:file_path) { 'spec/data/solaredge/input.csv' }

      it 'logs the first and the last day' do
        expect(line).to eq(
          "Imported #{file_path} (SolaredgeAdapter, 2021-10-10..2021-10-28, 19 rows)",
        )
      end

      it_behaves_like 'a line HELIOS counts as a file done'
    end

    context 'with the rows in reverse order' do
      include_context 'with a file of its own'

      let(:content) do
        header, *rows = File.readlines('spec/data/solaredge/input.csv')
        [header, *rows.reverse].join
      end

      it 'logs the first and the last day all the same' do
        expect(line).to eq(
          "Imported #{file_path} (SolaredgeAdapter, 2021-10-10..2021-10-28, 19 rows)",
        )
      end
    end

    # 23:55 and 00:05 in Berlin are 22:55 and 23:05 in UTC, one day only.
    context 'with a point on each side of local midnight' do
      include_context 'with a file of its own'

      let(:content) do
        "#{senec_header}\n14.03.2022 23:55:00;0,2;0;0,2;0;0;0;0;0\n" \
          "15.03.2022 00:05:00;0,2;0;0,2;0;0;0;0;0\n"
      end

      it 'logs the days of the local clock' do
        expect(line).to eq("Imported #{file_path} (SenecAdapter, 2022-03-14..2022-03-15, 2 rows)")
      end
    end

    context 'with every SENEC column ignored' do
      let(:file_path) { 'spec/data/senec/week-11-2022.csv' }
      let(:config) do
        Config.from_env(
          senec_ignore: %i[
            inverter_power house_power grid_power_plus grid_power_minus
            bat_power_plus bat_power_minus bat_fuel_charge
          ],
        )
      end

      it 'logs the file without days' do
        expect(line).to eq("Imported #{file_path} (SenecAdapter, 8 rows)")
      end

      it_behaves_like 'a line HELIOS counts as a file done'
    end

    context 'with a file that holds nothing but its header row' do
      include_context 'with a file of its own'

      let(:content) { "#{senec_header}\n" }

      it 'sends no point' do
        process
        expect(writer).to have_received(:push).with([])
      end

      it 'logs the file without days' do
        expect(line).to eq("Imported #{file_path} (SenecAdapter, 0 rows)")
      end

      it_behaves_like 'a line HELIOS counts as a file done'
    end
  end

  describe '#pause' do
    subject(:pause) { import.pause }

    let(:import) { described_class.new(config:) }

    context 'with a pause configured' do
      let(:config) { Config.from_env(import_pause: 0.01) }

      it 'waits' do
        allow(import).to receive(:sleep)

        pause

        expect(import).to have_received(:sleep).with(0.01)
      end
    end

    context 'without a pause configured' do
      let(:config) { Config.from_env(import_pause: 0) }

      it 'does not wait' do
        allow(import).to receive(:sleep)

        pause

        expect(import).not_to have_received(:sleep)
      end
    end
  end
end
