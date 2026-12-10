require_relative 'local_time'

# The days the points of a file fall on, from the earliest to the latest.
#
# Rows come in no guaranteed order, so every point counts. Only the two ends
# are kept: a file can hold a year of readings.
class Span
  def add(points)
    points.each do |point|
      time = point[:time]
      @first = time if @first.nil? || time < @first
      @last = time if @last.nil? || time > @last
    end
  end

  # Both days included, as in `2025-03-29..2025-03-30`. Nil without a point.
  def days
    "#{LocalTime.zone.date(@first)}..#{LocalTime.zone.date(@last)}" if @first
  end
end
