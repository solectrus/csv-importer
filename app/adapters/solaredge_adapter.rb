require_relative 'base_adapter'

class SolaredgeAdapter < BaseAdapter
  def self.csv_options
    { col_sep: ',' }
  end

  def self.probe?(first_line)
    first_line.include?(
      'Time,Energie (Wh),ZählerBezugs-Zähler E (Wh),ZählerEinspeise-Zähler E (Wh)',
    )
  end

  SENSORS = %i[
    inverter_power
    house_power
    grid_import_power
    grid_export_power
  ].freeze

  # The export reports one row per day. It is spread over the day in 5 minute
  # steps: 288 points per row and measurement, and 276 or 300 on the days the
  # clock moves.
  INTERVAL = 5 * 60

  # 10.10.2021
  TIMESTAMP = /\A(\d{2})\.(\d{2})\.(\d{4})\z/

  def initialize(headers, config:)
    super

    @time_column = column('Time')
    @inverter_column = column('Energie (Wh)')
    @grid_import_column = column('ZählerBezugs-Zähler E (Wh)')
    @grid_export_column = column('ZählerEinspeise-Zähler E (Wh)')
  end

  # Every point of a day carries the same fields, so they are built once and
  # shared - frozen, because all points of the day hold the very same hash.
  def points(row)
    midnight = time(row)
    steps = seconds(date(row)) / INTERVAL
    values = values(row)

    groups.flat_map do |measurement, fields|
      shared = fields_of(fields, values).freeze

      Array.new(steps) do |step|
        { time: midnight + (step * INTERVAL), name: measurement, fields: shared }
      end
    end
  end

  def time(row)
    midnight(date(row))
  end

  # The energy of a whole day, read as the average power over it: Wh / 24 = W,
  # and / 23 or / 25 on the days the clock moves. There is no reading for the
  # house, so it is what the inverter made plus what came from the grid, less
  # what went to it.
  def values(row)
    hours = seconds(date(row)).fdiv(3600)
    inverter = watt_hours(row, @inverter_column)
    grid_import = watt_hours(row, @grid_import_column)
    grid_export = watt_hours(row, @grid_export_column)

    {
      inverter_power: average(inverter, hours),
      house_power: average(inverter - grid_export + grid_import, hours),
      grid_import_power: average(grid_import, hours),
      grid_export_power: average(grid_export, hours),
    }
  end

  private

  def sensors
    SENSORS
  end

  def watt_hours(row, index)
    read(row, index).to_f.round
  end

  def date(row)
    stamp = row[@time_column]
    match =
      TIMESTAMP.match(stamp) ||
      raise(ArgumentError, "Not a SolarEdge timestamp: #{stamp.inspect}")

    Date.new(match[3].to_i, match[2].to_i, match[1].to_i)
  end

  def midnight(date)
    LocalTime.zone.epoch(date.year, date.month, date.day, 0, 0, 0)
  end

  # How long the day lasts on the local clock: 23, 24 or 25 hours.
  def seconds(date)
    midnight(date.next_day) - midnight(date)
  end

  def average(watt_hours, hours)
    watt_hours.fdiv(hours).round
  end
end
