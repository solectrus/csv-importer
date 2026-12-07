describe CsvProbe do
  let(:checker) { described_class.new(file_path) }

  describe '#adapter_class' do
    # Each example builds its own probe: a `let` redefined in a loop would
    # give every example the last file.
    {
      'spec/data/senec/*.csv' => SenecAdapter,
      'spec/data/sungrow/*.csv' => SungrowAdapter,
      'spec/data/solaredge/*.csv' => SolaredgeAdapter,
      'spec/data/fronius*/*.csv' => FroniusAdapter,
    }.each do |pattern, adapter_class|
      Dir.glob(pattern).each do |file_path|
        it "returns #{adapter_class} for #{file_path}" do
          expect(described_class.new(file_path).adapter_class).to eq(adapter_class)
        end
      end
    end

    context 'when something different is given' do
      let(:file_path) { 'README.md' }

      it 'fails' do
        expect { checker.adapter_class }.to raise_error(
          StandardError,
          /Unknown data format in README.md/,
        )
      end
    end
  end
end
