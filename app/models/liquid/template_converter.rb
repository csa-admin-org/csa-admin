# frozen_string_literal: true

require "cgi"
require "ipaddr"
require "net/http"
require "nokogiri"
require "resolv"
require "stringio"
require "uri"

# Converts stored MailTemplate and Newsletter::Template HTML into canonical
# Lexxy-compatible Liquid HTML across all stored locales (including inactive
# templates). Migrates MailTemplate JSON contents into ActionText::RichText
# (converting remote <img> tags into Active Storage attachments). Supports
# dry-run reporting with category counts and outlier logs.
class Liquid::TemplateConverter
  Result = Data.define(:changed_records, :changed_locales, :categories, :outliers, :errors)

  REMOTE_IMG_RE = %r{<img\b[^>]*\bsrc\s*=\s*(?:"https?://[^"]+"|'https?://[^']+')[^>]*>}i
  ALLOWED_IMAGE_TYPES = %w[image/png image/jpeg image/gif image/webp].freeze
  IMAGE_TYPE_ALIASES = { "image/jpg" => "image/jpeg" }.freeze
  IMAGE_EXTENSIONS = {
    "image/png" => ".png",
    "image/jpeg" => ".jpg",
    "image/gif" => ".gif",
    "image/webp" => ".webp"
  }.freeze
  ALLOWED_IMAGE_EXTENSIONS = %w[.png .jpg .jpeg .gif .webp].freeze
  BLOCKED_IP_RANGES = [
    IPAddr.new("0.0.0.0/8"),
    IPAddr.new("10.0.0.0/8"),
    IPAddr.new("100.64.0.0/10"),
    IPAddr.new("127.0.0.0/8"),
    IPAddr.new("169.254.0.0/16"),
    IPAddr.new("172.16.0.0/12"),
    IPAddr.new("192.168.0.0/16"),
    IPAddr.new("::/128"),
    IPAddr.new("::1/128"),
    IPAddr.new("fc00::/7"),
    IPAddr.new("fe80::/10")
  ].freeze
  BLOCKED_HOST_RE = /\A(?:localhost|.*\.localhost|.*\.local|.*\.internal)\z/i
  MAX_REMOTE_IMAGE_BYTES = 10.megabytes
  MAX_REMOTE_IMAGE_REDIRECTS = 3
  REMOTE_IMAGE_OPEN_TIMEOUT = 5
  REMOTE_IMAGE_READ_TIMEOUT = 10

  CONTENT_OPEN_RE = /\{%-?\s*content(?:\s+(.*?))?\s*-?%\}/m
  BALANCED_HTML_TAGS = %w[
    table thead tbody tfoot tr td th
    div section article main header footer
    ul ol li blockquote p
  ].freeze

  def self.convert_all!(dry_run: false, io: $stdout)
    new(dry_run: dry_run, io: io).convert_all!
  end

  def self.convert_current_tenant!(dry_run: false, io: nil)
    new(dry_run: dry_run, io: io).convert_current_tenant!
  end

  # Splits a per-locale hash of legacy newsletter template Liquid HTML strings
  # into an ordered array of block specs for Newsletter::Template::Block.
  # Returns [ block_specs, fallback_used ].
  def self.split_newsletter_blocks(contents)
    new(dry_run: true).split_newsletter_blocks(contents)
  end

  def initialize(dry_run: false, io: nil)
    @dry_run = dry_run
    @io = io
    @changed_records = 0
    @changed_locales = 0
    @categories = Hash.new(0)
    @outliers = []
    @errors = []
    @remote_image_blobs = {}
  end

  def convert_all!
    Tenant.switch_each do
      convert_current_tenant!(print_report: false)
    end
    report if @io
    result
  end

  def convert_current_tenant!(print_report: true)
    convert_mail_templates
    convert_newsletter_templates
    report if print_report && @io
    result
  end

  def convert_html(html, kind:, tenant: Tenant.current, identifier: nil, locale: nil)
    return "" if html.nil?

    source = html.to_s.gsub("\r\n", "\n").gsub("\r", "\n")
    return "" if source.strip.empty?

    out = source.dup

    # 1. Strip HTML comments.
    if out.match?(/<!--.*?-->/m)
      @categories[:stripped_html_comments] += 1
      out = out.gsub(/<!--.*?-->/m, "")
    end

    # 2. Replace <b> with <strong>.
    if out.match?(%r{</?b\b}i)
      @categories[:bold_to_strong] += 1
      out = out.gsub(%r{<b\b[^>]*>}i, "<strong>").gsub(%r{</b>}i, "</strong>")
    end

    # 3. Normalize <BR> / <br/> to <br>.
    if out.match?(%r{<(?:BR|br\s*/)>})
      @categories[:normalized_br] += 1
      out = out.gsub(%r{<br\s*/?>}i, "<br>")
    end

    # 4. Strip dead WordPress .has-* classes.
    if out.match?(/\bclass="[^"]*\bhas-[a-z0-9-]+/i)
      @categories[:stripped_wp_classes] += 1
      out = out.gsub(/\s*\bclass="([^"]*)"/) do
        kept = Regexp.last_match(1).split(/\s+/).reject { |c| c.start_with?("has-") }
        kept.empty? ? "" : %( class="#{kept.join(" ")}")
      end
    end

    # 5. Strip <u> tags / Lexxy underline class.
    if out.match?(%r{</?u\b}i) || out.include?("lexxy-content__underline")
      @categories[:stripped_underline] += 1
      out = ActionTextHtml.strip_underline(out)
    end

    # 6. Fix malformed paragraph markup: uppercase <P>, <strong><p>...</p></strong>,
    #    trailing `<p>` typos (`<p>...<p>`), and unclosed `<p>` lines.
    if out.match?(%r{</?P\b})
      @categories[:normalized_p_case] += 1
      out = out.gsub(/<P(\b[^>]*)>/, '<p\1>').gsub("</P>", "</p>")
    end

    if out.match?(%r{<strong>\s*<p>(.*?)</p>\s*</strong>}mi)
      @categories[:fixed_inverted_strong_p] += 1
      out = out.gsub(%r{<strong>\s*<p>(.*?)</p>\s*</strong>}mi, '<p><strong>\1</strong></p>')
    end

    if out.match?(/(?<=[^\s>}])[ \t]*<p>[ \t]*$/m)
      @categories[:fixed_unclosed_p] += 1
      out = out.gsub(/(?<=[^\s>}])[ \t]*<p>[ \t]*$/m, "</p>")
    end

    closed = close_unclosed_paragraphs(out)
    if closed != out
      @categories[:closed_unclosed_p] += 1
      out = closed
    end

    # 7. Drop inline text-align styles on decorative separator paragraphs only
    #    (leave real aligned paragraphs untouched).
    decorative_align_re = %r{<p\s+style="[^"]*text-align[^"]*"\s*>(\s*(?:[*~_=•·\-–—]\s*){2,})</p>}i
    if out.match?(decorative_align_re)
      @categories[:stripped_text_align] += 1
      @outliers << {
        kind: :text_align_style,
        tenant: tenant,
        model: kind,
        identifier: identifier,
        locale: locale
      }
      out = out.gsub(decorative_align_re, '<p>\1</p>')
    end

    # 8. Convert remote http(s) <img> tags into Active Storage Action Text
    #    attachments (gracefully falling back on network/validation errors).
    if out.match?(REMOTE_IMG_RE)
      out = convert_remote_images(out, kind: kind, tenant: tenant, identifier: identifier, locale: locale)
    end

    # 9. Newsletter template normalizations.
    if kind == :newsletter_template
      if out.match?(/\{%-?\s*tablerow\b/i)
        @outliers << {
          kind: :unsupported_tablerow,
          tenant: tenant,
          model: kind,
          identifier: identifier,
          locale: locale
        }
        rewritten = rewrite_capture_tablerow(out)
        if rewritten != out
          @categories[:rewrote_tablerow] += 1
          out = rewritten
        end
      end

      if out.match?(%r{<span\s+class=["']bold["'][^>]*>}i)
        @categories[:span_bold_to_strong] += 1
        out = out.gsub(%r{<span\s+class=["']bold["'][^>]*>(.*?)</span>}mi, '<strong>\1</strong>')
      end

      if out.match?(%r{<span\b}i)
        @categories[:span_to_p_or_unwrap] += 1
        out = rewrite_newsletter_spans(out)
      end

      if out.match?(/\{%\s*assign\s+activities\s*=\s*future_activities\s*\|\s*slice:\s*0\s*,\s*7\s*%\}/)
        @categories[:simplified_for_limit] += 1
        out = out.gsub(
          /\{%\s*assign\s+activities\s*=\s*future_activities\s*\|\s*slice:\s*0\s*,\s*7\s*%\}\s*\{%\s*for\s+activity\s+in\s+activities\s*%\}/m,
          "{% for activity in future_activities limit: 7 %}"
        )
      end
    end

    # 10. Flag quoted button literals using unsupported schemes (e.g. tel:, relative paths).
    out.scan(/\{%-?\s*button\s+(["'])([^"']+)\1\s*-?%\}/i) do |_, url|
      next if url.strip.match?(%r{\A(?:https?://|mailto:)}i) && !url.strip.match?(/["'<>\s]/)

      @outliers << {
        kind: :unsupported_button_url,
        tenant: tenant,
        model: kind,
        identifier: identifier,
        locale: locale,
        detail: url.strip
      }
    end

    # 11. Convert legacy {% highlight_list %} blocks into {% highlight %} blocks.
    if out.match?(/\{%-?\s*highlight_list\s*-?%\}/)
      @categories[:highlight_list_to_highlight] += 1
      out = rewrite_highlight_list_blocks(out)
    end

    # 12. Canonicalize through ActionText + LexxyCodec so malformed HTML
    #     auto-repaired by ActionText (e.g. unclosed inline <p>, empty <p></p>,
    #     or canonicalized <action-text-attachment> attributes) settles in a
    #     single pass and re-runs are 100% idempotent.
    out = Liquid::LexxyCodec.from_editor_html(Liquid::LexxyCodec.to_editor_html(out))
    out = ActionText::Content.new(out).to_html
    Liquid::LexxyCodec.from_editor_html(Liquid::LexxyCodec.to_editor_html(out))
  end

  def result
    Result.new(
      changed_records: @changed_records,
      changed_locales: @changed_locales,
      categories: @categories.dup,
      outliers: @outliers.dup,
      errors: @errors.dup
    )
  end

  def split_newsletter_blocks(contents)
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

  def convert_mail_templates
    tenant = Tenant.current

    if MailTemplate.connection.column_exists?(:mail_templates, :contents)
      rows = MailTemplate.connection.select_all("SELECT id, title, contents FROM mail_templates")
      rows.each do |row|
        record_id = row["id"]
        identifier = row["title"]
        raw_contents = parse_json_contents(row["contents"])
        converted_locales = {}
        raw_contents.each do |locale, html|
          next unless locale.in?(Organization.languages)
          next if html.blank?

          converted_locales[locale] = convert_locale_html(
            html,
            kind: :mail_template,
            tenant: tenant,
            identifier: identifier,
            locale: locale
          )
          @changed_locales += 1
        end

        next if converted_locales.empty?

        unless @dry_run
          MailTemplate.transaction do
            converted_locales.each do |locale, converted|
              rich_text = ActionText::RichText.find_or_initialize_by(
                record_type: "MailTemplate",
                record_id: record_id,
                name: "content_#{locale}"
              )
              rich_text.body = converted
              rich_text.save!
            end
          end
        end

        @changed_records += 1
      end
    else
      titles_by_id = MailTemplate.pluck(:id, :title).to_h
      changed_record_ids = Set.new

      ActionText::RichText.where(record_type: "MailTemplate").find_each do |rich_text|
        locale = rich_text.name.delete_prefix("content_")
        next unless locale.in?(Organization.languages)

        html = rich_text.body&.to_html.to_s
        next if html.blank?

        identifier = titles_by_id[rich_text.record_id] || rich_text.record_id
        converted = convert_locale_html(
          html,
          kind: :mail_template,
          tenant: tenant,
          identifier: identifier,
          locale: locale
        )

        next if ActionText::Content.new(converted).to_html == rich_text.body.to_html

        rich_text.update!(body: converted) unless @dry_run
        changed_record_ids << rich_text.record_id
        @changed_locales += 1
      end

      @changed_records += changed_record_ids.size
    end
  end

  def convert_newsletter_templates
    tenant = Tenant.current

    if Newsletter::Template.connection.column_exists?(:newsletter_templates, :contents)
      rows = Newsletter::Template.connection.select_all("SELECT id, contents FROM newsletter_templates")
      rows.each do |row|
        record_id = row["id"]
        raw_contents = parse_json_contents(row["contents"])
        converted_by_locale = {}

        raw_contents.each do |locale, html|
          next unless locale.in?(Organization.languages)
          next if html.blank?

          converted_by_locale[locale] = convert_locale_html(
            html,
            kind: :newsletter_template,
            tenant: tenant,
            identifier: record_id,
            locale: locale
          )
          @changed_locales += 1
        end

        next if converted_by_locale.empty?

        specs, fallback_used = split_newsletter_blocks(converted_by_locale)
        if fallback_used
          @outliers << {
            kind: :newsletter_template_static_fallback,
            tenant: tenant,
            model: :newsletter_template,
            identifier: record_id,
            locale: converted_by_locale.keys.join(",")
          }
        end

        unless @dry_run
          Newsletter::Template.transaction do
            existing = Newsletter::Template::Block
              .where(newsletter_template_id: record_id)
              .ordered
              .to_a
            expected_sig = specs.map { |s| [ s[:role], s[:position], s[:block_id] ] }
            existing_sig = existing.map { |b| [ b.role, b.position, b.block_id ] }

            unless existing_sig == expected_sig
              if existing.any?
                ActionText::RichText.where(
                  record_type: "Newsletter::Template::Block",
                  record_id: existing.map(&:id)
                ).delete_all
                Newsletter::Template::Block.where(newsletter_template_id: record_id).delete_all
              end

              specs.each do |spec|
                block = Newsletter::Template::Block.create!(
                  newsletter_template_id: record_id,
                  role: spec[:role],
                  position: spec[:position],
                  block_id: spec[:block_id],
                  titles: spec[:titles],
                  public_content: spec[:public_content]
                )
                spec[:contents].each do |locale, body_html|
                  next if body_html.blank?

                  rich_text = ActionText::RichText.find_or_initialize_by(
                    record_type: "Newsletter::Template::Block",
                    record_id: block.id,
                    name: "content_#{locale}"
                  )
                  rich_text.body = body_html
                  rich_text.save!
                end
              end
            end
          end
        end

        @changed_records += 1
      end
    else
      block_template_ids = Newsletter::Template::Block.pluck(:id, :newsletter_template_id).to_h
      changed_template_ids = Set.new

      ActionText::RichText.where(record_type: "Newsletter::Template::Block").find_each do |rich_text|
        locale = rich_text.name.delete_prefix("content_")
        next unless locale.in?(Organization.languages)

        html = rich_text.body&.to_html.to_s
        next if html.blank?

        template_id = block_template_ids[rich_text.record_id] || rich_text.record_id
        converted = convert_locale_html(
          html,
          kind: :newsletter_template,
          tenant: tenant,
          identifier: template_id,
          locale: locale
        )

        next if ActionText::Content.new(converted).to_html == rich_text.body.to_html

        rich_text.update!(body: converted) unless @dry_run
        changed_template_ids << template_id
        @changed_locales += 1
      end

      @changed_records += changed_template_ids.size
    end
  end

  def parse_structured_newsletter_locales(contents, locales)
    per_locale = {}
    locales.each do |locale|
      parsed = parse_newsletter_locale(contents[locale])
      return nil unless parsed

      per_locale[locale] = parsed
    end

    signatures = locales.map { |l| per_locale[l][:middle].map { |c| [ c[:kind], c[:block_id], c[:public_content] ] } }.uniq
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

  def convert_locale_html(html, kind:, tenant:, identifier:, locale:)
    converted = convert_html(
      html,
      kind: kind,
      tenant: tenant,
      identifier: identifier,
      locale: locale
    )

    # Verify strict Liquid validity before accepting conversion.
    Liquid::Template.parse(converted)
    converted
  rescue Liquid::SyntaxError => e
    @errors << {
      tenant: tenant,
      model: kind,
      identifier: identifier,
      locale: locale,
      message: e.message
    }
    # Still convert {% highlight_list %} even if the full codec round-trip failed.
    if html.match?(/\{%-?\s*highlight_list\s*-?%\}/)
      fallback = rewrite_highlight_list_blocks(html)
      begin
        Liquid::Template.parse(fallback)
        fallback
      rescue Liquid::SyntaxError
        html
      end
    else
      html
    end
  end

  def parse_json_contents(raw)
    return {} if raw.blank?
    return raw if raw.is_a?(Hash)

    JSON.parse(raw)
  rescue JSON::ParserError
    {}
  end

  def convert_remote_images(html, kind:, tenant:, identifier:, locale:)
    html.gsub(REMOTE_IMG_RE) do |img_tag|
      img = Nokogiri::HTML5.fragment(img_tag).at_css("img")
      url = img&.[]("src").to_s.strip
      next img_tag if url.blank?

      if @dry_run
        @categories[:converted_remote_img] += 1
        @outliers << {
          kind: :remote_image,
          tenant: tenant,
          model: kind,
          identifier: identifier,
          locale: locale,
          detail: url
        }
        next img_tag
      end

      begin
        blob = @remote_image_blobs[[ tenant, url ]] ||= download_and_upload_image(url)
        @categories[:converted_remote_img] += 1
        @outliers << {
          kind: :converted_remote_image,
          tenant: tenant,
          model: kind,
          identifier: identifier,
          locale: locale,
          detail: url
        }
        build_action_text_attachment(blob, img)
      rescue StandardError => e
        @categories[:failed_remote_img] += 1
        @outliers << {
          kind: :remote_image_failed,
          tenant: tenant,
          model: kind,
          identifier: identifier,
          locale: locale,
          detail: "#{url} (#{e.message})"
        }
        Rails.logger.warn(
          "[Liquid::TemplateConverter] Failed to download remote image #{url} " \
          "for #{tenant} #{kind}##{identifier} (#{locale}): #{e.message}"
        )
        img_tag
      end
    end
  end

  def download_and_upload_image(url)
    bytes, content_type, final_uri = fetch_remote_image(url)
    filename = filename_for_remote_image(final_uri, content_type)
    ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new(bytes),
      filename: filename,
      content_type: content_type
    )
  end

  def fetch_remote_image(url, redirects_left: MAX_REMOTE_IMAGE_REDIRECTS)
    uri = URI.parse(url)
    unless uri.is_a?(URI::HTTP) || uri.is_a?(URI::HTTPS)
      raise "unsupported URL scheme #{uri.scheme.inspect}"
    end

    validate_remote_image_uri!(uri)

    response_bytes = +"".b
    content_type = nil

    Net::HTTP.start(
      uri.host,
      uri.port,
      use_ssl: uri.scheme == "https",
      open_timeout: REMOTE_IMAGE_OPEN_TIMEOUT,
      read_timeout: REMOTE_IMAGE_READ_TIMEOUT
    ) do |http|
      request = Net::HTTP::Get.new(uri)
      http.request(request) do |response|
        if response.is_a?(Net::HTTPRedirection)
          raise "too many redirects" if redirects_left <= 0

          location = response["location"].to_s.strip
          raise "redirect missing location" if location.blank?

          next_uri = URI.join(uri, location).to_s
          return fetch_remote_image(next_uri, redirects_left: redirects_left - 1)
        end

        unless response.is_a?(Net::HTTPSuccess)
          raise "HTTP #{response.code}"
        end

        raw_type = response["content-type"].to_s.downcase.split(";").first.to_s.strip
        content_type = IMAGE_TYPE_ALIASES.fetch(raw_type, raw_type)
        unless ALLOWED_IMAGE_TYPES.include?(content_type)
          raise "unsupported content-type #{raw_type.inspect}"
        end

        if (declared_length = response["content-length"]&.to_i) && declared_length > MAX_REMOTE_IMAGE_BYTES
          raise "image exceeds #{MAX_REMOTE_IMAGE_BYTES} bytes"
        end

        response.read_body do |chunk|
          response_bytes << chunk
          if response_bytes.bytesize > MAX_REMOTE_IMAGE_BYTES
            raise "image exceeds #{MAX_REMOTE_IMAGE_BYTES} bytes"
          end
        end
      end
    end

    raise "empty response body" if response_bytes.empty?

    [ response_bytes, content_type, uri ]
  end

  def validate_remote_image_uri!(uri)
    host = uri.hostname.to_s.strip
    raise "missing host" if host.blank?
    raise "blocked host #{host.inspect}" if host.match?(BLOCKED_HOST_RE)

    addresses = begin
      [ IPAddr.new(host) ]
    rescue IPAddr::InvalidAddressError
      Resolv.getaddresses(host).filter_map do |addr|
        IPAddr.new(addr)
      rescue IPAddr::InvalidAddressError
        nil
      end
    end

    addresses.each do |ip|
      normalized = ip.ipv4_mapped? ? ip.native : ip
      if BLOCKED_IP_RANGES.any? { |range| range.include?(normalized) }
        raise "blocked IP address #{normalized}"
      end
    end
  end

  def filename_for_remote_image(uri, content_type)
    ext = IMAGE_EXTENSIONS.fetch(content_type, ".png")
    raw_name = CGI.unescape(File.basename(uri.path.to_s)).strip
    raw_name = "image#{ext}" if raw_name.blank? || raw_name == "/"
    ALLOWED_IMAGE_EXTENSIONS.include?(File.extname(raw_name).downcase) ? raw_name : "#{raw_name}#{ext}"
  end

  def build_action_text_attachment(blob, img)
    node = ActionText::Attachment.from_attachable(blob).node.dup
    node["url"] = Rails.application.routes.url_helpers.rails_service_blob_path(blob.signed_id, blob.filename)
    if (alt = img["alt"].to_s.strip.presence)
      node["alt"] = alt
    end
    if (width = extract_img_dimension(img, "width"))
      node["width"] = width
    end
    if (height = extract_img_dimension(img, "height"))
      node["height"] = height
    end
    node.to_html
  end

  def extract_img_dimension(img, attr)
    raw = img[attr].to_s.strip.delete_suffix("px")
    return raw if raw.match?(/\A\d+\z/)

    style_match = img["style"].to_s.match(/(?:^|;)\s*#{attr}\s*:\s*(\d+)px/i)
    style_match&.[](1)
  end

  # Promotes standalone <span>...</span> lines to <p>...</p> only outside open
  # <p> or <li> elements; unwraps spans everywhere else.
  def rewrite_newsletter_spans(html)
    open_p = 0
    open_li = 0
    out = html.lines.map do |line|
      rewritten =
        if open_p == 0 && open_li == 0 && line.match?(%r{\A([ \t]*)<span\b[^>]*>(.*?)</span>[ \t]*(\r?\n)?\z}i)
          line.sub(%r{\A([ \t]*)<span\b[^>]*>(.*?)</span>[ \t]*(\r?\n)?\z}i, '\1<p>\2</p>\3')
        else
          line
        end

      rewritten.scan(%r{<(/?)(p|li)\b[^>]*>}i) do |closing, tag|
        delta = closing.empty? ? 1 : -1
        if tag.downcase == "p"
          open_p = [ open_p + delta, 0 ].max
        else
          open_li = [ open_li + delta, 0 ].max
        end
      end

      rewritten.gsub(%r{</?span\b[^>]*>}i, "")
    end
    out.join
  end

  # Closes `<p>` tags that were left unclosed at the end of a paragraph block
  # before a blank line, another block element, a Liquid block tag, or EOF.
  def close_unclosed_paragraphs(html)
    lines = html.lines
    in_p = false
    out = []

    lines.each_with_index do |line, idx|
      if in_p && line.strip == "<p>"
        prev = out.rindex { |l| !l.strip.empty? }
        out[prev] = "#{out[prev].rstrip}</p>\n" if prev
        in_p = false
        next
      end

      if in_p && starts_new_block?(line) && !closing_p_ahead?(lines, idx)
        prev = out.rindex { |l| !l.strip.empty? }
        out[prev] = "#{out[prev].rstrip}</p>\n" if prev
        in_p = false
      end

      line.scan(%r{<(/?)p(?:\s[^>]*)?>}i) { |closing,| in_p = closing.empty? }

      if in_p && paragraph_terminated_after?(lines, idx)
        out << "#{line.rstrip}</p>\n"
        in_p = false
      else
        out << line
      end
    end

    out.join
  end

  def starts_new_block?(line)
    line.lstrip.match?(
      /\A(?:<(?:p|ul|ol|hr|h[1-6]|table|blockquote)\b|\{%-?\s*(?:button|highlight|lowlight|highlight_list|content|if|elsif|else|endif|unless|endunless|case|when|endcase|for|endfor)\b)/i
    )
  end

  def closing_p_ahead?(lines, idx)
    # Only look ahead past Liquid control tags (e.g. `<p>\n  {% if ... %}text{% endif %}\n</p>`),
    # not across HTML block elements like `<p>` or `<ul>`.
    return false unless lines[idx].lstrip.start_with?("{%")

    lines[idx..].each do |ahead|
      next if ahead.strip.empty?
      return true if ahead.match?(%r{</p>}i) && !ahead.lstrip.match?(/\A<p\b/i)
      return false if ahead.lstrip.match?(/\A<(?:p|ul|ol|hr|h[1-6]|table|blockquote)\b/i)
    end
    false
  end

  def paragraph_terminated_after?(lines, idx)
    next_line = lines[idx + 1]
    return true if next_line.nil?
    return false unless next_line.strip.empty?

    # Scan forward until we hit a closing </p> (valid multiline paragraph)
    # or a new block / EOF (unclosed paragraph).
    lines[(idx + 2)..].each do |ahead|
      next if ahead.strip.empty?
      return false if ahead.match?(%r{</p>}i) && !ahead.lstrip.match?(/\A<p\b/i)
      return true if starts_new_block?(ahead)
    end
    true
  end

  # Rewrites `{% capture raw_data %}...{% endcapture %} ... {% tablerow %}` blocks
  # into standard static HTML tables compatible with Lexxy's TableNode, leaving
  # any unrelated {% assign %}, {% capture %}, or <table> untouched. If a
  # tablerow is not fed by a capture, leaves it untouched.
  def rewrite_capture_tablerow(html)
    result = html
    loop do
      rewritten = rewrite_one_capture_tablerow(result)
      break if rewritten == result

      result = rewritten
    end
    result
  end

  def rewrite_one_capture_tablerow(html)
    tablerow_re = /\{%-?\s*tablerow\s+\w+\s+in\s+(\w+)[^%]*%\}.*?\{%-?\s*endtablerow\s*-?%\}/m
    tablerow_match = html.match(tablerow_re)
    return html unless tablerow_match

    rows_var = tablerow_match[1]
    assign_re = /\{%-?\s*assign\s+#{Regexp.escape(rows_var)}\s*=\s*(\w+)[^%]*%\}/m
    assign_match = html.match(assign_re)
    capture_var = assign_match&.[](1)

    capture_target = capture_var || rows_var
    capture_re = /\{%-?\s*capture\s+#{Regexp.escape(capture_target)}\s*-?%\}(.*?)\{%-?\s*endcapture\s*-?%\}/m
    capture_match = html.match(capture_re)
    rows = if capture_match
      capture_match[1].lines.map(&:strip).reject(&:empty?).map { |line| line.split(";").map(&:strip) }
    else
      []
    end
    return html if rows.empty?

    header = rows.first
    body_rows = rows.drop(1)
    thead = "<thead><tr>#{header.map { |c| "<th>#{CGI.escapeHTML(c)}</th>" }.join}</tr></thead>"
    tbody = "<tbody>#{body_rows.map { |r| "<tr>#{r.map { |c| "<td>#{CGI.escapeHTML(c)}</td>" }.join}</tr>" }.join}</tbody>"
    table_html = "<table>#{thead}#{tbody}</table>"

    cleaned = html.dup
    cleaned = cleaned.sub(capture_re, "")
    cleaned = cleaned.sub(assign_re, "") if assign_match

    enclosing_table_re = %r{<table\b[^>]*>(?:(?!</?table\b).)*?#{tablerow_re.source}(?:(?!</?table\b).)*?</table>}mi
    adjacent_table_re = %r{#{tablerow_re.source}[ \t\r\n]*<table\b[^>]*>.*?</table>}mi

    if cleaned.match?(enclosing_table_re)
      cleaned.sub(enclosing_table_re, table_html)
    elsif cleaned.match?(adjacent_table_re)
      cleaned.sub(adjacent_table_re, table_html)
    else
      cleaned.sub(tablerow_re, table_html)
    end
  end

  def rewrite_highlight_list_blocks(html)
    numbered_prefix_re = /\A(?:\d+\.|\{\{\s*forloop\.index\s*\}\}\.)\s+/
    inline_cond_re = /\A(\{%-?\s*(?:if|unless)\b[^%]*%\})(.*?)(\{%-?\s*end(?:if|unless)\s*-?%\})\z/

    html.gsub(/\{%-?\s*highlight_list\s*-?%\}(.*?)\{%-?\s*endhighlight_list\s*-?%\}/m) do
      raw_body = Regexp.last_match(1)
      lines = raw_body.lines.filter_map { |line|
        cleaned = line.gsub(%r{</?div>}i, "").strip
        cleaned unless cleaned.empty?
      }

      if lines.empty?
        "{% highlight %}\n{% endhighlight %}"
      elsif lines.size == 1 && !lines.first.match?(Liquid::HtmlNormalizer::CONTROL_TAG_RE)
        "{% highlight %}\n  <p>#{lines.first}</p>\n{% endhighlight %}"
      else
        content_lines = lines.reject { |l| l.match?(/\A#{Liquid::HtmlNormalizer::CONTROL_TAG_RE.source}\z/o) }
        ordered = content_lines.any? && content_lines.all? { |l| l.match?(numbered_prefix_re) }
        list_tag = ordered ? "ol" : "ul"
        items = lines.map { |line|
          if line.match?(/\A#{Liquid::HtmlNormalizer::CONTROL_TAG_RE.source}\z/o)
            "    #{line}"
          elsif !ordered && (cond = line.match(inline_cond_re))
            "    #{cond[1]}<li>#{cond[2].strip}</li>#{cond[3]}"
          else
            body_line = ordered ? line.sub(numbered_prefix_re, "") : line
            "    <li>#{body_line}</li>"
          end
        }.join("\n")
        "{% highlight %}\n  <#{list_tag}>\n#{items}\n  </#{list_tag}>\n{% endhighlight %}"
      end
    end
  end

  def report
    mode = @dry_run ? "DRY RUN" : "APPLIED"
    @io.puts "[Liquid::TemplateConverter #{mode}] changed_records=#{@changed_records} changed_locales=#{@changed_locales} errors=#{@errors.size}"
    @categories.sort.each do |cat, count|
      @io.puts "  category #{cat}: #{count}"
    end
    if @outliers.any?
      @io.puts "  outliers (#{@outliers.size}):"
      @outliers.each do |o|
        suffix = o[:detail] ? " (#{o[:detail]})" : ""
        @io.puts "    - #{o[:kind]}: #{o[:tenant]} #{o[:model]}##{o[:identifier]} (#{o[:locale]})#{suffix}"
      end
    end
    if @errors.any?
      @io.puts "  errors (#{@errors.size}):"
      @errors.each do |e|
        @io.puts "    - #{e[:tenant]} #{e[:model]}##{e[:identifier]} (#{e[:locale]}): #{e[:message]}"
      end
    end
  end
end
