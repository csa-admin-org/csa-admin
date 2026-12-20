# frozen_string_literal: true

require "test_helper"

class Liquid::LexxyCodecTest < ActiveSupport::TestCase
  test "round-trips button block" do
    source = <<~LIQUID.strip
      <p>Hello</p>

      {% button member.page_url %}
        Access my account
      {% endbutton %}
    LIQUID

    editor = Liquid::LexxyCodec.to_editor_html(source)
    assert_includes editor, '<liquid-button data-url="member.page_url">Access my account</liquid-button>'

    back = Liquid::LexxyCodec.from_editor_html(editor)
    assert_equal source, back
    assert_equal back, Liquid::LexxyCodec.from_editor_html(Liquid::LexxyCodec.to_editor_html(back))
  end

  test "round-trips single-line and multi-block highlight" do
    bare_source = <<~LIQUID.strip
      {% highlight %}
        Position: <strong>{{ waiting_list_position }}</strong>
      {% endhighlight %}
    LIQUID

    editor = Liquid::LexxyCodec.to_editor_html(bare_source)
    assert_equal "<liquid-highlight><p>Position: <strong>{{ waiting_list_position }}</strong></p></liquid-highlight>", editor
    assert_equal bare_source, Liquid::LexxyCodec.from_editor_html(editor)

    multi_source = <<~LIQUID.strip
      {% highlight %}
        <p><strong>Title</strong></p>
        <ul>
          {% for shift in basket_shifts %}
          <li>{{ shift.old_delivery_date }}</li>
          {% endfor %}
        </ul>
      {% endhighlight %}
    LIQUID

    multi_editor = Liquid::LexxyCodec.to_editor_html(multi_source)
    assert_includes multi_editor, "<li>{% for shift in basket_shifts %}</li>"
    pass1 = Liquid::LexxyCodec.from_editor_html(multi_editor)
    pass2 = Liquid::LexxyCodec.from_editor_html(Liquid::LexxyCodec.to_editor_html(pass1))
    assert_equal pass1, pass2
    assert_includes pass1, "<p><strong>Title</strong></p>"
  end

  test "round-trips lowlight preserving paragraph wrappers" do
    source = <<~LIQUID.strip
      {% lowlight %}
        <p>Fine print note.</p>
      {% endlowlight %}
    LIQUID

    editor = Liquid::LexxyCodec.to_editor_html(source)
    assert_equal "<liquid-lowlight><p>Fine print note.</p></liquid-lowlight>", editor
    assert_equal source, Liquid::LexxyCodec.from_editor_html(editor)
  end

  test "round-trips highlight with list and conditional rows" do
    source = <<~LIQUID.strip
      {% highlight %}
        <ul>
          <li><strong>Date:</strong> {{ activity.date_long }}</li>
          {% if activity.description %}
            <li><strong>Description:</strong> {{ activity.description }}</li>
          {% endif %}
        </ul>
      {% endhighlight %}
    LIQUID

    editor = Liquid::LexxyCodec.to_editor_html(source)
    assert_includes editor, "<liquid-highlight>"
    assert_includes editor, "<li>{% if activity.description %}</li>"
    back = Liquid::LexxyCodec.from_editor_html(editor)
    assert_includes back, "{% highlight %}"
    assert_includes back, "<li><strong>Date:</strong> {{ activity.date_long }}</li>"
    assert_includes back, "{% if activity.description %}"
    assert_not_includes back, "<li>{% if"
    assert_equal back, Liquid::LexxyCodec.from_editor_html(Liquid::LexxyCodec.to_editor_html(back))
  end

  test "round-trips ordered list with loop and conditional control tags" do
    source = <<~LIQUID.strip
      {% highlight %}
        <ol>
          {% for item in items %}
            <li>{{ item }}</li>
          {% endfor %}
        </ol>
      {% endhighlight %}
    LIQUID

    editor = Liquid::LexxyCodec.to_editor_html(source)
    assert_includes editor, "<li>{% for item in items %}</li>"
    back = Liquid::LexxyCodec.from_editor_html(editor)
    assert_includes back, "<ol>"
    assert_includes back, "{% for item in items %}"
    assert_not_includes back, "<li>{% for"
    assert_not_includes back, "<li>{% endfor"
    assert_equal back, Liquid::LexxyCodec.from_editor_html(Liquid::LexxyCodec.to_editor_html(back))
  end

  test "leaves newsletter content tags untouched in lexxy codec" do
    source = <<~LIQUID.strip
      {% content id: "intro", public: true %}{% endcontent %}

      {% content id: "events", title: "Upcoming Events", public: true %}
      <p>Default event text</p>
      {% endcontent %}
    LIQUID

    editor = Liquid::LexxyCodec.to_editor_html(source)
    assert_not_includes editor, "<liquid-content"
    assert_includes editor, '{% content id: "intro", public: true %}'
  end

  test "wraps consecutive standalone control tags in separate paragraphs" do
    source = <<~LIQUID.strip
      {% case invoice.state %}
      {% when 'closed' %}
        <p>Paid</p>
      {% endcase %}
    LIQUID

    editor = Liquid::LexxyCodec.to_editor_html(source)
    assert_includes editor, "<p>{% case invoice.state %}</p>"
    assert_includes editor, "<p>{% when 'closed' %}</p>"
    assert_includes editor, "<p>{% endcase %}</p>"

    back = Liquid::LexxyCodec.from_editor_html(editor)
    assert_equal back, Liquid::LexxyCodec.from_editor_html(Liquid::LexxyCodec.to_editor_html(back))
  end

  test "is resilient to invalid/unclosed liquid syntax" do
    broken = "<p>Hi</p>\n{% if member.name %}\n{% button member.page_url %}Go"
    editor = Liquid::LexxyCodec.to_editor_html(broken)

    assert_includes editor, "<p>{% if member.name %}</p>"
    assert_includes editor, "{% button member.page_url %}Go"
  end

  test "accepts ActionText::Content with attachments and avoids double-escaping button URLs" do
    blob = ActiveStorage::Blob.create_and_upload!(
      io: file_fixture("logo.png").open,
      filename: "logo.png",
      content_type: "image/png"
    )
    source = <<~HTML
      <p>Hello {{ member.name }}</p>
      <action-text-attachment sgid="#{blob.attachable_sgid}" content-type="image/png" alt="Logo" width="200"></action-text-attachment>
      {% button "https://example.com/pay?a=1&b=2" %}
        Pay now
      {% endbutton %}
    HTML

    content = ActionText::Content.new(source)
    editor = Liquid::LexxyCodec.to_editor_html(content)
    assert_includes editor, %(sgid="#{blob.attachable_sgid}")
    assert_includes editor, 'data-url="&quot;https://example.com/pay?a=1&amp;b=2&quot;"'
    assert_not_includes editor, "&amp;amp;"

    back = Liquid::LexxyCodec.from_editor_html(editor)
    assert_includes back, %(sgid="#{blob.attachable_sgid}")
    assert_includes back, '{% button "https://example.com/pay?a=1&b=2" %}'
  end

  test "all default mail and newsletter templates round-trip cleanly and idempotently" do
    MailTemplate::TITLES.each do |title|
      liquid = LiquidErb.render("mail_templates/#{title}", locale: :en)
      pass1 = Liquid::LexxyCodec.from_editor_html(Liquid::LexxyCodec.to_editor_html(liquid))
      pass2 = Liquid::LexxyCodec.from_editor_html(Liquid::LexxyCodec.to_editor_html(pass1))

      assert_equal pass1, pass2, "Non-idempotent round-trip for mail_template #{title}"
      assert Liquid::Template.parse(pass1), "Invalid Liquid for mail_template #{title}"
    end

    Newsletter::Template::DEFAULTS.each do |name|
      liquid = LiquidErb.render("newsletter_templates/#{name}", locale: :en)
      pass1 = Liquid::LexxyCodec.from_editor_html(Liquid::LexxyCodec.to_editor_html(liquid))
      pass2 = Liquid::LexxyCodec.from_editor_html(Liquid::LexxyCodec.to_editor_html(pass1))

      assert_equal pass1, pass2, "Non-idempotent round-trip for newsletter_template #{name}"
      assert Liquid::Template.parse(pass1), "Invalid Liquid for newsletter_template #{name}"
    end
  end

  test "ensure_attachment_urls overwrites external url on blob attachment, drops non-active-storage urls, and handles > in quoted attrs" do
    blob = ActiveStorage::Blob.create_and_upload!(
      io: file_fixture("logo.png").open,
      filename: "logo.png",
      content_type: "image/png"
    )
    expected_path = Rails.application.routes.url_helpers.rails_service_blob_path(blob.signed_id, blob.filename)

    spoofed = %(<action-text-attachment sgid="#{blob.attachable_sgid}" url="https://evil.example/track.png" alt="a > b"></action-text-attachment>)
    cleaned = ActionTextHtml.ensure_attachment_urls(spoofed)
    assert_includes cleaned, %(url="#{expected_path}")
    assert_not_includes cleaned, "evil.example"
    assert_includes cleaned, 'alt="a &gt; b"'

    untrusted = %(<action-text-attachment url="https://evil.example/pixel.png" alt="pixel"></action-text-attachment>)
    cleaned_untrusted = ActionTextHtml.ensure_attachment_urls(untrusted)
    assert_not_includes cleaned_untrusted, "evil.example"
    assert_not_includes cleaned_untrusted, "url="
  end
end
