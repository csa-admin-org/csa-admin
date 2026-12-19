# frozen_string_literal: true

module Support
  class ReplyBody
    MARKER = /CSA-ADMIN-REPLY-ABOVE/
    EMAIL = /[\w.+\-]+@[\w.\-]+/
    QUOTE_PREFIX = /[>\s"'«»“”‘’„]*/
    QUOTE_SPLIT = %r{
      \n#{QUOTE_PREFIX.source}On[^\n]+wrote:\s*\n? |
      \n#{QUOTE_PREFIX.source}Le[^\n]+a\s+écrit\s*:?\s*\n? |
      \n#{QUOTE_PREFIX.source}Am[^\n]+(?:schrieb\.?:?|hat[^\n]+geschrieben:?)\s*\n? |
      \n#{QUOTE_PREFIX.source}Il\s+giorno[^\n]+ha\s+scritto:?\s*\n? |
      \n#{QUOTE_PREFIX.source}Op[^\n]+schreef[^\n]*:\s*\n? |
      \n#{QUOTE_PREFIX.source}#{Support::ReplyQuote::APPLE_STAMP.source}[ \t]*(?:\n|\z) |
      \n#{Support::ReplyQuote::SEPARATOR.source} |
      \n________________________________
    }ix
    FROM_HEADER = /
      (?:^|\n)#{QUOTE_PREFIX.source}(?:De|From|Von)\s*:
      [^\n]*#{EMAIL.source}
    /ix

    def self.extract(text_body:, stripped:, keep_cited: false)
      source = Support::Utf8.repair(text_body.to_s)
      if keep_cited
        body = before_marker(source)
        return Support::ForwardedQuote.wrap(body).presence || body.presence
      end

      # StrippedTextReply stops at the first quoted block. Trust it only when
      # the author did not continue after an inline quote.
      if continued_after_quote?(source)
        cleaned_text(source).presence || cleaned_text(Support::Utf8.repair(stripped.to_s)).presence
      else
        cleaned_text(Support::Utf8.repair(stripped.to_s)).presence || cleaned_text(source).presence
      end
    end

    def self.without_quote(text)
      cleaned_text(text).presence
    end

    def self.cleaned_text(text)
      stripped = Support::MailSignature.strip_text(Support::ReplyQuote.strip_text(cut_quoted(text)).to_s)
      Support::MailReaction.collapse_text(stripped).strip
    end
    private_class_method :cleaned_text

    def self.cut_quoted(text)
      body = Support::MailSignature.strip_text(before_marker(text))
      lines = body.split("\n")
      index = trailing_original_index(lines)
      if author_after_quote?(index ? lines[0...index] : lines)
        index ? lines[0...index].join("\n") : body
      else
        body.split(QUOTE_SPLIT, 2).first.to_s
      end
    end
    private_class_method :cut_quoted

    # A ">" quote with the author's own text after it, before the trailing original.
    def self.continued_after_quote?(text)
      lines = Support::MailSignature.strip_text(before_marker(text)).split("\n")
      index = trailing_original_index(lines)
      author_after_quote?(index ? lines[0...index] : lines)
    end
    private_class_method :continued_after_quote?

    def self.trailing_original_index(lines)
      (1...lines.length).each do |index|
        next unless original_start?(lines, index)
        return index unless author_after_quote?(lines[(index + 1)..])
      end

      index = lines.length
      index -= 1 while index.positive? && quoted_or_blank?(lines[index - 1])
      return unless index.positive? && index < lines.length
      return unless lines[index..].any? { |line| quote_line?(line) }

      index
    end
    private_class_method :trailing_original_index

    def self.original_start?(lines, index)
      line = lines[index]
      attribution_line?(line) || outlook_header?(lines, index) || separator_line?(line)
    end
    private_class_method :original_start?

    def self.author_after_quote?(lines)
      seen_quote = false
      lines.each do |line|
        next if line.delete("\uFFFC").strip.empty?
        if quote_line?(line)
          seen_quote = true
        elsif seen_quote && !attribution_line?(line)
          return true
        end
      end
      false
    end
    private_class_method :author_after_quote?

    def self.outlook_header?(lines, index)
      return false unless unquote_line(lines[index]).match?(/\A(?:De|From|Von)\s*:/i)

      lines[(index + 1), 7].to_a.any? { |line|
        unquote_line(line).match?(/\A(?:Envoyé|Sent|Gesendet|Date|Datum|Objet|Subject|Betreff|À|To|An)\s*:/i)
      }
    end
    private_class_method :outlook_header?

    def self.separator_line?(line)
      core = unquote_line(line)
      core.match?(Support::ReplyQuote::ORIGINAL_SEPARATOR) || core.match?(/\A_{16,}\z/)
    end
    private_class_method :separator_line?

    def self.attribution_line?(line)
      match = unquote_line(line).match(Support::ReplyQuote::ATTRIBUTION)
      match && match.post_match.gsub(/[[:punct:][:space:]]/, "").blank?
    end
    private_class_method :attribution_line?

    def self.unquote_line(line)
      line.to_s.strip.sub(/\A(?:>[[:space:]]*)+/, "")
    end
    private_class_method :unquote_line

    def self.quote_line?(line)
      line.to_s.strip.start_with?(">")
    end
    private_class_method :quote_line?

    def self.quoted_or_blank?(line)
      stripped = line.to_s.delete("\uFFFC").strip
      stripped.empty? || stripped.start_with?(">")
    end
    private_class_method :quoted_or_blank?

    def self.before_marker(text)
      text.to_s.gsub("\r\n", "\n").gsub("\r", "\n").split(MARKER, 2).first.to_s.strip
    end

    def self.original_from(text_body)
      text = Support::Utf8.repair(text_body.to_s)
      start = text.index(QUOTE_SPLIT) || text.index(FROM_HEADER)
      return unless start

      text[start, 400][EMAIL]
    end

    def self.original(text_body)
      _own, quoted = Support::ForwardedQuote.split(Support::Utf8.repair(text_body.to_s))
      return if quoted.blank?

      stripped = Support::MailSignature.strip_text(quoted.sub(/(?:[[:space:]]|\uFFFC)+\z/, ""))
      Support::ForwardedQuote.body(stripped).presence
    end
  end
end
