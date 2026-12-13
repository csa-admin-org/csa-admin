# frozen_string_literal: true

require "kramdown"
require "nokogiri"

# PORO representing a handbook page — static Markdown/ERB documentation
# embedded in the app at /handbook/:id.
#
# Two usage modes:
#   1. Instance mode: renders a single page via ERB + Kramdown,
#      requires a controller binding for helpers like Current.org, feature?().
#   2. Class-level search (via Handbook::Search concern): parses raw markdown
#      with regex to extract headings, resolving only safe ERB human-name calls.
#      Results are cached per locale (invalidated on app restart).
#
# Country-specific content:
#   Wrap sections with <!-- country:XX --> / <!-- /country:XX --> markers.
#   These blocks are stripped for non-matching orgs in both rendering and search.
class Handbook
  include Comparable
  include Search

  DIR_PATH = "app/views/handbook"

  COUNTRY_SECTION_REGEX = /<!-- country:(!?\w+) -->\n?(.*?)<!-- \/country:\1 -->\n?/m
  DEMO_ONLY_PAGES = %i[setup].freeze

  attr_reader :name

  def self.all(context, locale = I18n.locale)
    path = Rails.root.join(DIR_PATH, "*.#{locale}.md.erb")
    Dir.glob(path).filter_map { |path|
      name = File.basename(path, ".#{locale}.md.erb")
      handbook = new(name, context, locale)
      handbook if handbook.content?
    }.sort
  end

  def self.filter_country_sections(text, country_code = Current.org.country_code)
    text.gsub(COUNTRY_SECTION_REGEX) do
      code = $1
      if code.start_with?("!")
        code.delete_prefix("!") != country_code ? $2 : ""
      else
        code == country_code ? $2 : ""
      end
    end
  end

  def initialize(name, context, locale = I18n.locale)
    @name = name
    @context = context
    @locale = locale
  end

  def filepath
    Rails.root.join(DIR_PATH, "#{name}.#{@locale}.md.erb")
  end

  def body
    @body ||= doc.children
      .reject { |node| node.element? && node.name == "h1" }
      .map(&:to_html)
      .join
      .html_safe
  end

  def doc
    @doc ||= begin
      html = Kramdown::Document.new(ERB.new(filtered_markdown).result(@context)).to_html
      fragment = Nokogiri::HTML::DocumentFragment.parse(html)
      fragment.css("table").each { |table| wrap_table(table) }
      fragment.css("blockquote").each { |quote| promote_warning_callout(quote) }
      fragment
    end
  end

  def title
    @title ||= begin
      if (heading = filtered_markdown[/^#\s+(.+)$/, 1])
        rendered = heading.include?("<%") ? ERB.new(heading).result(@context) : heading
        rendered.strip
      else
        doc.at_css("h1")&.text
      end
    end
  end

  def subtitles
    @subtitles ||= doc.css("h2").filter_map { |heading|
      [ heading.text, heading[:id] ] if heading[:id].present?
    }
  end

  def restricted?
    name.to_sym.in?(Organization.restricted_features)
  end

  def demo_only?
    name.to_sym.in?(DEMO_ONLY_PAGES)
  end

  # True when the page has visible content after country-section filtering.
  # Cheaper than rendering body — reads the raw file and checks for an H1.
  def content?
    filtered_markdown.match?(/^#\s+.+$/)
  end

  def <=>(other)
    pin = pinned_rank <=> other.pinned_rank
    return pin unless pin.zero?

    I18n.transliterate(title) <=> I18n.transliterate(other.title)
  end

  def pinned_rank
    name == "getting_started" ? 0 : 1
  end
  protected :pinned_rank

  private

  def filtered_markdown
    @filtered_markdown ||= self.class.filter_country_sections(File.read(filepath))
  end

  # "> [!WARNING]" on the first line of a blockquote. Ordinary ">" notes stay
  # yellow quotes; this marker becomes a warning callout. Blockquotes are
  # already used throughout the handbook, so they cannot all be warnings.
  def promote_warning_callout(quote)
    paragraph = quote.element_children.find { |node| node.name == "p" }
    return unless paragraph

    rest = paragraph.inner_html.sub(/\A\[!WARNING\]\s*/, "")
    return if rest == paragraph.inner_html

    if rest.blank?
      paragraph.remove
    else
      paragraph.inner_html = rest
    end

    quote["class"] = "markdown-callout"
    quote.prepend_child(Nokogiri::HTML::DocumentFragment.parse(warning_icon_svg))
  end

  def warning_icon_svg
    @warning_icon_svg ||= begin
      svg = Nokogiri::HTML::DocumentFragment.parse(
        File.read(Rails.root.join("app/assets/images/icons/triangle-alert.svg"))
      ).at_css("svg")
      svg["class"] = "markdown-callout-icon"
      svg["aria-hidden"] = "true"
      svg.to_html
    end
  end

  # A scroll container so a wide markdown table cannot stretch the page.
  def wrap_table(table)
    wrapper = table.document.create_element("div")
    wrapper["class"] = "markdown-table"
    table.replace(wrapper)
    wrapper.add_child(table)
  end
end
