# frozen_string_literal: true

class Liquid::ButtonBlock < Liquid::Block
  attr_reader :url_name

  def initialize(_name, url_name, _tokens)
    super
    @url_name = url_name.strip
  end

  def render(context)
    url =
      if quoted_literal?
        safe_literal_url
      else
        context[@url_name]
      end
    escaped_url = ERB::Util.html_escape_once(url.to_s)
    <<-HTML
    <table class="body-action" align="center" width="100%" cellpadding="0" cellspacing="0">
      <tr>
        <td align="center">
          <!-- Border based button https://litmus.com/blog/a-guide-to-bulletproof-buttons-in-email-design -->
          <table width="100%" border="0" cellspacing="0" cellpadding="0">
            <tr>
              <td align="center">
                <table border="0" cellspacing="0" cellpadding="0">
                  <tr>
                    <td>
                      <a href="#{ escaped_url }" class="button button--green" target="_blank" rel="noreferrer noopener">
                        #{ super.gsub(%r{</?a\b[^>]*>}i, "").gsub(/(\s|&nbsp;|<br\s*\/?>)+/i, " ").strip }
                      </a>
                    </td>
                  </tr>
                </table>
              </td>
            </tr>
          </table>
        </td>
      </tr>
    </table>
    HTML
  end

  private

  def quoted_literal?
    @url_name.match?(/\A(["']).+\1\z/)
  end

  def safe_literal_url
    value = @url_name[1..-2].strip
    return if value.match?(/["'<>\s]/)

    value if value.match?(%r{\A(?:https?://|mailto:)}i)
  end
end
