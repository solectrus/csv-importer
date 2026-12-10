require 'csv'
require_relative 'app_logger'
require_relative 'flux_writer'
require_relative 'csv_probe'
require_relative 'span'

class Import
  def self.run(config:)
    import = new(config:)

    AppLogger.instance.info "Importing data from #{config.import_folder} ..."

    count = 0
    Dir
      .glob("#{config.import_folder}/**/*.csv")
      .each do |file_path|
        import.process(file_path)
        count += 1

        import.pause
      end

    AppLogger.instance.info "Imported #{count} files"

    count
  end

  def initialize(config:)
    @config = config
  end

  attr_reader :config

  # Rows are parsed, turned into points and sent one batch at a time. Holding
  # a whole file at every stage cost about 45 times its size in memory - and a
  # year of readings in one file is a file somebody has.
  def process(file_path)
    adapter_class = CsvProbe.new(file_path).adapter_class
    buffer = []
    rows = 0
    span = Span.new

    each_row(file_path, adapter_class) do |adapter, row|
      rows += 1
      points = adapter.points(row)
      span.add(points)
      buffer.concat(points)
      next if buffer.size < FluxWriter::BATCH_SIZE

      writer.push(buffer)
      buffer = []
    end
    writer.push(buffer)

    # HELIOS reads this line: it counts the files done, and resets the daily
    # summaries of the days in the span. Every file of the total logs it, so
    # HELIOS can tell whether it has read the line of each. The span goes
    # before the rows, as released versions of HELIOS expect `, <N> rows)` at
    # the end. A file without a point has no days: it holds its header row
    # only, or SENEC_IGNORE drops every column.
    summary = [adapter_class, span.days, "#{rows} rows"].compact.join(', ')
    AppLogger.instance.info "Imported #{file_path} (#{summary})"
  end

  # Each row of a file, with the adapter of the file
  def each_row(file_path, adapter_class)
    adapter = nil

    CSV.parse(file_content(file_path), **adapter_class.csv_options) do |row|
      # The first row names the columns, and is what the adapter is built from.
      next adapter = adapter_class.new(row, config:) if adapter.nil?

      yield adapter, row
    end
  end

  def pause
    return unless config.import_pause.positive?

    AppLogger.instance.info "Pausing for #{config.import_pause} seconds..."
    sleep(config.import_pause)
  end

  def file_content(file_path)
    # Read file content, remove UTF-8 BOM
    content = File.read(file_path, encoding: 'bom|utf-8')

    # Remove Windows line endings (CR+CR+LF -> LF). Replaced in place: the
    # content is ours alone, and a copy of it is one per file thrown away again.
    content.gsub!("\r\r\n", "\n") || content
  end

  private

  # One writer for the whole run: it holds the client, and the names it has
  # escaped once are the same in every file.
  def writer
    @writer ||= FluxWriter.new(config:)
  end
end
