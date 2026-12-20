# frozen_string_literal: true

require "test_helper"

class Liquid::HtmlNormalizerTest < ActiveSupport::TestCase
  test "unescapes comparison operators, quotes, ampersands, and nbsp inside liquid tags" do
    input = "<p>{% if&nbsp;basket.quantity &gt; 0 and member.name == &quot;A &amp; B&quot; and x &lt; 5 %}</p>"
    output = Liquid::HtmlNormalizer.normalize(input)

    assert_equal '{% if basket.quantity > 0 and member.name == "A & B" and x < 5 %}', output
  end

  test "preserves &amp; inside string literals in liquid output and tags" do
    input = '<p>{{ member.name | default: "A &amp; B" }}</p>'
    output = Liquid::HtmlNormalizer.normalize(input)

    assert_equal '<p>{{ member.name | default: "A &amp; B" }}</p>', output
  end

  test "unescapes quotes and nbsp inside liquid output while keeping > inside quoted strings" do
    input = "<p>{{ member.name | default:&nbsp;&quot;a &gt; b&quot; }}</p>"
    output = Liquid::HtmlNormalizer.normalize(input)

    assert_equal '<p>{{ member.name | default: "a &gt; b" }}</p>', output
  end

  test "decodes percent-encoded liquid expressions inside href attributes" do
    input = '<p><a href="{{%20member.page_url%20}}">Account</a> and <a href="%7B%7B%20member.billing_url%20%7D%7D">Billing</a></p>'
    output = Liquid::HtmlNormalizer.normalize(input)

    assert_equal '<p><a href="{{ member.page_url }}">Account</a> and <a href="{{ member.billing_url }}">Billing</a></p>', output
  end

  test "unwraps standalone control tag paragraphs" do
    input = "<p>{% if member.billing_email %}</p><p>Hello</p><p>{% else %}<br>{% assign x = 1 %}</p><p>{% endif %}</p>"
    output = Liquid::HtmlNormalizer.normalize(input)

    assert_equal "{% if member.billing_email %}<p>Hello</p>{% else %}\n{% assign x = 1 %}{% endif %}", output
  end

  test "does not unwrap mixed prose and control tags" do
    input = "<p>Hello {% if member.name %}{{ member.name }}{% endif %}</p>"
    output = Liquid::HtmlNormalizer.normalize(input)

    assert_equal input, output
  end

  test "strips empty paragraphs while preserving intentional br paragraphs" do
    input = "<p>First</p><p></p><p><br></p><p>Second</p>"
    output = Liquid::HtmlNormalizer.normalize(input)

    assert_equal "<p>First</p><p><br></p><p>Second</p>", output
  end

  test "unwraps control-tag li items in ul and ol, strips value on looped ol, and preserves plain ol value" do
    input = <<~HTML.strip
      <ul>
        <li value="1">{% for shift in basket_shifts %}</li>
        <li value="2"><strong>{{ shift.old_delivery_date }}</strong></li>
        <li value="3">{% endfor %}</li>
      </ul>
      <ol>
        <li value="1">{% for item in items %}</li>
        <li value="2">{{ item }}</li>
        <li value="3">{% endfor %}</li>
      </ol>
      <ol>
        <li value="5">Step five</li>
      </ol>
    HTML

    output = Liquid::HtmlNormalizer.normalize(input)

    assert_includes output, "{% for shift in basket_shifts %}"
    assert_includes output, "<li><strong>{{ shift.old_delivery_date }}</strong></li>"
    assert_includes output, "{% endfor %}"
    assert_not_includes output, '<li value="2">'
    assert_includes output, "{% for item in items %}"
    assert_includes output, "<li>{{ item }}</li>"
    assert_not_includes output, "<li>{% for item"
    assert_not_includes output, '<li value="1">{% for item'
    assert_not_includes output, "<li>{% endfor %}"
    assert_includes output, '<li value="5">Step five</li>'
  end

  test "unwraps bare rich-text block variables" do
    input = "<p>Intro</p>\n<p>{{ bidding_round.information_text }}</p>\n<p>Outro</p>"
    output = Liquid::HtmlNormalizer.normalize(input)

    assert_equal "<p>Intro</p>\n{{ bidding_round.information_text }}\n<p>Outro</p>", output
  end

  test "strips underline tags and classes" do
    input = '<p><u class="lexxy-content__underline">Important</u></p>'
    output = Liquid::HtmlNormalizer.normalize(input)

    assert_equal "<p>Important</p>", output
  end

  test "is idempotent" do
    input = "<p>{% if x &gt; 0 %}</p><ul><li value=\"1\">{% for a in b %}</li><li value=\"2\">{{ a }}</li><li value=\"3\">{% endfor %}</li></ul><p>{% endif %}</p>"
    once = Liquid::HtmlNormalizer.normalize(input)
    twice = Liquid::HtmlNormalizer.normalize(once)

    assert_equal once, twice
  end
end
