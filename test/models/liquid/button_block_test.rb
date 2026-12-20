# frozen_string_literal: true

require "test_helper"

class Liquid::ButtonBlockTest < ActiveSupport::TestCase
  test "renders variable url from context" do
    template = Liquid::Template.parse("{% button member.page_url %}Visit{% endbutton %}")
    html = template.render("member" => { "page_url" => "https://members.acme.test" })

    assert_includes html, 'href="https://members.acme.test"'
    assert_includes html, "Visit"
  end

  test "renders quoted literal https url" do
    template = Liquid::Template.parse('{% button "https://example.org/help" %}Help{% endbutton %}')
    html = template.render({})

    assert_includes html, 'href="https://example.org/help"'
    assert_includes html, "Help"
  end

  test "renders single-quoted literal mailto url" do
    template = Liquid::Template.parse("{% button 'mailto:info@example.org' %}Contact{% endbutton %}")
    html = template.render({})

    assert_includes html, 'href="mailto:info@example.org"'
    assert_includes html, "Contact"
  end

  test "rejects unsafe literal schemes" do
    template = Liquid::Template.parse('{% button "javascript:alert(1)" %}Click{% endbutton %}')
    html = template.render({})

    assert_includes html, 'href=""'
  end

  test "rejects literal urls with quotes or whitespace and escapes query ampersands" do
    quoted = Liquid::Template.parse(%({% button 'https://example.org/" onclick="alert(1)' %}Click{% endbutton %}))
    assert_includes quoted.render({}), 'href=""'

    spaced = Liquid::Template.parse('{% button "https://example.org/a b" %}Click{% endbutton %}')
    assert_includes spaced.render({}), 'href=""'

    amp = Liquid::Template.parse('{% button "https://example.org/?a=1&b=2" %}Click{% endbutton %}')
    assert_includes amp.render({}), 'href="https://example.org/?a=1&amp;b=2"'
  end

  test "strips nested anchor tags inside button label" do
    template = Liquid::Template.parse('{% button member.page_url %}<a href="https://evil.test">Visit</a>{% endbutton %}')
    html = template.render("member" => { "page_url" => "https://members.acme.test" })

    assert_equal 1, html.scan(/<a\b/i).size
    assert_includes html, "Visit"
  end
end
