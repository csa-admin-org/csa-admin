# frozen_string_literal: true

module Newsletter::Template::BlockSplitting
  extend ActiveSupport::Concern

  CONTENT_OPEN_RE = /\{%-?\s*content(?:\s+(.*?))?\s*-?%\}/m
  BALANCED_HTML_TAGS = %w[
    table thead tbody tfoot tr td th
    div section article main header footer
    ul ol li blockquote p
  ].freeze

  class_methods do
    # Splits a per-locale hash of legacy newsletter template Liquid HTML strings
    # into an ordered array of block specs for Newsletter::Template::Block.
    # Returns [ block_specs, fallback_used ].
    def split_blocks(contents)
      contents = (contents || {}).transform_keys(&:to_s)
      non_blank_locales = contents.select { |l, v| l.in?(Organization.languages) && v.to_s.strip.present? }.keys
      return [ [], false ] if non_blank_locales.empty?

      parsed = parse_structured_newsletter_locales(contents, non_blank_locales)
      unless parsed
        return [
          [ {
            role: "body",
            position: 0,
            block_id: nil,
            titles: {},
            public_content: false,
            contents: non_blank_locales.index_with { |l| contents[l].to_s.strip }
          } ],
          true
        ]
      end

      [ build_block_specs(parsed, non_blank_locales), false ]
    end

    private

    def parse_structured_newsletter_locales(contents, locales)
      per_locale = {}
      locales.each do |locale|
        parsed = parse_newsletter_locale(contents[locale])
        return nil unless parsed

        per_locale[locale] = parsed
      end

      signatures = locales.map { |l|
        per_locale[l][:middle].map { |c| [ c[:kind], c[:block_id], c[:public_content] ] }
      }.uniq
      return nil if signatures.size > 1

      content_ids = per_locale[locales.first][:middle].filter_map { |c| c[:block_id] if c[:kind] == "content" }
      return nil if content_ids.uniq.size != content_ids.size

      per_locale
    end

    def parse_newsletter_locale(raw_content)
      source = raw_content.to_s.gsub("\r\n", "\n").gsub("\r", "\n")
      template = Liquid::Template.parse(source)
      top_content_nodes = template.root.nodelist.select { |n| n.class.name == "Liquid::ContentBlock" }

      spans = extract_content_spans(source)
      return nil unless spans
      return nil unless spans.size == top_content_nodes.size
      return nil unless spans.map { |s| s[:block_id] } == top_content_nodes.map(&:id)
      return nil unless spans.map { |s| s[:public_content] } == top_content_nodes.map(&:public?)

      chunks = build_newsletter_chunks(source, spans)
      return nil unless chunks.all? { |c| c[:kind] != "freeform" || balanced_html?(c[:raw]) }

      first_c = chunks.index { |c| c[:kind] == "content" }
      last_c = chunks.rindex { |c| c[:kind] == "content" }

      if first_c.nil?
        return {
          header: nil,
          middle: chunks.first ? [ { kind: "freeform", raw: chunks.first[:raw] } ] : [],
          footer: nil
        }
      end

      {
        header: first_c > 0 ? chunks[0][:raw] : nil,
        middle: chunks[first_c..last_c],
        footer: last_c < chunks.size - 1 ? chunks[last_c + 1][:raw] : nil
      }
    rescue Liquid::Error, RuntimeError
      nil
    end

    def extract_content_spans(source)
      spans = []
      pos = 0

      while (match = CONTENT_OPEN_RE.match(source, pos))
        markup = match[1].to_s.strip
        body_start = match.end(0)
        end_match = Liquid::LexxyCodec.find_matching_block_end(source, "content", body_start)
        return nil unless end_match

        attrs = Liquid::LexxyCodec.parse_content_markup(markup)
        return nil unless attrs[:id].present? && attrs[:id].match?(Newsletter::Template::Block::BLOCK_ID_FORMAT)

        spans << {
          start: match.begin(0),
          end: end_match.end(0),
          block_id: attrs[:id],
          title: attrs[:title],
          public_content: attrs[:public],
          raw_body: source[body_start...end_match.begin(0)]
        }
        pos = end_match.end(0)
      end

      spans
    end

    def build_newsletter_chunks(source, spans)
      chunks = []
      pos = 0

      spans.each do |span|
        leading = source[pos...span[:start]].strip
        chunks << { kind: "freeform", raw: leading } if leading.present?

        chunks << {
          kind: "content",
          block_id: span[:block_id],
          title: span[:title],
          public_content: span[:public_content],
          raw: span[:raw_body].strip
        }
        pos = span[:end]
      end

      trailing = source[pos..].strip
      chunks << { kind: "freeform", raw: trailing } if trailing.present?
      chunks
    end

    def build_block_specs(per_locale, locales)
      specs = []

      header_contents = locales.each_with_object({}) { |l, h|
        val = per_locale[l][:header]
        h[l] = val if val.present?
      }
      if header_contents.any?
        specs << {
          role: "header",
          position: 0,
          block_id: nil,
          titles: {},
          public_content: false,
          contents: header_contents
        }
      end

      middle_template = per_locale[locales.first][:middle]
      middle_template.each_with_index do |proto, idx|
        if proto[:kind] == "content"
          specs << {
            role: "body",
            position: idx,
            block_id: proto[:block_id],
            titles: locales.each_with_object({}) { |l, h|
              val = per_locale[l][:middle][idx]&.dig(:title)
              h[l] = val if val.present?
            },
            public_content: proto[:public_content],
            contents: locales.each_with_object({}) { |l, h|
              val = per_locale[l][:middle][idx]&.dig(:raw)
              h[l] = val if val.present?
            }
          }
        else
          specs << {
            role: "body",
            position: idx,
            block_id: nil,
            titles: {},
            public_content: false,
            contents: locales.each_with_object({}) { |l, h|
              val = per_locale[l][:middle][idx]&.dig(:raw)
              h[l] = val if val.present?
            }
          }
        end
      end

      footer_contents = locales.each_with_object({}) { |l, h|
        val = per_locale[l][:footer]
        h[l] = val if val.present?
      }
      if footer_contents.any?
        specs << {
          role: "footer",
          position: 0,
          block_id: nil,
          titles: {},
          public_content: false,
          contents: footer_contents
        }
      end

      specs
    end

    def balanced_html?(raw)
      stripped = raw
        .gsub(/<!--.*?-->/m, "")
        .gsub(Liquid::HtmlNormalizer::LIQUID_TAG_RE, "")
        .gsub(Liquid::HtmlNormalizer::LIQUID_OUTPUT_RE, "")
      stack = []
      stripped.scan(%r{<(/?)([a-z0-9]+)\b[^>]*?(/?)>}i) do |closing, name, self_closing|
        tag = name.downcase
        next unless BALANCED_HTML_TAGS.include?(tag)
        next if self_closing == "/"

        if closing == "/"
          return false unless stack.last == tag

          stack.pop
        else
          stack.push(tag)
        end
      end
      stack.empty?
    end
  end
end
