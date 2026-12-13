# frozen_string_literal: true

require "nokogiri"

module Support
  class ReplyQuote
    # Apple Mail: "Jane Doe, 13 Dec 26, 15:34:"
    APPLE_STAMP = /[[:alpha:]][[:alpha:] .'’-]{0,60},[[:space:]]+\d{1,2}\.?[[:space:]]+[[:alpha:]]{2,12}\.?[[:space:]]+\d{2,4}(?:[[:space:]]*(?:,|à|at|um))?[[:space:]]*\d{1,2}:\d{2}[[:space:]]*:(?=[[:space:]]|\z)/i
    ATTRIBUTION = /\A(?:
      On[[:space:]].+\bwrote: |
      Le[[:space:]].*\d.+\ba[[:space:]]+écrit[[:space:]]*:? |
      \d{1,2}[[:space:]].+\d{4}.+\ba[[:space:]]+écrit[[:space:]]*:? |
      Am[[:space:]].+\b(?:schrieb\.?:?|hat[[:space:]].+\bgeschrieben:?) |
      Il[[:space:]]+giorno[[:space:]].+\bha[[:space:]]+scritto:? |
      Op[[:space:]].+\bschreef.+: |
      #{APPLE_STAMP.source}
    )/ix
    SEPARATOR = /[-\u2012\u2013\u2014_]{2,}\s*Original\s+Message\b/i
    ORIGINAL_SEPARATOR = /\A#{SEPARATOR}/i
    PROTON_SENT = /\ASent from\b.+\bProton Mail\b/i
    INDENTED_SIGNOFF = /\A[[:space:]]{2,}[[:upper:]][[:alpha:]'’.-]+(?:[[:space:]]+[[:upper:]][[:alpha:]'’.-]+){0,3}[[:space:]]*\z/

    def self.clean_fragment!(root, trailing_quotes: true)
      Support::Utf8.repair_fragment!(root)
      cut_quoted_thread!(root)
      drop_trailing!(root) if trailing_quotes
      Support::Signature.strip_fragment!(root)
      # A cite that only became last because the signature was stripped stays.
      drop_trailing!(root, quotes: :thread) if trailing_quotes
    end

    def self.strip_text(text)
      lines = Support::Utf8.repair(text).to_s.split("\n")
      while lines.any? && trailing_text_line?(lines.last)
        lines.pop
      end
      cleaned = lines.join("\n").strip
      Support::Signature.strip_text(cleaned.presence || text.to_s.strip)
    end

    def self.drop_separators!(root)
      drop_client_trail!(root)
    end

    def self.drop_client_trail!(root)
      loop do
        last = last_meaningful(root)
        break unless last

        if wrapper?(last)
          before = last.inner_html
          drop_client_trail!(last)
          last.remove if blank_node?(last)
          break if last.parent && last.inner_html == before
          next
        end
        break unless client_trailer?(last)

        last.remove
      end
    end

    def self.drop_trailing!(root, quotes: :all)
      loop do
        last = last_meaningful(root)
        break unless last

        if trailing_html_node?(last, quotes:)
          last.remove
        elsif wrapper?(last)
          before = last.inner_html
          drop_trailing!(last, quotes:)
          last.remove if blank_node?(last)
          break if last.parent && last.inner_html == before
        else
          break
        end
      end
    end

    def self.strip_html(html)
      return if html.blank?

      root = if html.to_s.match?(/<html[\s>]/i)
        parsed = Nokogiri::HTML(html)
        parsed.at("body") || parsed
      else
        Nokogiri::HTML::DocumentFragment.parse(html)
      end
      clean_fragment!(root)
      root.inner_html.to_s.strip.presence
    end

    def self.cut_quoted_thread!(root)
      unwrap = root
      children = meaningful_children(unwrap)
      while children.size == 1 && wrapper?(children.first)
        unwrap = children.first
        children = meaningful_children(unwrap)
      end

      index = children.index { |node|
        attribution?(node) && node.name != "blockquote"
      }
      return unless index&.positive?
      return if inline_reply_in?(children[index..])

      index -= 1 while index.positive? && dump_filler?(children[index - 1])
      return unless index.positive?

      children[index..].each(&:remove)
    end
    private_class_method :cut_quoted_thread!

    def self.inline_reply_in?(nodes)
      flat = nodes.size == 1 && wrapper?(nodes.first) ? meaningful_children(nodes.first) : nodes
      seen_quote = false
      flat.each do |node|
        next if blank_node?(node)
        if node.element? && node.name == "blockquote"
          seen_quote = true
        elsif seen_quote && !(node.element? && attribution?(node))
          return true
        end
      end
      false
    end
    private_class_method :inline_reply_in?

    def self.trailing_text_line?(line)
      stripped = normalize(line)
      stripped.blank? || line.to_s.strip.start_with?(">") ||
        stripped.match?(ATTRIBUTION) || stripped.match?(ORIGINAL_SEPARATOR) ||
        stripped.match?(PROTON_SENT) || line.match?(INDENTED_SIGNOFF)
    end
    private_class_method :trailing_text_line?

    def self.trailing_html_node?(node, quotes: :all)
      return false unless node.element?
      return true if node.name == "hr" || blank_node?(node)
      return true if node.name == "blockquote" && (quotes == :all || thread_quote?(node))
      return false if inline_reply_in?([ node ])

      attribution?(node) || client_trailer?(node)
    end
    private_class_method :trailing_html_node?

    def self.thread_quote?(node)
      attribution?(node) || node.matches?("blockquote.gmail_quote, blockquote.protonmail_quote")
    end
    private_class_method :thread_quote?

    def self.attribution?(node)
      normalize(node.text).match?(ATTRIBUTION)
    end
    private_class_method :attribution?

    def self.separator?(node)
      normalize(node.text).match?(ORIGINAL_SEPARATOR)
    end
    private_class_method :separator?

    def self.client_trailer?(node)
      return true if separator?(node)
      return true if normalize(node.text).match?(PROTON_SENT)

      indented_signoff?(node)
    end
    private_class_method :client_trailer?

    def self.indented_signoff?(node)
      return false unless node.element? && node.name == "pre"
      return false if node.text.match?(/\{[%{]/)

      node.text.match?(INDENTED_SIGNOFF)
    end
    private_class_method :indented_signoff?

    def self.dump_filler?(node)
      return true if blank_node?(node)
      return false unless node.element? && node.name == "pre"
      return false if node.text.match?(/\{[%{]/)

      true
    end
    private_class_method :dump_filler?

    def self.wrapper?(node)
      node.element? && %w[div span].include?(node.name)
    end
    private_class_method :wrapper?

    def self.blank_node?(node)
      return true if node.text? && node.content.blank?
      return false unless node.element?
      return false if %w[img action-text-attachment figure].include?(node.name)

      node.text.to_s.strip.blank? &&
        node.css("img, action-text-attachment, figure").empty?
    end
    private_class_method :blank_node?

    def self.last_meaningful(root)
      meaningful_children(root).last
    end
    private_class_method :last_meaningful

    def self.meaningful_children(root)
      root.children.select { |node|
        next if node.comment?
        next if node.text? && node.content.blank?

        true
      }
    end
    private_class_method :meaningful_children

    def self.normalize(text)
      Support::Utf8.repair(text.to_s).gsub(/[[:space:]]+/, " ").strip
    end
    private_class_method :normalize
  end
end
