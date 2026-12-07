require_relative 'base_adapter'

# A report of detail data from Fronius Solarweb. The user puts it together
# from the columns Solarweb offers, so only the core columns are required.
class FroniusAdapter < BaseAdapter
  def self.csv_options
    # The second row holds the units, as in `[dd.MM.yyyy HH:mm],[Wh],...`.
    # Keep empty cells as strings; nil from a short row still means broken data.
    { col_sep: ',', skip_lines: /\A\[/, nil_value: '' }
  end

  # The time comes first, and the columns every report needs follow in any
  # order. Compared cell by cell: a report can add a column per device, named
  # by the user, and `Verbrauch | Gerät` is not `Verbrauch`.
  def self.probe?(first_line)
    # `chomp` drops the CR that CsvProbe leaves of a CR+CR+LF line ending.
    time, *columns = first_line.delete_prefix("\uFEFF").chomp.split(',')

    TIME_COLUMNS.include?(time) &&
      POWER_COLUMNS.values.all? { |names| names.any? { |name| columns.include?(name) } }
  end

  TIME_COLUMNS = ['Datum und Uhrzeit', 'Date and time'].freeze

  # Detail data comes in steps of 5 minutes. A row holds the energy of one
  # step, read as the average power over it: Wh * 12 = W.
  STEP = 5 * 60
  STEPS_PER_HOUR = 3600 / STEP

  POWER_COLUMNS = {
    inverter_power: ['PV Produktion', 'PV production'],
    house_power: %w[Verbrauch Consumption],
    grid_import_power: ['Energie vom Netz bezogen', 'Energy from grid'],
    grid_export_power: ['Energie ins Netz eingespeist', 'Energy to grid'],
  }.freeze

  # A system without a battery has none of these.
  BATTERY_COLUMNS = {
    battery_charging_power: ['Energie in Batterie gespeichert', 'Energy to battery'],
    battery_discharging_power: ['Energie aus Batterie bezogen', 'Energy from battery'],
  }.freeze

  # The combined SoC of all batteries, or else the SoC of one device, as in
  # `State of Charge | BatteryManagementSystem`.
  SOC_COLUMNS = ['State of charge combined', 'State of Charge'].freeze

  # 01.12.2026 00:05
  TIMESTAMP = /\A(\d{2})\.(\d{2})\.(\d{4}) (\d{2}):(\d{2})\z/

  def initialize(headers, config:)
    super

    @time_column = column(*TIME_COLUMNS)
    @power_columns = POWER_COLUMNS.transform_values { |names| column(*names) }
    BATTERY_COLUMNS.each do |sensor, names|
      index = optional_column(*names)
      @power_columns[sensor] = index if index
    end
    @soc_column = optional_column(*soc_headers(headers))
  end

  # Solarweb shows the hour that the clock repeats in autumn only once, and
  # adds up the readings of both. Each of the two hours gets one half: for
  # the SoC, the half of the sum is the average of the two readings.
  def points(row)
    time = time(row)
    check_step(row, time) unless @step_checked
    repeat = LocalTime.zone.repeat(time)
    return points_at(time, values(row)) unless repeat

    halves = values(row, 0.5)
    points_at(time, halves) + points_at(repeat, halves)
  end

  def time(row)
    LocalTime.zone.epoch(*clock(row))
  end

  # `share` is the part of the readings that belongs to one point.
  def values(row, share = 1)
    values = {}

    @power_columns.each do |sensor, index|
      values[sensor] = watt(row, index, share)
    end
    values[:battery_soc] = percent(row, @soc_column, share) if @soc_column

    values
  end

  private

  # Year, month, day, hour, minute and second that a row shows.
  def clock(row)
    stamp = row[@time_column]
    match =
      TIMESTAMP.match(stamp) ||
      raise(ArgumentError, "Not a Fronius timestamp: #{stamp.inspect}")

    [match[3].to_i, match[2].to_i, match[1].to_i, match[4].to_i, match[5].to_i, 0]
  end

  # Solarweb also offers steps other than 5 minutes, and Wh * 12 = W is wrong
  # for them. The first two rows of a file show its step. A later gap in the
  # readings does not matter: it is no reason to refuse the file.
  #
  # Where the clock moves, one of the two distances is 5 minutes still: the
  # elapsed time in spring (01:55 to 03:00), and the clock in autumn (02:55
  # to 03:00, as Solarweb shows the repeated hour once).
  def check_step(row, time)
    wall = Time.utc(*clock(row)).to_i
    return @first_step = [time, wall] unless @first_step

    @step_checked = true
    distances = [time - @first_step[0], wall - @first_step[1]]
    return if distances.include?(STEP)

    raise ArgumentError,
          "Fronius report has steps of #{distances.max / 60} minutes, " \
          "but the importer reads steps of #{STEP / 60} minutes only"
  end

  # The headers that carry a SoC, in the order of SOC_COLUMNS.
  def soc_headers(headers)
    SOC_COLUMNS.filter_map do |soc|
      headers.find { |name| name.split(' | ').first == soc }
    end
  end

  def sensors
    @soc_column ? [*@power_columns.keys, :battery_soc] : @power_columns.keys
  end

  # Empty cells and `n/a` are steps without data, not readings of zero.
  def watt(row, index, share)
    value = read(row, index)
    return if value.empty? || value == 'n/a'

    (value.to_f * STEPS_PER_HOUR * share).round
  end

  def percent(row, index, share)
    value = read(row, index)
    return if value.empty? || value == 'n/a'

    (value.to_f * share).round(2)
  end
end
