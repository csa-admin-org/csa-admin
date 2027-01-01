# frozen_string_literal: true

require "kramdown"
require "nokogiri"

class Update
  include Comparable

  PER_PAGE = 10
  Metadata = Data.define(:path, :name, :date)

  def self.all
    metadata.map { |update| new(update.path) }
  end

  def self.for_year(year)
    year =
      case year
      when Integer then year
      when String then Integer(year, 10)
      else return []
      end
    metadata.select { |update| update.date.year == year }.map { |update| new(update.path) }
  rescue ArgumentError
    []
  end

  def self.years
    metadata.map { |update| update.date.year }.uniq
  end

  def self.unread_count(admin)
    updates = metadata
    return updates.size unless admin.latest_update_read?

    updates.index { |update| update.name == admin.latest_update_read } || 1
  end

  def self.unread_names(admin)
    metadata.first(unread_count(admin)).to_set(&:name)
  end

  def self.mark_as_read!(admin)
    admin.update!(latest_update_read: metadata.first.name)
  end

  def initialize(filepath)
    @filepath = filepath
  end

  def body(context)
    @body ||= begin
      body = File.read(@filepath)
      result = ERB.new(body).result(context)
      doc = Nokogiri::HTML::DocumentFragment.parse(Kramdown::Document.new(result).to_html)
      doc.css("h1, h2, h3, h4, h5").each do |heading|
        heading.name = "h#{heading.name[1].to_i + 1}"
      end
      doc.to_html.html_safe
    end
  end

  def name
    @name ||= filename.sub(/\A_\d{8}_/, "").sub(/\.[a-z]{2}\z/, "")
  end

  def date
    @date ||= Date.parse(filename[/\d+/])
  end

  def <=>(other)
    date <=> other.date
  end

  class << self
    private

    def metadata
      @metadata_by_locale ||= {}
      @metadata_by_locale[I18n.locale] ||= begin
        path = Rails.root.join("app/views/updates", "*.#{I18n.locale}.md.erb")
        Dir.glob(path).map { |filepath|
          filename = File.basename(filepath, ".md.erb")
          Metadata.new(
            path: filepath,
            name: filename.sub(/\A_\d{8}_/, "").sub(/\.[a-z]{2}\z/, ""),
            date: Date.parse(filename[/\d+/]))
        }.sort_by { |update| [ update.date, update.name ] }.reverse.freeze
      end
    end
  end

  private

  def filename
    @filename ||= File.basename(@filepath, ".md.erb")
  end
end
