# frozen_string_literal: true

class FiscalYear
  include Comparable

  def self.current(start_month: 1)
    new(Date.current, start_month: start_month)
  end

  def self.for(date_or_year, start_month: 1)
    case date_or_year
    when Date, DateTime, ActiveSupport::TimeWithZone
      new(date_or_year, start_month: start_month)
    when String, Integer
      new(Date.new(date_or_year.to_i, start_month), start_month: start_month)
    when FiscalYear then date_or_year
    else
      raise ArgumentError, "invalid date or year"
    end
  end

  def self.year_for(date, start_month: 1)
    date.month >= start_month ? date.year : date.year - 1
  end

  def initialize(date, start_month: 1)
    @start_month = start_month
    @date = date
  end

  def beginning_of_year
    @date.beginning_of_year + months_diff
  end

  def end_of_year
    @date.end_of_year + months_diff
  end

  def range
    beginning_of_year..end_of_year
  end

  def include?(date)
    range.cover?(date)
  end

  def past?
    end_of_year.past?
  end

  def standard?
    months_diff.zero?
  end

  def to_s
    if range.min.year == range.max.year
      range.min.year.to_s
    else
      [ range.min.year, range.max.year.to_s.last(2) ].join("-")
    end
  end

  def year
    beginning_of_year.year
  end

  def <=>(other)
    year <=> other.year
  end

  def fy_month(date)
    ((date.month - @start_month) % 12) + 1
  end

  def current_quarter_range
    quarter = ((fy_month(Date.current) - 1) / 3) + 1
    min = (beginning_of_year + ((quarter - 1) * 3).months).beginning_of_day
    max = (min + 2.months).end_of_month
    min..max
  end

  def cweek_year(cweek)
    return year if standard?

    cweek >= beginning_of_year.cweek ? beginning_of_year.year : end_of_year.year
  end

  def cweek_range(first_cweek, last_cweek)
    first_year = cweek_year(first_cweek) if first_cweek
    last_year = cweek_year(last_cweek) if last_cweek
    if first_cweek && last_cweek && !standard? &&
        cweek_key(last_year, last_cweek) < cweek_key(first_year, first_cweek) &&
        (last_cweek < first_cweek || last_cweek == end_of_year.cweek)
      last_year = end_of_year.year
    end
    [ first_year, last_year ]
  end

  def covers_cweek?(date, first_cweek:, last_cweek:, exclude_cweek_range: false)
    return true if first_cweek.blank? && last_cweek.blank?

    first_year, last_year = cweek_range(first_cweek, last_cweek)
    key = cweek_key(date.cwyear, date.cweek)

    if first_cweek.present? && last_cweek.present?
      first_key = cweek_key(first_year, first_cweek)
      last_key = cweek_key(last_year, last_cweek)
      after_first = key >= first_key
      before_last = key <= last_key
      in_range = first_key > last_key ? (after_first || before_last) : (after_first && before_last)
      exclude_cweek_range ? !in_range : in_range
    elsif first_cweek.present?
      key >= cweek_key(first_year, first_cweek)
    else
      key <= cweek_key(last_year, last_cweek)
    end
  end

  private

  def cweek_key(year, cweek)
    (year * 100) + cweek
  end

  def months_diff
    if @date.month < @start_month
      - (13 - @start_month).months
    else
      (@start_month - 1).months
    end
  end
end
