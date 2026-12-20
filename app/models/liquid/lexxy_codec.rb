# frozen_string_literal: true

require "cgi"

# Converts between stored canonical Liquid HTML and Lexxy editor HTML
# containing custom block elements (<liquid-button>, <liquid-highlight>,
# <liquid-lowlight>).
module Liquid::LexxyCodec
  CUSTOM_BLOCKS = %w[button highlight lowlight].freeze
  BLOCK_START_RE = /\A<(?:p|div|ul|ol|h[1-6]|blockquote|table|hr|action-text-attachment|liquid-[a-z-]+)\b/i

  module_function

  def to_editor_html(liquid_html)
    return "" if liquid_html.blank?

    raw = liquid_html.respond_to?(:to_editor_html) ? liquid_html.to_editor_html : liquid_html
    source = raw.to_s.gsub("\r\n", "\n").gsub("\r", "\n")
    source = ActionTextHtml.ensure_attachment_urls(source)
    transformed = transform_liquid_blocks(source)
    wrap_standalone_control_tags(transformed)
  end

  def from_editor_html(editor_html)
    return "" if editor_html.blank?

    source = editor_html.to_s.gsub("\r\n", "\n").gsub("\r", "\n")
    result = convert_editor_blocks(source)
    result = Liquid::HtmlNormalizer.normalize(result)
    result
      .gsub(/[ \t]+\n/, "\n")
      .gsub(/\n{3,}/, "\n\n")
      .strip
  end

  # --- to_editor_html helpers ---

  def transform_liquid_blocks(source)
    tag_re = /\{%-?\s*(#{CUSTOM_BLOCKS.join("|")})(?:\s+(.*?))?\s*-?%\}/m
    result = +""
    pos = 0

    while (match = tag_re.match(source, pos))
      block_name = match[1]
      markup = match[2].to_s.strip
      body_start = match.end(0)
      end_match = find_matching_block_end(source, block_name, body_start)

      unless end_match
        # Unclosed block (e.g. admin syntax error): leave verbatim so they can fix it.
        result << source[pos...body_start]
        pos = body_start
        next
      end

      result << source[pos...match.begin(0)]
      raw_body = source[body_start...end_match.begin(0)]
      result << render_editor_block(block_name, markup, raw_body)
      pos = end_match.end(0)
    end

    result << source[pos..]
    result
  end

  def find_matching_block_end(source, block_name, start_pos)
    token_re = /\{%-?\s*(#{Regexp.escape(block_name)}\b|end#{Regexp.escape(block_name)}\b)(?:[^%]|%(?!\}))*?%\}/m
    depth = 1
    pos = start_pos

    while (match = token_re.match(source, pos))
      if match[1].start_with?("end")
        depth -= 1
        return match if depth == 0
      else
        depth += 1
      end
      pos = match.end(0)
    end
    nil
  end

  def render_editor_block(block_name, markup, raw_body)
    case block_name
    when "button"
      label = raw_body.gsub(/(\s|&nbsp;|<br\s*\/?>)+/i, " ").strip
      url_attr = CGI.escapeHTML(CGI.unescapeHTML(markup))
      %(<liquid-button data-url="#{url_attr}">#{label}</liquid-button>)
    when "highlight"
      inner = prepare_container_body(raw_body)
      "<liquid-highlight>#{inner}</liquid-highlight>"
    when "lowlight"
      inner = prepare_container_body(raw_body)
      "<liquid-lowlight>#{inner}</liquid-lowlight>"
    end
  end

  def prepare_container_body(raw_body)
    transformed = transform_liquid_blocks(dedent(raw_body))
    trimmed = transformed.strip
    return "" if trimmed.empty?

    wrapped = wrap_standalone_control_tags(trimmed)
    # If the container holds bare inline text (e.g. `<strong>...</strong>` in
    # member_validated / invoice_created highlights), wrap non-block runs in <p>.
    wrap_bare_inline_content(wrapped)
  end

  def wrap_bare_inline_content(html)
    stripped = html.strip
    return "" if stripped.empty?
    return html if stripped.match?(BLOCK_START_RE)

    # Split into blank-line-separated paragraphs if plain text (e.g. bare content blocks),
    # or wrap single inline run in <p>.
    if stripped.include?("\n\n") && !stripped.match?(/<(?:ul|ol|table|blockquote|div|p|h[1-6])\b/i)
      stripped.split(/\n{2,}/).map { |para| "<p>#{para.strip}</p>" }.join("\n")
    else
      "<p>#{stripped}</p>"
    end
  end

  def parse_content_markup(markup)
    attrs = markup.scan(Liquid::TagAttributes).to_h { |key, value|
      cleaned = value ? value.gsub(/\A['":]|['"]\z/, "").strip : nil
      [ key.to_sym, cleaned ]
    }
    {
      id: attrs[:id].presence,
      title: attrs[:title].presence,
      public: attrs[:public].to_s.downcase == "true"
    }
  end

  # Wraps standalone Liquid control tags that sit outside <p>/<li>/<h1-6>/<td>/<th>
  # so consecutive lines like `{% case %}\n{% when %}` stay separate editable lines
  # in Lexxy instead of collapsing into a single paragraph.
  def wrap_standalone_control_tags(html)
    token_re = %r{
      (<(?:p|li|h[1-6]|td|th|ul|ol|liquid-button)\b[^>]*>
      |</(?:p|li|h[1-6]|td|th|ul|ol|liquid-button)>
      |#{Liquid::HtmlNormalizer::CONTROL_TAG_RE.source})
    }mix

    inline_depth = 0
    list_stack = []
    result = +""
    pos = 0

    while (match = token_re.match(html, pos))
      token = match[0]
      result << html[pos...match.begin(0)]

      if token.start_with?("{%")
        if inline_depth == 0
          wrapper = list_stack.last ? "li" : "p"
          result << "<#{wrapper}>#{token}</#{wrapper}>"
        else
          result << token
        end
      else
        tag_match = token.match(%r{\A<(/?)([a-z0-9-]+)}i)
        closing = tag_match[1] == "/"
        tag = tag_match[2].downcase

        if tag == "ul" || tag == "ol"
          closing ? list_stack.pop : list_stack.push(tag)
        else
          inline_depth += closing ? -1 : 1
          inline_depth = 0 if inline_depth < 0
        end
        result << token
      end

      pos = match.end(0)
    end

    result << html[pos..]
    result
  end

  # --- from_editor_html helpers ---

  def convert_editor_blocks(html)
    # Process innermost custom elements first so nested blocks (if any) serialize cleanly.
    result = html.dup
    tag_names = %w[liquid-button liquid-highlight liquid-lowlight]
    element_re = %r{<(#{tag_names.join("|")})\b([^>]*)>((?:(?!</?(?:#{tag_names.join("|")})\b).)*?)</\1>}mi

    loop do
      changed = false
      result = result.gsub(element_re) do
        changed = true
        tag = Regexp.last_match(1).downcase
        attrs_str = Regexp.last_match(2)
        inner = Regexp.last_match(3)
        serialize_liquid_block(tag, attrs_str, inner)
      end
      break unless changed
    end

    result
  end

  def serialize_liquid_block(tag, attrs_str, inner)
    attrs = parse_html_attributes(attrs_str)

    case tag
    when "liquid-button"
      url = CGI.unescapeHTML(attrs["data-url"].to_s).strip
      label = inner
        .gsub(%r{</?p(?:\s[^>]*)?>}i, " ")
        .gsub(/(\s|&nbsp;|\u00a0|<br\s*\/?>)+/i, " ")
        .strip
      label = Liquid::HtmlNormalizer.unescape_liquid_delimiters(label)
      "\n{% button #{url} %}\n  #{label}\n{% endbutton %}\n"
    when "liquid-highlight"
      body = dedent(Liquid::HtmlNormalizer.normalize(inner))
      body = unwrap_single_plain_paragraph(body)
      "\n{% highlight %}\n#{indent_block(body)}\n{% endhighlight %}\n"
    when "liquid-lowlight"
      body = dedent(Liquid::HtmlNormalizer.normalize(inner))
      "\n{% lowlight %}\n#{indent_block(body)}\n{% endlowlight %}\n"
    end
  end

  def unwrap_single_plain_paragraph(body)
    match = body.match(%r{\A<p>(.*?)</p>\z}mi)
    return body unless match
    return body if match[1].match?(%r{</?p\b}i)

    match[1].strip
  end

  def dedent(str)
    lines = str.lines.map(&:rstrip)
    lines.shift while lines.first&.empty?
    lines.pop while lines.last&.empty?
    min_indent = lines.reject(&:empty?).map { |l| l[/\A */].length }.min || 0
    lines.map { |l| l.empty? ? "" : l[min_indent..] }.join("\n")
  end

  def indent_block(body)
    return "" if body.empty?

    body.lines.map { |line|
      line.strip.empty? ? "" : "  #{line.rstrip}"
    }.join("\n")
  end

  def parse_html_attributes(attrs_str)
    attrs_str.to_s.scan(/([a-zA-Z0-9_-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/).to_h { |k, v1, v2|
      [ k.downcase, v1 || v2 || "" ]
    }
  end
end
