require 'date'
require 'tzinfo'

# Wall-clock time in a time zone, as epoch seconds.
#
# TZInfo answers this. What is ours is the zone the import runs in, and what to
# answer on the two days a year the clock moves.
class LocalTime
  class << self
    # The zone the import runs in. Set once at startup, as `Time.zone` was.
    attr_reader :zone

    def zone=(name)
      @zone = new(name)
    end
  end

  def initialize(name)
    @name = name
    @timezone = TZInfo::Timezone.get(name)
  end

  attr_reader :name

  # `dst: true` reads an hour that exists twice as the first of the two.
  def epoch(year, month, day, hour, minute, second)
    timestamp =
      @timezone.local_timestamp(year, month, day, hour, minute, second, 0, true)

    timestamp.value
  rescue TZInfo::PeriodNotFound
    # A stamp the clock skipped is read as the hour it jumped to.
    jumped = Time.utc(year, month, day, hour, minute, second) + 3600

    epoch(jumped.year, jumped.month, jumped.day, jumped.hour, jumped.min, jumped.sec)
  end

  # The day the clock shows at `epoch`.
  def date(epoch)
    @timezone.to_local(Time.at(epoch)).to_date
  end

  # The second moment the clock shows the time of `epoch`, one hour later on
  # the day the clock moves back. Nil when the clock shows that time once.
  #
  # Asked for every row of a file. Two lookups in TZInfo cost about 40% of the
  # time a Fronius row takes, so the period of the last lookup is kept: the
  # offset is constant within it, and the clock repeats no time there.
  def repeat(epoch)
    later = epoch + 3600
    return if @period&.cover?(epoch) && @period.cover?(later)

    later if offset(epoch) - offset(later) == 3600
  end

  private

  # The offset at `epoch`. Keeps the period it belongs to, as a range of
  # epochs: a period without a start or an end gives an open range.
  def offset(epoch)
    period = @timezone.period_for(Time.at(epoch))
    @period = (period.starts_at&.value)...(period.ends_at&.value)

    period.utc_total_offset
  end
end
