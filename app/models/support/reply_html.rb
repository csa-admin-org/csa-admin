# frozen_string_literal: true

require "nokogiri"

module Support
  class ReplyHtml
    MARKER_ID = "csa-admin-reply-above"
    QUOTE_CSS = [
      "blockquote[type='cite']",
      "blockquote.gmail_quote",
      "div.gmail_quote",
      "div.gmail_quote_container",
      "div.gmail_attr",
      "div.moz-cite-prefix",
      "pre.moz-cite-prefix",
      "div.yahoo_quoted",
      "#divRplyFwdMsg",
      "div#appendonsend",
      "div.OutlookMessageHeader",
      "blockquote.protonmail_quote",
      "div.protonmail_quote"
    ].join(", ")

    def self.extract(html, keep_cited: false)
      return if html.blank?

      root = document_root(html)
      cut_at_marker!(root)
      if keep_cited
        Support::Signature.strip_fragment!(root)
      else
        # Inline cites stay. Only the trailing quoted thread is a previous message.
        drop_trailing_quotes!(root)
        Support::ReplyQuote.clean_fragment!(root)
        drop_trailing_quotes!(root, quotes: :thread)
      end
      Support::MailSignature.strip_fragment!(root)
      Support::MailReaction.collapse!(root)
      collapse_breaks!(root) unless keep_cited
      strip_styles!(root)
      cleaned = root.inner_html.to_s.strip
      cleaned.presence
    end

    def self.split_cited(html)
      return [ nil, nil ] if html.blank?

      root = document_root(html)
      cut_at_marker!(root)
      original = extract_cited!(root)
      drop_header_only_cites!(root)
      Support::Signature.strip_fragment!(root)
      Support::MailSignature.strip_fragment!(root)
      Support::MailReaction.collapse!(root)
      # A signature can sit between the reply and the quoted thread.
      if (after_signature = extract_cited!(root, quotes: :thread))
        original = join_fragments(original, after_signature)
      end
      collapse_breaks!(root)
      strip_styles!(root)
      return [ root.inner_html.to_s.strip.presence, nil ] if original.blank?

      trailing_images = unwrap_quoted!(original, trailing_images: true)
      Support::MailSignature.strip_fragment!(original)
      join_fragments(original, trailing_images) if trailing_images
      collapse_breaks!(original)
      strip_styles!(original)
      original_html = original.inner_html.to_s.strip.presence
      original_html = nil if original_html && blank_cited?(original)
      [ root.inner_html.to_s.strip.presence, original_html ]
    end

    def self.present(html)
      return if html.blank?

      root = Nokogiri::HTML::DocumentFragment.parse(html.to_s)
      root.css("blockquote.protonmail_quote, div.protonmail_quote").each(&:remove)
      Support::ReplyQuote.drop_separators!(root)
      Support::MailSignature.strip_fragment!(root)
      Support::MailReaction.collapse!(root)
      unwrap_quoted!(root)
      collapse_breaks!(root)
      strip_styles!(root)
      root.inner_html.to_s.strip.presence
    end

    def self.strip_styles(html)
      return html if html.blank?

      root = Nokogiri::HTML::DocumentFragment.parse(html.to_s)
      Support::MailSignature.strip_fragment!(root)
      Support::MailReaction.collapse!(root)
      unwrap_quoted!(root)
      collapse_breaks!(root)
      strip_styles!(root)
      root.to_html.html_safe
    end

    SKIP_STYLE = %w[pre code img figure action-text-attachment].freeze
    private_constant :SKIP_STYLE

    def self.strip_styles!(root)
      styled = root.css("[style]")
      styled = [ root, *styled ] if root.element? && root["style"].present?
      styled.each do |node|
        next if skip_style?(node)

        kept = kept_highlight(node["style"])
        if kept
          node["style"] = kept
        else
          node.remove_attribute("style")
        end
      end
    end
    private_class_method :strip_styles!

    # Mail clients stuff font and tracking styles onto replies. Keep only a
    # resolved highlight color. Drop url(), var(), and everything else.
    def self.kept_highlight(style)
      kept = style.to_s.split(";").filter_map { |declaration|
        name, value = declaration.split(":", 2)
        next unless name && value
        next unless name.strip.downcase.in?(%w[color background-color])
        next unless value.strip.match?(/\A(?:rgba?\(\s*\d{1,3}(?:\s*,\s*\d{1,3}){2}(?:\s*,\s*(?:0|1|0?\.\d+))?\s*\)|#[0-9a-f]{3,8})\z/i)

        "#{name.strip.downcase}: #{value.strip}"
      }
      kept.join("; ").presence
    end
    private_class_method :kept_highlight

    def self.skip_style?(node)
      SKIP_STYLE.include?(node.name) ||
        node.ancestors.any? { |ancestor| SKIP_STYLE.include?(ancestor.name) }
    end
    private_class_method :skip_style?

    def self.document_root(html)
      root = if html.to_s.match?(/<html[\s>]/i)
        parsed = Nokogiri::HTML(html)
        parsed.at("body") || parsed
      else
        Nokogiri::HTML::DocumentFragment.parse(html)
      end
      # Mail clients move head style, script, and meta into the body. Action
      # Text then strips the tags and leaves their text, so drop the elements
      # before that HTML is stored.
      drop_head_elements!(root)
      root
    end
    private_class_method :document_root

    def self.drop_head_elements!(root)
      root.css("style, script, meta").each(&:remove)
    end
    private_class_method :drop_head_elements!

    def self.cut_at_marker!(root)
      marker = root.at_css("##{MARKER_ID}")
      return unless marker

      node = marker
      loop do
        while (sibling = node.next_sibling)
          sibling.remove
        end
        parent = node.parent
        break unless parent && parent != root && !root.children.include?(parent)

        node = parent
      end
      marker.remove
    end
    private_class_method :cut_at_marker!

    def self.extract_cited!(root, quotes: :all)
      take_trailing_quote!(root, quotes:)
    end
    private_class_method :extract_cited!

    def self.drop_trailing_quotes!(root, quotes: :all)
      while take_trailing_quote!(root, quotes:)
      end
    end
    private_class_method :drop_trailing_quotes!

    def self.take_from!(node)
      return unless node

      fragment = Nokogiri::HTML::DocumentFragment.parse("")
      while node
        nxt = node.next_sibling
        fragment.add_child(node)
        node = nxt
      end
      fragment
    end
    private_class_method :take_from!

    def self.join_fragments(first, second)
      return second if first.blank?

      first.add_child(second.children)
      first
    end
    private_class_method :join_fragments

    def self.take_trailing_quote!(root, quotes: :all)
      children = split_children(root)
      if (index = quote_run_index(children, quotes:))
        return take_from!(children[index])
      end

      # Outlook puts the quoted body after #divRplyFwdMsg, not inside it.
      header = children.rindex { |node| outlook_header?(node) }
      return take_from!(children[header]) if header&.positive?

      tail = trailing_non_image_index(children)
      last = tail && children[tail]
      return unless last && wrapper?(last)

      fragment = take_trailing_quote!(last, quotes:)
      return unless fragment

      trailing = children[(tail + 1)..]
      fragment = join_fragments(fragment, take_from!(trailing.first)) if trailing.any?
      fragment
    end
    private_class_method :take_trailing_quote!

    def self.outlook_header?(node)
      node.element? && node["id"].to_s.casecmp?("divRplyFwdMsg")
    end
    private_class_method :outlook_header?

    def self.quote_run_index(children, quotes: :all)
      tail = trailing_non_image_index(children)
      return unless tail

      split = children[0..tail].rindex { |node| !quote_region?(node, quotes:) }
      start = split ? split + 1 : 0
      start if start <= tail && children[start..tail].any? { |node| quoteish?(node, quotes:) }
    end
    private_class_method :quote_run_index

    def self.trailing_non_image_index(children)
      children.rindex { |node| !blank_node?(node) && !image_only_node?(node) }
    end
    private_class_method :trailing_non_image_index

    def self.image_only_node?(node)
      return false unless node.element?
      return true if node.name == "img"
      return false unless wrapper?(node)

      children = split_children(node)
      children.any? &&
        children.all? { |child| blank_node?(child) || image_only_node?(child) } &&
        children.any? { |child| image_only_node?(child) }
    end
    private_class_method :image_only_node?

    def self.quote_region?(node, quotes: :all)
      blank_node?(node) || quoteish?(node, quotes:) || (node.text? && cite_header?(node))
    end
    private_class_method :quote_region?

    def self.quoteish?(node, quotes: :all)
      return false unless node.element?
      return false if quotes == :thread && !thread_quote?(node) && node.name == "blockquote"
      return true if node.name == "blockquote" || cite_header?(node)
      if node.matches?(QUOTE_CSS)
        return true unless open_quote_container?(node, quotes:)
      end
      return false unless wrapper?(node)

      quote_run_index(split_children(node), quotes:) == 0
    end
    private_class_method :quoteish?

    # Gmail wraps the whole tail in div.gmail_quote. Author text after an
    # inline quote lives in that same container, so the div is not one quote.
    def self.open_quote_container?(node, quotes: :all)
      return false unless node.matches?("div.gmail_quote, div.gmail_quote_container")

      children = split_children(node)
      tail = trailing_non_image_index(children)
      return false unless tail

      children[0..tail].any? { |child| !quote_region?(child, quotes:) }
    end
    private_class_method :open_quote_container?

    def self.thread_quote?(node)
      Support::ReplyQuote::ATTRIBUTION.match?(node.text.to_s.gsub(/[[:space:]]+/, " ").strip) ||
        node.matches?("blockquote.gmail_quote, blockquote.protonmail_quote")
    end
    private_class_method :thread_quote?

    def self.collapse_breaks!(root)
      return if root.element? && %w[pre code].include?(root.name)
      return if spacer?(root)

      root.element_children.each { |child| collapse_breaks!(child) }
      children = split_children(root)
      children.each_with_index do |node, index|
        next unless spacer?(node)

        node.remove if drop_spacer?(node, children, index)
      end
    end
    private_class_method :collapse_breaks!

    # A bare br is a line break. Two in a row are one blank line, which is
    # how a stored paragraph looks. A spacer beside a quote, between two
    # margin blocks (including at display time via strip_styles/present),
    # a third br, or a wrapper spacer is extra.
    def self.drop_spacer?(node, children, index)
      earlier = children[0...index].reverse.find { |child| !spacer?(child) }
      later = children[(index + 1)..].find { |child| !spacer?(child) }
      return true if earlier.nil? || later.nil?
      return true if quote_block?(earlier) || quote_block?(later)
      return true if margin_block?(earlier) && margin_block?(later)

      extra_break?(node, children, index) || wrapper_spacer?(children, index)
    end
    private_class_method :drop_spacer?

    def self.extra_break?(node, children, index)
      return false unless node.name == "br"

      before = children[0...index].reverse.take_while { |child| child.name == "br" }
      before.size >= 2
    end
    private_class_method :extra_break?

    def self.wrapper_spacer?(children, index)
      before = children[0...index].reverse.take_while { |child| spacer?(child) }
      before.any? { |child| child.name != "br" }
    end
    private_class_method :wrapper_spacer?

    def self.spacer?(node)
      return false unless node.element?
      return true if node.name == "br"
      return false unless wrapper?(node)

      children = split_children(node)
      children.all? { |child| child.name == "br" || spacer?(child) }
    end
    private_class_method :spacer?

    def self.quote_block?(node)
      return false unless node&.element?
      return true if node.name == "blockquote"
      return false unless wrapper?(node)

      inner = split_children(node).reject { |child| spacer?(child) }
      inner.size == 1 && quote_block?(inner.first)
    end
    private_class_method :quote_block?

    def self.margin_block?(node)
      return false unless node&.element?
      return true if %w[p ul ol pre table blockquote].include?(node.name)
      return false unless wrapper?(node)

      inner = split_children(node).reject { |child| spacer?(child) }
      inner.any? && margin_block?(inner.first)
    end
    private_class_method :margin_block?

    def self.drop_header_only_cites!(root)
      root.css(QUOTE_CSS).each do |node|
        node.remove if header_only_node?(node)
      end
    end
    private_class_method :drop_header_only_cites!

    def self.header_only_node?(node)
      sample = Nokogiri::HTML::DocumentFragment.parse(node.to_html)
      unwrap_cite!(sample)
      drop_cite_headers!(sample)
      blank_cited?(sample)
    end
    private_class_method :header_only_node?

    def self.blank_cited?(node)
      node.text.to_s.gsub(/[[:space:]]+/, "").blank? &&
        node.css("img, action-text-attachment, figure").empty?
    end
    private_class_method :blank_cited?

    def self.unwrap_quoted!(root, trailing_images: false)
      unwrap_cite!(root)
      detached = detach_trailing_images!(root) if trailing_images
      flatten_sibling_cites!(root)
      drop_cite_headers!(root)
      unwrap_cite!(root)
      flatten_sibling_cites!(root)
      detached
    end
    private_class_method :unwrap_quoted!

    def self.detach_trailing_images!(root)
      children = split_children(root)
      tail = trailing_non_image_index(children)
      return unless tail && tail < children.size - 1

      take_from!(children[tail + 1])
    end
    private_class_method :detach_trailing_images!

    def self.unwrap_cite!(root)
      loop do
        child = filled_children(root).first
        break unless child && cite_shell?(child) && filled_children(root).one?
        # A run of paragraph cites is not one quote shell to peel.
        break if sibling_cites?(root) || (wrapper?(child) && sibling_cites?(child))

        child.replace(child.children)
      end
    end
    private_class_method :unwrap_cite!

    # Apple Mail writes one cite per paragraph, with an empty cite between
    # them. Outlook and Gmail partial quotes do the same. Each filled cite
    # becomes its own paragraph, which keeps the break, and the empty cites
    # are dropped.
    def self.flatten_sibling_cites!(root)
      container = sibling_cite_container(root)
      return unless container

      split_children(container).each do |node|
        next unless node.element? && node.name == "blockquote"

        if blank_node?(node)
          node.remove
        else
          node.name = block_children?(node) ? "div" : "p"
          node.remove_attribute("type")
          node.remove_attribute("class")
        end
      end
      container.children.to_a.each { |node| node.remove if node.text? && node.content.blank? }
    end
    private_class_method :flatten_sibling_cites!

    def self.sibling_cite_container(root)
      node = root
      loop do
        return node if sibling_cites?(node)

        children = filled_children(node)
        return unless children.one?

        child = children.first
        return unless child.element? && %w[div span].include?(child.name)

        node = child
      end
    end
    private_class_method :sibling_cite_container

    def self.sibling_cites?(node)
      children = split_children(node)
      quotes = children.select { |child| child.element? && child.name == "blockquote" }
      return false unless quotes.many?

      children.all? { |child|
        blank_node?(child) || (child.element? && child.name == "blockquote")
      }
    end
    private_class_method :sibling_cites?

    def self.block_children?(node)
      node.element_children.any? { |child|
        %w[blockquote div figure h1 h2 h3 h4 h5 h6 ol p pre table ul].include?(child.name)
      }
    end
    private_class_method :block_children?

    def self.cite_shell?(node)
      return true if cite_wrapper?(node)
      return false unless wrapper?(node)

      inner = filled_children(node)
      inner.one? && cite_shell?(inner.first)
    end
    private_class_method :cite_shell?

    def self.filled_children(root)
      split_children(root).reject { |node| blank_node?(node) }
    end
    private_class_method :filled_children

    def self.drop_cite_headers!(root)
      loop do
        children = split_children(root)
        break if children.empty?

        if blank_node?(children.first)
          children.first.remove
          next
        end

        first = children.first
        if wrapper?(first) && split_children(first).size <= 1
          before = first.inner_html
          drop_cite_headers!(first)
          first.remove if blank_node?(first) || split_children(first).empty?
          break if first.parent && first.inner_html == before
          next
        end
        break unless droppable_header?(first)

        first.remove
      end
    end
    private_class_method :drop_cite_headers!

    def self.cite_wrapper?(node)
      node.element? && (node.name == "blockquote" || node.matches?(QUOTE_CSS))
    end
    private_class_method :cite_wrapper?

    def self.droppable_header?(node)
      return true if node.element? && node.matches?(QUOTE_CSS) && split_children(node).empty?

      cite_header?(node)
    end
    private_class_method :droppable_header?

    def self.cite_header?(node)
      core = node.text.to_s.gsub(/[[:space:]]+/, " ").strip
      return false if core.blank?
      return true if header_only?(core, Support::ReplyQuote::ATTRIBUTION)
      return true if header_only?(core, Support::ReplyBody::QUOTE_SPLIT)

      core.length < 180 && core.match?(/\A#{Support::ForwardedQuote::HEADER_LABEL.source}\s*:/i)
    end
    private_class_method :cite_header?

    def self.header_only?(text, pattern)
      match = text.match(pattern) || "\n#{text}".match(pattern)
      match && match.post_match.to_s.gsub(/[[:punct:][:space:]]/, "").blank?
    end
    private_class_method :header_only?

    def self.wrapper?(node)
      node.element? && %w[div span p].include?(node.name)
    end
    private_class_method :wrapper?

    def self.blank_node?(node)
      return true if node.text? && node.content.blank?
      return true if node.element? && node.name == "br"
      return false unless node.element?
      return false if %w[img action-text-attachment figure].include?(node.name)

      node.text.to_s.strip.blank? &&
        node.css("img, action-text-attachment, figure").empty?
    end
    private_class_method :blank_node?

    def self.split_children(root)
      root.children.reject { |node|
        node.comment? || (node.text? && node.content.blank?)
      }
    end
    private_class_method :split_children
  end
end
