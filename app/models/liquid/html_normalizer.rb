# frozen_string_literal: true

# Normalizes HTML emitted by Lexxy / Action Text so embedded Liquid stays valid
# and canonical without empty paragraph wrappers or escaped operators.
module Liquid::HtmlNormalizer
  CONTROL_TAGS = %w[
    if elsif else endif
    unless endunless
    case when endcase
    for endfor
    assign capture endcapture break continue cycle
  ].freeze

  BLOCK_HTML_VARIABLES = %w[
    bidding_round.information_text
  ].freeze

  CONTROL_TAG_RE = /\{%-?\s*(?:#{CONTROL_TAGS.join("|")})\b(?:[^%]|%(?!\}))*?%\}/m
  ONLY_SEPARATORS_RE = /\A(?:\s|&nbsp;|\u00a0|<br\s*\/?>)*\z/i
  BLOCK_HTML_VAR_RE = /\A\s*(\{\{-?\s*(?:#{BLOCK_HTML_VARIABLES.map { |v| Regexp.escape(v) }.join("|")})\s*-?\}\})\s*\z/
  LIQUID_TAG_RE = /\{%-?(?:[^%]|%(?!\}))*?%\}/m
  LIQUID_OUTPUT_RE = /\{\{-?(?:[^}]|\}(?!\}))*?\}\}/m
  STRING_LITERAL_RE = /"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'/

  module_function

  def normalize(html)
    return "" if html.nil?

    result = html.to_s.gsub("\r\n", "\n").gsub("\r", "\n")
    return result if result.empty?

    result = ActionTextHtml.strip_underline(result)
    result = unescape_liquid_delimiters(result)
    result = unencode_liquid_hrefs(result)
    result = normalize_lists(result)
    result = unwrap_standalone_paragraphs(result)
    result = strip_empty_paragraphs(result)
    result = result.gsub(%r{(?<=\S)[ \t]+(?=(?:</(?:strong|em|a|s)>)*</p>)}i, "")
    result.gsub(/\n{3,}/, "\n\n")
  end

  def standalone_control_tags(inner_html)
    tags = inner_html.scan(CONTROL_TAG_RE)
    return nil if tags.empty?

    rest = inner_html.gsub(CONTROL_TAG_RE, "")
    return nil unless rest.match?(ONLY_SEPARATORS_RE)

    tags
  end

  def unescape_liquid_delimiters(html)
    html
      .gsub(LIQUID_TAG_RE) { |tag| unescape_tag(tag) }
      .gsub(LIQUID_OUTPUT_RE) { |output| unescape_output(output) }
  end

  def unescape_tag(tag)
    tag
      .gsub("&gt;", ">")
      .gsub("&lt;", "<")
      .gsub("&quot;", '"')
      .gsub(/&#39;|&apos;|&#x27;/i, "'")
      .gsub(/&nbsp;|\u00a0/, " ")
      .gsub("&amp;", "&")
  end

  def unescape_output(output)
    unescaped = output
      .gsub("&quot;", '"')
      .gsub(/&#39;|&apos;|&#x27;/i, "'")
      .gsub(/&nbsp;|\u00a0/, " ")

    # Unescape < / > only outside quoted string literals; keep &amp; untouched.
    parts = []
    pos = 0
    unescaped.scan(STRING_LITERAL_RE) do |literal|
      match = Regexp.last_match
      match_start = match.begin(0)
      match_end = match.end(0)
      parts << unescaped[pos...match_start].gsub("&gt;", ">").gsub("&lt;", "<")
      parts << literal
      pos = match_end
    end
    parts << unescaped[pos..].gsub("&gt;", ">").gsub("&lt;", "<")
    parts.join
  end

  def unencode_liquid_hrefs(html)
    html.gsub(/(\bhref\s*=\s*)(["'])(.*?)\2/mi) do
      prefix, quote, url = Regexp.last_match.captures
      decoded = decode_liquid_in_url(url)
      "#{prefix}#{quote}#{decoded}#{quote}"
    end
  end

  def decode_liquid_in_url(url)
    # Only decode percent-encoded Liquid braces/spaces inside {{ ... }} segments.
    normalized = url.gsub(/%7B%7B/i, "{{").gsub(/%7D%7D/i, "}}")
    return url unless normalized.include?("{{") && normalized.include?("}}")

    normalized.gsub(/\{\{.*?\}\}/m) do |expr|
      expr.gsub(/%20/i, " ").gsub(/%7B/i, "{").gsub(/%7D/i, "}")
    end
  end

  def unwrap_standalone_paragraphs(html)
    html.gsub(%r{<p(?:\s[^>]*)?>(.*?)</p>}mi) do |match|
      inner = Regexp.last_match(1)
      if (tags = standalone_control_tags(inner))
        tags.join("\n")
      elsif (var_match = inner.match(BLOCK_HTML_VAR_RE))
        var_match[1]
      else
        match
      end
    end
  end

  def strip_empty_paragraphs(html)
    html.gsub(%r{<p(?:\s[^>]*)?>[ \t\n\r]*</p>}i, "")
  end

  # Tracks nested <ul>/<ol> lists so we unwrap control-tag-only <li> items inside
  # both <ul> and <ol>. Strips Lexxy's redundant value="N" inside <ul>, and inside
  # <ol> whenever the list contains an unwrapped control-tag <li> (so {% for %}
  # items do not all render with the same hardcoded value), while preserving
  # explicit <ol><li value="N"> in plain ordered lists.
  def normalize_lists(html)
    token_re = %r{<(/?)(ul|ol|li)\b([^>]*)>}i
    result = +""
    list_stack = []
    pos = 0

    while (match = token_re.match(html, pos))
      match_start = match.begin(0)
      match_end = match.end(0)
      closing = match[1] == "/"
      tag = match[2].downcase
      attrs = match[3]

      current_list = list_stack.last
      if tag == "li" && !closing && current_list
        result << html[pos...match_start]
        close_idx = find_matching_li_close(html, match_end)
        if close_idx
          inner = html[match_end...close_idx]
          if (tags = standalone_control_tags(inner))
            result << tags.join("\n")
            pos = html.index(">", close_idx) + 1
            next
          end
        end

        strip_value = current_list[:tag] == :ul || current_list[:has_control_tag]
        cleaned_attrs = strip_value ? attrs.gsub(/\s+value=(?:"\d+"|'\d+')/i, "") : attrs
        result << "<li#{cleaned_attrs}>"
        pos = match_end
        next
      end

      result << html[pos...match_end]
      if tag == "ul" || tag == "ol"
        sym = tag.to_sym
        if closing
          list_stack.pop if list_stack.last&.dig(:tag) == sym
        else
          has_control = sym == :ol && list_contains_control_li?(html, match_end, sym)
          list_stack.push(tag: sym, has_control_tag: has_control)
        end
      end
      pos = match_end
    end

    result << html[pos..]
    result
  end

  def list_contains_control_li?(html, start_pos, list_tag)
    token_re = %r{<(/?)(ul|ol|li)\b[^>]*>}i
    depth = 1
    pos = start_pos

    while (match = token_re.match(html, pos))
      closing = match[1] == "/"
      tag = match[2].downcase
      if tag == "ul" || tag == "ol"
        if closing
          depth -= 1
          return false if depth == 0
        else
          depth += 1
        end
      elsif tag == "li" && !closing && depth == 1
        close_idx = find_matching_li_close(html, match.end(0))
        if close_idx && standalone_control_tags(html[match.end(0)...close_idx])
          return true
        end
      end
      pos = match.end(0)
    end
    false
  end

  def find_matching_li_close(html, start_pos)
    depth = 1
    pos = start_pos
    li_re = %r{<(/?)li\b[^>]*>}i

    while (match = li_re.match(html, pos))
      if match[1] == "/"
        depth -= 1
        return match.begin(0) if depth == 0
      else
        depth += 1
      end
      pos = match.end(0)
    end
    nil
  end
end
