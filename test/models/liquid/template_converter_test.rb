# frozen_string_literal: true

require "test_helper"

class Liquid::TemplateConverterTest < ActiveSupport::TestCase
  test "normalizes legacy html patterns in mail templates" do
    converter = Liquid::TemplateConverter.new(dry_run: true)
    raw = <<~HTML
      <!-- old comment -->
      <p class="has-text-color"><b>Hello</b> <u>{{ member.name }}</u><BR></p>
      <p style="text-align: center;">***</p>
      <p style="text-align: center;">Keep aligned copy</p>
      <img src="https://example.org/pic.png" alt="pic">
      <img src="/assets/logo.png" alt="local">
      {% button member.page_url %}Visit{% endbutton %}
    HTML

    converted = converter.convert_html(raw, kind: :mail_template, identifier: "member_activated", locale: "en")
    result = converter.result

    assert_includes converted, "<p><strong>Hello</strong> {{ member.name }}<br></p>"
    assert_includes converted, "<p>***</p>"
    assert_includes converted, '<p style="text-align: center;">Keep aligned copy</p>'
    assert_not_includes converted, "<!--"
    # Dry run keeps the remote <img> intact without making network calls.
    assert_includes converted, '<img src="https://example.org/pic.png" alt="pic">'
    assert_includes converted, '<img src="/assets/logo.png" alt="local">'
    assert_not_includes converted, "has-text-color"
    assert_not_includes converted, "<u>"
    assert_includes converted, "{% button member.page_url %}"
    assert_equal 2, result.outliers.size
    assert_equal %i[text_align_style remote_image], result.outliers.map { |o| o[:kind] }
    assert_equal "https://example.org/pic.png", result.outliers.last[:detail]
  end

  test "closes unclosed paragraphs, lowercases P tags, and fixes inverted strong-p" do
    converter = Liquid::TemplateConverter.new(dry_run: true)
    raw = <<~HTML
      <strong><p>Welcome!</p></strong>
      <P>Title</P>
      <p>First unclosed paragraph

      <p>Second unclosed paragraph
      {% highlight %}
        <strong>Important</strong>
      {% endhighlight %}
      <table><tr><td><p>
      Cell text
      </p></td></tr></table>
      {% if member.name %}<p>
      Conditional text
      </p>{% endif %}
      <p>
        {% if member.name %}Billing{% endif %}
      </p>
    HTML

    converted = converter.convert_html(raw, kind: :mail_template, identifier: "member_activated", locale: "en")

    assert_includes converted, "<p><strong>Welcome!</strong></p>"
    assert_includes converted, "<p>Title</p>"
    assert_includes converted, "<p>First unclosed paragraph</p>"
    assert_includes converted, "<p>Second unclosed paragraph</p>"
    assert_includes converted, "{% highlight %}"
    assert_includes converted, "<td><p>\nCell text\n</p></td>"
    assert_includes converted, "{% if member.name %}<p>\nConditional text\n</p>{% endif %}"
    assert_includes converted, "<p>\n  {% if member.name %}Billing{% endif %}\n</p>"
  end

  test "normalizes newsletter template spans, slice assign, and tablerow outlier" do
    converter = Liquid::TemplateConverter.new(dry_run: true)
    raw = <<~LIQUID
      {% content id: "intro", public: true %}{% endcontent %}
      <span>{{ basket.description }}:</span>
      <p>
        <span>Inside multiline p</span>
      </p>
      <ul>
        <li>
          <span>Inside multiline li</span>
        </li>
      </ul>
      <p><span class="bold">Note</span></p>
      {% assign activities = future_activities | slice: 0, 7 %}
      {% for activity in activities %}
        <li>{{ activity.title }}</li>
      {% endfor %}
    LIQUID

    converted = converter.convert_html(raw, kind: :newsletter_template, identifier: 1, locale: "en")

    assert_includes converted, "<p>{{ basket.description }}:</p>"
    assert_not_includes converted, "<p>\n  <p>Inside multiline p</p>"
    assert_includes converted, "Inside multiline p"
    assert_not_includes converted, "<p>Inside multiline li</p>"
    assert_includes converted, "Inside multiline li"
    assert_includes converted, "<p><strong>Note</strong></p>"
    assert_includes converted, "{% for activity in future_activities limit: 7 %}"
    assert_not_includes converted, "<span"
  end

  test "rewrites capture/tablerow newsletter outlier into a static html table" do
    converter = Liquid::TemplateConverter.new(dry_run: true)
    raw = <<~LIQUID
      <table><tr><td>Layout</td></tr></table>
      {% assign greeting = "Hi" %}
      {% content id: "text" %}{{ greeting }}{% endcontent %}
      {% capture raw_data %}
      Product;Large;Small
      Carrots;yes;no
      {% endcapture %}
      {% assign rows = raw_data | split: "\n" %}
      {% tablerow row in rows %}{{ row }}{% endtablerow %}
      <table><thead><tr><th>Old</th></tr></thead><tbody></tbody></table>
    LIQUID

    converted = converter.convert_html(raw, kind: :newsletter_template, identifier: 4, locale: "de")

    assert_not_includes converted, "tablerow"
    assert_not_includes converted, "capture"
    assert_includes converted, '{% assign greeting = "Hi" %}'
    assert_includes converted, "<table><tbody><tr><td>Layout</td></tr></tbody></table>"
    assert_includes converted, "<table><thead><tr><th>Product</th><th>Large</th><th>Small</th></tr></thead><tbody><tr><td>Carrots</td><td>yes</td><td>no</td></tr></tbody></table>"
    assert Liquid::Template.parse(converted)
  end

  test "leaves non-capture tablerow blocks untouched and flags unsupported button literal urls" do
    converter = Liquid::TemplateConverter.new(dry_run: true)
    non_capture = <<~LIQUID
      {% assign rows = basket.contents %}
      {% tablerow c in rows cols: 2 %}{{ c.product }}{% endtablerow %}
    LIQUID

    converted = converter.convert_html(non_capture, kind: :newsletter_template, identifier: 5, locale: "en")
    assert_includes converted, "{% assign rows = basket.contents %}"
    assert_includes converted, "{% tablerow c in rows cols: 2 %}"

    btn = '{% button "tel:+411234567" %}Call{% endbutton %}'
    converter.convert_html(btn, kind: :mail_template, identifier: "member_activated", locale: "en")
    assert_includes converter.result.outliers.map { |o| o[:kind] }, :unsupported_button_url
  end

  test "converts highlight_list into highlight with list or single paragraph" do
    converter = Liquid::TemplateConverter.new(dry_run: true)
    multi = <<~LIQUID
      {% highlight_list %}
        <strong>Date:</strong> {{ activity.date_long }}
        {% if activity.description %}
        <strong>Description:</strong> {{ activity.description }}
        {% endif %}
      {% endhighlight_list %}
    LIQUID

    converted_multi = converter.convert_html(multi, kind: :mail_template, identifier: "activity", locale: "en")
    assert_not_includes converted_multi, "highlight_list"
    assert_includes converted_multi, "{% highlight %}"
    assert_includes converted_multi, "<ul>"
    assert_includes converted_multi, "<li><strong>Date:</strong> {{ activity.date_long }}</li>"
    assert_includes converted_multi, "{% if activity.description %}"
    assert Liquid::Template.parse(converted_multi)

    single = <<~LIQUID
      {% highlight_list %}
        <strong>Depot:</strong> {{ shop_depot.name }}
      {% endhighlight_list %}
    LIQUID

    converted_single = converter.convert_html(single, kind: :mail_template, identifier: "depot", locale: "en")
    assert_not_includes converted_single, "highlight_list"
    assert_not_includes converted_single, "<ul>"
    assert_includes converted_single, "{% highlight %}"
    assert_includes converted_single, "<strong>Depot:</strong> {{ shop_depot.name }}"
    assert Liquid::Template.parse(converted_single)

    ordered = <<~LIQUID
      {% highlight_list %}
        {% for item in items %}
        {{ forloop.index }}. {{ item }}
        {% endfor %}
      {% endhighlight_list %}
    LIQUID

    converted_ordered = converter.convert_html(ordered, kind: :mail_template, identifier: "ordered", locale: "en")
    assert_includes converted_ordered, "<ol>"
    assert_includes converted_ordered, "{% for item in items %}"
    assert_includes converted_ordered, "<li>{{ item }}</li>"
    assert_includes converted_ordered, "{% endfor %}"
    assert_not_includes converted_ordered, "<li>{% for"
    assert_not_includes converted_ordered, "<li>{% endfor"
    assert_not_includes converted_ordered, "forloop.index"
    assert Liquid::Template.parse(converted_ordered)

    inline_cond = <<~LIQUID
      {% highlight_list %}
        <strong>Always:</strong> Yes
        {% if member.phone %}<strong>Phone:</strong> {{ member.phone }}{% endif %}
      {% endhighlight_list %}
    LIQUID

    converted_cond = converter.convert_html(inline_cond, kind: :mail_template, identifier: "cond", locale: "en")
    assert_includes converted_cond, "{% if member.phone %}<li><strong>Phone:</strong> {{ member.phone }}</li>{% endif %}"
    assert_not_includes converted_cond, "<li>{% if member.phone %}"
    assert Liquid::Template.parse(converted_cond)
  end

  test "downloads remote mail_template images into Active Storage attachments preserving alt and width" do
    url = "https://cdn.example.org/content/v1/abc123/Bildschirmfoto+2024-03-24+um+21.01.23.png?format=2500w"
    png_bytes = file_fixture("logo.png").binread
    stub_request(:get, url).to_return(
      status: 200,
      body: png_bytes,
      headers: { "Content-Type" => "image/png" }
    )

    converter = Liquid::TemplateConverter.new(dry_run: false)
    raw = %(<p>Hallo {{ member.name }}</p><p><img src="#{url}" alt="Farm banner" width="400"></p>)

    converted = assert_difference "ActiveStorage::Blob.count", 1 do
      converter.convert_html(raw, kind: :mail_template, tenant: "acme", identifier: "member_activated", locale: "de")
    end

    blob = ActiveStorage::Blob.last
    assert_equal "Bildschirmfoto 2024-03-24 um 21.01.23.png", blob.filename.to_s
    assert_equal "image/png", blob.content_type
    assert_includes converted, "<action-text-attachment"
    assert_includes converted, %(sgid="#{blob.attachable_sgid}")
    assert_includes converted, 'alt="Farm banner"'
    assert_includes converted, 'width="400"'
    assert_not_includes converted, "cdn.example.org"
    assert_equal [ :converted_remote_image ], converter.result.outliers.map { |o| o[:kind] }
  end

  test "follows redirects and gracefully falls back on unreachable, non-image, or oversized remote images" do
    png_bytes = file_fixture("logo.png").binread
    stub_request(:get, "https://example.org/redirect.png")
      .to_return(status: 302, headers: { "Location" => "https://cdn.example.org/final.png" })
    stub_request(:get, "https://cdn.example.org/final.png")
      .to_return(status: 200, body: png_bytes, headers: { "Content-Type" => "image/png" })
    stub_request(:get, "https://example.org/timeout.png").to_timeout
    stub_request(:get, "https://example.org/page.html")
      .to_return(status: 200, body: "<html>nope</html>", headers: { "Content-Type" => "text/html" })
    stub_request(:get, "https://example.org/huge.png")
      .to_return(
        status: 200,
        body: png_bytes,
        headers: {
          "Content-Type" => "image/png",
          "Content-Length" => (Liquid::TemplateConverter::MAX_REMOTE_IMAGE_BYTES + 1).to_s
        }
      )

    converter = Liquid::TemplateConverter.new(dry_run: false)
    raw = <<~HTML
      <p><img src="https://example.org/redirect.png" alt="ok"></p>
      <p><img src="https://example.org/timeout.png" alt="slow"></p>
      <p><img src="https://example.org/page.html" alt="html"></p>
      <p><img src="https://example.org/huge.png" alt="big"></p>
    HTML

    converted = assert_difference "ActiveStorage::Blob.count", 1 do
      converter.convert_html(raw, kind: :mail_template, identifier: "member_activated", locale: "en")
    end

    assert_includes converted, "<action-text-attachment"
    assert_includes converted, 'alt="ok"'
    assert_includes converted, "https://example.org/timeout.png"
    assert_includes converted, "https://example.org/page.html"
    assert_includes converted, "https://example.org/huge.png"
    assert_equal 3, converter.result.outliers.count { |o| o[:kind] == :remote_image_failed }
  end

  test "dry_run does not persist changes and live run is idempotent on ActionText mail templates" do
    template = mail_templates(:member_activated)
    rich_text = ActionText::RichText.find_or_create_by!(record: template, name: "content_en")
    rich_text.update_column(:body, "<p><b>Hi</b> {{ member.name }}</p>")

    dry = Liquid::TemplateConverter.convert_current_tenant!(dry_run: true)
    assert_operator dry.changed_records, :>=, 1
    assert_includes template.reload.content_en.body.to_html, "<b>Hi</b>"

    live = Liquid::TemplateConverter.convert_current_tenant!(dry_run: false)
    assert_operator live.changed_records, :>=, 1
    assert_includes template.reload.content_en.body.to_html, "<strong>Hi</strong>"

    second = Liquid::TemplateConverter.convert_current_tenant!(dry_run: false)
    assert_equal 0, second.changed_records
  end

  test "migrates legacy mail_templates contents column into ActionText without backfilling missing locales" do
    template = mail_templates(:member_activated)
    ActionText::RichText.where(record: template).delete_all
    url = "https://example.org/migrated.png"
    stub_request(:get, url).to_return(
      status: 200,
      body: file_fixture("logo.png").binread,
      headers: { "Content-Type" => "image/png" }
    )

    legacy_rows = [
      {
        "id" => template.id,
        "title" => template.title,
        "contents" => {
          "en" => %(<p><b>Only EN</b></p><p><img src="#{url}" alt="Farm" width="250"></p>)
        }.to_json
      }
    ]

    conn = MailTemplate.connection
    orig_select_all = conn.method(:select_all)
    selective_select = ->(arel, *args, **kwargs) {
      arel.to_s.include?("FROM mail_templates") ? legacy_rows : orig_select_all.call(arel, *args, **kwargs)
    }

    conn.stub(:column_exists?, ->(table, col) { table == :mail_templates && col == :contents }) do
      conn.stub(:select_all, selective_select) do
        Liquid::TemplateConverter.convert_current_tenant!(dry_run: false)
      end
    end

    rich_texts = ActionText::RichText.where(record: template)
    assert_equal [ "content_en" ], rich_texts.pluck(:name)
    html = rich_texts.first.body.to_html
    assert_includes html, "<p><strong>Only EN</strong></p>"
    assert_includes html, "<action-text-attachment"
    assert_includes html, 'url="/rails/active_storage/blobs/redirect/'
    assert_includes html, 'alt="Farm"'
    assert_includes html, 'width="250"'
    assert_equal 1, rich_texts.first.embeds.count
    assert_equal ActiveStorage::Blob.service.name.to_s, rich_texts.first.embeds.first.blob.service_name
  end

  test "migrates legacy newsletter_templates contents into Newsletter::Template::Block rows with remote images and static fallback" do
    template = newsletter_templates(:simple)
    template.template_blocks.destroy_all
    url = "https://cdn.example.org/nl-banner.png"
    stub_request(:get, url).to_return(
      status: 200,
      body: file_fixture("logo.png").binread,
      headers: { "Content-Type" => "image/png" }
    )

    unsplit_template = newsletter_templates(:dual)
    unsplit_template.template_blocks.destroy_all

    legacy_rows = [
      {
        "id" => template.id,
        "contents" => {
          "en" => <<~LIQUID
            <p>Header <img src="#{url}" alt="Banner" width="500"></p>
            {% content id: "intro", title: "News", public: true %}
              <p><b>Default</b></p>
            {% endcontent %}
            <p>Mid static</p>
            {% content id: "events" %}{% endcontent %}
            <p>Footer</p>
          LIQUID
        }.to_json
      },
      {
        "id" => unsplit_template.id,
        "contents" => {
          "en" => '<table><tr><td>{% content id: "wrapped" %}{% endcontent %}</td></tr></table>'
        }.to_json
      }
    ]

    conn = Newsletter::Template.connection
    orig_select_all = conn.method(:select_all)
    selective_select = ->(arel, *args, **kwargs) {
      arel.to_s.include?("FROM newsletter_templates") ? legacy_rows : orig_select_all.call(arel, *args, **kwargs)
    }

    result = conn.stub(:column_exists?, ->(table, col) { table == :newsletter_templates && col == :contents }) do
      conn.stub(:select_all, selective_select) do
        Liquid::TemplateConverter.convert_current_tenant!(dry_run: false)
      end
    end

    template.reload
    assert_equal %w[header body body body footer], template.ordered_blocks.map(&:role)
    assert_includes template.header_block.content_en.body.to_html, "<action-text-attachment"
    assert_includes template.header_block.content_en.body.to_html, 'alt="Banner"'
    assert_includes template.header_block.content_en.body.to_html, 'width="500"'
    assert_equal %w[intro events], template.content_block_ids
    assert_equal %w[intro], template.public_content_block_ids
    assert_includes template.editable_blocks.first.content_en.body.to_html, "<strong>Default</strong>"
    assert_nil template.editable_blocks.second.rich_text_content_en
    assert_includes template.body_blocks.second.content_en.body.to_html, "<p>Mid static</p>"
    assert_includes template.footer_block.content_en.body.to_html, "<p>Footer</p>"

    unsplit_template.reload
    assert_equal 1, unsplit_template.ordered_blocks.size
    assert unsplit_template.ordered_blocks.first.static?
    assert_includes result.outliers.map { |o| o[:kind] }, :newsletter_template_static_fallback
  end

  test "unclosed inline <p> settles in a single pass and is idempotent on re-run" do
    converter = Liquid::TemplateConverter.new(dry_run: true)
    raw = "<p>First line. <p> Second line!\n<p></p>\n"
    converted = converter.convert_html(raw, kind: :mail_template)
    assert_equal "<p>First line.</p><p> Second line!</p>", converted

    stored = ActionText::Content.new(converted)
    reconverted = converter.convert_html(stored.to_editor_html, kind: :mail_template)
    assert_equal stored.to_html, ActionText::Content.new(reconverted).to_html
  end

  test "blocks private, loopback, and metadata IPs during remote image download including after redirects" do
    converter = Liquid::TemplateConverter.new(dry_run: false)

    [
      "http://127.0.0.1/secret.png",
      "http://169.254.169.254/latest/meta-data",
      "http://localhost/local.png"
    ].each do |blocked_url|
      raw = %(<p><img src="#{blocked_url}" alt="Blocked"></p>)
      converted = converter.convert_html(raw, kind: :mail_template, identifier: "member_activated", locale: "en")
      assert_includes converted, blocked_url
      assert_not_includes converted, "<action-text-attachment"
    end

    stub_request(:get, "https://cdn.example.org/redirect-to-private.png")
      .to_return(status: 302, headers: { "Location" => "http://10.0.0.1/internal.png" })

    redirected = converter.convert_html(
      '<p><img src="https://cdn.example.org/redirect-to-private.png" alt="Redirected"></p>',
      kind: :mail_template,
      identifier: "member_activated",
      locale: "en"
    )
    assert_includes redirected, "redirect-to-private.png"
    assert_not_includes redirected, "<action-text-attachment"
    assert_equal 4, converter.result.outliers.count { |o| o[:kind] == :remote_image_failed }
  end

  test "normalizes non-image extensions for remote images and rewrites multiple tablerow blocks" do
    url = "https://cdn.example.org/image.php"
    stub_request(:get, url).to_return(
      status: 200,
      body: file_fixture("logo.png").binread,
      headers: { "Content-Type" => "image/png" }
    )
    converter = Liquid::TemplateConverter.new(dry_run: false)
    converted = converter.convert_html(%(<p><img src="#{url}"></p>), kind: :mail_template, identifier: "test", locale: "en")
    assert_includes converted, 'filename="image.php.png"'

    multi_table = <<~LIQUID
      {% capture data1 %}
      A;B
      1;2
      {% endcapture %}
      {% assign rows1 = data1 | split: "\n" %}
      {% tablerow r in rows1 %}{{ r }}{% endtablerow %}
      {% capture data2 %}
      C;D
      3;4
      {% endcapture %}
      {% assign rows2 = data2 | split: "\n" %}
      {% tablerow r in rows2 %}{{ r }}{% endtablerow %}
    LIQUID
    rewritten = converter.convert_html(multi_table, kind: :newsletter_template, identifier: 9, locale: "en")
    assert_not_includes rewritten, "tablerow"
    assert_includes rewritten, "<th>A</th><th>B</th>"
    assert_includes rewritten, "<th>C</th><th>D</th>"
  end

  test "recovers from a partial newsletter block split on retry before contents column is dropped" do
    template = newsletter_templates(:simple)
    template.template_blocks.destroy_all
    # Simulate an interrupted prior run that left only 1 partial block
    Newsletter::Template::Block.create!(newsletter_template_id: template.id, role: "body", position: 0, block_id: "intro")

    legacy_rows = [
      {
        "id" => template.id,
        "contents" => {
          "en" => <<~LIQUID
            <p>Header</p>
            {% content id: "intro" %}<p>Hi</p>{% endcontent %}
            {% content id: "events" %}<p>Soon</p>{% endcontent %}
            <p>Footer</p>
          LIQUID
        }.to_json
      }
    ]

    conn = Newsletter::Template.connection
    orig_select_all = conn.method(:select_all)
    selective_select = ->(arel, *args, **kwargs) {
      arel.to_s.include?("FROM newsletter_templates") ? legacy_rows : orig_select_all.call(arel, *args, **kwargs)
    }

    conn.stub(:column_exists?, ->(table, col) { table == :newsletter_templates && col == :contents }) do
      conn.stub(:select_all, selective_select) do
        Liquid::TemplateConverter.convert_current_tenant!(dry_run: false)
      end
    end

    template.reload
    assert_equal %w[header body body footer], template.ordered_blocks.map(&:role)
    assert_equal %w[intro events], template.content_block_ids
  end
end
