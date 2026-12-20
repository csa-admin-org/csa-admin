# frozen_string_literal: true

require "test_helper"

class MailPreviewsControllerTest < ActionDispatch::IntegrationTest
  setup do
    travel_to "2024-01-01"
    host! "admin.acme.test"
  end

  test "mail template preview is forbidden for read-only admin" do
    login admins(:external)

    post preview_mail_templates_path, params: {
      mail_template: { title: "member_activated", subject_en: "Hello" }
    }

    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
  end

  test "mail template preview is forbidden for newsletter writer" do
    admins(:external).permission.update!(rights: { newsletter: :write })
    login admins(:external)

    post preview_mail_templates_path, params: {
      mail_template: { title: "member_activated", subject_en: "Hello" }
    }

    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
  end

  test "mail template preview is allowed for superadmin" do
    mail_templates(:member_activated)
    login admins(:super)

    post preview_mail_templates_path, params: {
      mail_template: { title: "member_activated", subject_en: "Hello {{ member.name }}" }
    }

    assert_response :success
    assert_includes response.parsed_body.dig("previews", "en"), "Hello Jane Doe"
  end

  test "newsletter preview is forbidden for read-only admin" do
    login admins(:external)

    post preview_newsletters_path, params: {
      newsletter: {
        newsletter_template_id: newsletter_templates(:simple).id,
        subject_en: "Hello"
      }
    }

    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
  end

  test "newsletter preview is allowed for newsletter writer" do
    admins(:external).permission.update!(rights: { newsletter: :write })
    login admins(:external)

    post preview_newsletters_path, params: {
      newsletter: {
        newsletter_template_id: newsletter_templates(:simple).id,
        subject_en: "Hello {{ member.name }}"
      }
    }

    assert_response :success
    assert_includes response.parsed_body.dig("previews", "en"), "Hello Jane Doe"
  end

  test "newsletter template preview is forbidden for read-only admin" do
    login admins(:external)

    post preview_newsletter_templates_path, params: {
      newsletter_template: {
        title_en: "Test",
        header_block_attributes: { role: "header", content_en: "<p>Hello {{ member.name }}</p>" }
      }
    }

    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
  end

  test "newsletter template preview is allowed for newsletter writer" do
    admins(:external).permission.update!(rights: { newsletter: :write })
    login admins(:external)

    post preview_newsletter_templates_path, params: {
      newsletter_template: {
        title_en: "Test",
        header_block_attributes: { role: "header", content_en: "<p>Hello {{ member.name }}</p>" }
      }
    }

    assert_response :success
    assert_includes response.parsed_body.dig("previews", "en"), "Hello Jane Doe"
  end

  test "mail template preview and update decode lexxy liquid blocks" do
    template = mail_templates(:member_activated)
    login admins(:super)

    editor_html = '<p>Basket: {{ membership.basket_size.name }}</p><liquid-button data-url="member.page_url">Visit account</liquid-button>'

    post preview_mail_templates_path, params: {
      mail_template: {
        title: "member_activated",
        subject_en: "Welcome {{ member.name }}",
        content_en: editor_html
      }
    }

    assert_response :success
    preview_html = response.parsed_body.dig("previews", "en")
    assert_match(/Basket: (?:Small|Medium|Large) basket/, preview_html)
    assert_includes preview_html, "Visit account"
    assert_includes preview_html, "https://members.acme.test"

    patch mail_template_path(template), params: {
      mail_template: {
        title: "member_activated",
        subject_en: "Welcome {{ member.name }}",
        content_en: editor_html
      }
    }

    assert_redirected_to mail_template_path(template)
    template.reload
    assert_includes template.content_en.body.to_html, "{% button member.page_url %}"
    assert_not_includes template.content_en.body.to_html, "<liquid-button"
  end

  test "newsletter template preview and update save ordered blocks with lexxy blocks" do
    login admins(:super)
    template = newsletter_templates(:simple)
    existing_header = template.header_block
    existing_main = template.editable_blocks.first

    post preview_newsletter_templates_path, params: {
      newsletter_template: {
        title_en: "Structured Test",
        header_block_attributes: {
          id: existing_header.id,
          role: "header",
          content_en: "<liquid-highlight><p>Top banner</p></liquid-highlight>"
        },
        body_blocks_attributes: {
          "0" => {
            id: existing_main.id,
            role: "body",
            kind: "content",
            position: "0",
            block_id: "intro",
            title_en: "Intro",
            public_content: "1",
            content_en: "<p>Hello {{ member.name }}</p>"
          },
          "1" => {
            role: "body",
            kind: "freeform",
            position: "1",
            content_en: '<liquid-button data-url="member.page_url">Account</liquid-button>'
          }
        },
        footer_block_attributes: {
          role: "footer",
          content_en: "<p>Footer note</p>"
        }
      }
    }

    assert_response :success
    preview_html = response.parsed_body.dig("previews", "en")
    assert_includes preview_html, "Top banner"
    assert_includes preview_html, "Intro"
    assert_match(/Hello (?:Jane|John) Doe/, preview_html)
    assert_includes preview_html, "Account"
    assert_includes preview_html, "Footer note"

    patch newsletter_template_path(template), params: {
      newsletter_template: {
        title_en: "Structured Updated",
        header_block_attributes: {
          id: existing_header.id,
          role: "header",
          content_en: "<liquid-highlight><p>Top banner</p></liquid-highlight>"
        },
        body_blocks_attributes: {
          "0" => {
            id: existing_main.id,
            role: "body",
            kind: "content",
            position: "0",
            block_id: "intro",
            title_en: "Intro",
            public_content: "1",
            content_en: "<p>Hello {{ member.name }}</p>"
          },
          "1" => {
            role: "body",
            kind: "freeform",
            position: "1",
            content_en: '<liquid-button data-url="member.page_url">Account</liquid-button>'
          }
        },
        footer_block_attributes: {
          role: "footer",
          content_en: "<p>Footer note</p>"
        }
      }
    }

    assert_redirected_to newsletter_templates_path
    template.reload
    assert_equal "Structured Updated", template.title_en
    assert_includes template.header_block.content_en.body.to_html, "{% highlight %}"
    assert_equal %w[intro], template.content_block_ids
    assert_equal "Intro", template.editable_blocks.first.title_en
    assert template.editable_blocks.first.public_content?
    assert_includes template.body_blocks.second.content_en.body.to_html, "{% button member.page_url %}"
    assert_includes template.footer_block.content_en.body.to_html, "<p>Footer note</p>"
  end

  test "mail template preview renders uploaded image on same-origin active storage url while sent mail keeps members host" do
    template = mail_templates(:member_activated)
    login admins(:super)
    blob = ActiveStorage::Blob.create_and_upload!(
      io: file_fixture("logo.png").open,
      filename: "preview-photo.png",
      content_type: "image/png"
    )
    attachment = %(<action-text-attachment sgid="#{blob.attachable_sgid}" content-type="image/png" filename="preview-photo.png" alt="Farm Photo"></action-text-attachment>)

    post "http://admin.acme.test:19260/mail_templates/preview", params: {
      mail_template: {
        title: "member_activated",
        subject_en: "Welcome",
        content_en: "<p>Hello</p>#{attachment}"
      }
    }

    assert_response :success
    csp = response.headers["Content-Security-Policy"]
    assert_match(/img-src[^;]*blob:/, csp)
    assert_match(/img-src[^;]*http:/, csp)

    preview_html = response.parsed_body.dig("previews", "en")
    assert_not_includes preview_html, "<action-text-attachment"
    doc = Nokogiri::HTML5.parse(preview_html)
    img = doc.at_css('img[alt="Farm Photo"]')
    assert_not_nil img
    assert_match %r{\Ahttp://admin\.acme\.test:19260/rails/active_storage/representations/redirect/[^/]+/[^/]+/preview-photo\.png\z}, img["src"]
    assert_equal ActiveStorage::Blob.service.name.to_s, blob.service_name

    # Verify the rendered Active Storage representation URL is publicly accessible without admin auth
    uri = URI.parse(img["src"])
    reset!
    host! uri.host
    get uri.request_uri
    assert_response :redirect
    assert_includes response.location, "/rails/active_storage/disk/"

    # Verify actual sent emails still emit permanent public URLs on members_host
    travel_to "2024-01-01" do
      template.update!(content_en: "<p>Hello</p>#{attachment}")
      sent_html = MemberMailer.with(
        template: template,
        member: memberships(:jane).member
      ).activated_email.body.to_s
      sent_img = Nokogiri::HTML5.parse(sent_html).at_css('img[alt="Farm Photo"]')
      assert_not_nil sent_img
      assert_match %r{\Ahttps://members\.acme\.test/rails/active_storage/representations/redirect/[^/]+/[^/]+/preview-photo\.png\z}, sent_img["src"]
    end
  end

  test "newsletter template preview renders uploaded images in static and editable blocks on same-origin active storage urls" do
    login admins(:super)
    static_blob = ActiveStorage::Blob.create_and_upload!(
      io: file_fixture("logo.png").open,
      filename: "static-banner.png",
      content_type: "image/png"
    )
    editable_blob = ActiveStorage::Blob.create_and_upload!(
      io: file_fixture("logo.png").open,
      filename: "editable-photo.png",
      content_type: "image/png"
    )

    post "http://admin.acme.test:19260/newsletter_templates/preview", params: {
      newsletter_template: {
        title_en: "Image Template",
        body_blocks_attributes: {
          "0" => {
            role: "body",
            kind: "content",
            position: "0",
            block_id: "intro",
            content_en: %(<action-text-attachment sgid="#{editable_blob.attachable_sgid}" content-type="image/png" filename="editable-photo.png" alt="Editable Photo"></action-text-attachment>)
          }
        },
        footer_block_attributes: {
          role: "footer",
          content_en: %(<action-text-attachment sgid="#{static_blob.attachable_sgid}" content-type="image/png" filename="static-banner.png" alt="Static Banner"></action-text-attachment>)
        }
      }
    }

    assert_response :success
    preview_html = response.parsed_body.dig("previews", "en")
    assert_not_includes preview_html, "<action-text-attachment"
    doc = Nokogiri::HTML5.parse(preview_html)

    %w[Editable\ Photo Static\ Banner].each do |alt|
      img = doc.at_css(%(img[alt="#{alt}"]))
      assert_not_nil img, "Expected #{alt} <img> in preview"
      assert_match %r{\Ahttp://admin\.acme\.test:19260/rails/active_storage/representations/redirect/}, img["src"]
    end
  end

  test "newsletter preview renders uploaded image on same-origin active storage url on custom port" do
    login admins(:super)
    template = newsletter_templates(:simple)
    blob = ActiveStorage::Blob.create_and_upload!(
      io: file_fixture("logo.png").open,
      filename: "newsletter-photo.png",
      content_type: "image/png"
    )

    post "http://admin.acme.test:19260/newsletters/preview", params: {
      newsletter: {
        newsletter_template_id: template.id,
        subject_en: "Weekly News",
        blocks_attributes: {
          "0" => {
            block_id: template.editable_blocks.first.block_id,
            template_id: template.id,
            content_en: %(<p>News</p><action-text-attachment sgid="#{blob.attachable_sgid}" content-type="image/png" filename="newsletter-photo.png" alt="Newsletter Photo"></action-text-attachment>)
          }
        }
      }
    }

    assert_response :success
    preview_html = response.parsed_body.dig("previews", "en")
    doc = Nokogiri::HTML5.parse(preview_html)
    img = doc.at_css('img[alt="Newsletter Photo"]')
    assert_not_nil img
    assert_match %r{\Ahttp://admin\.acme\.test:19260/rails/active_storage/representations/redirect/[^/]+/[^/]+/newsletter-photo\.png\z}, img["src"]
  end

  test "mail template edit backfills relative active storage url for attachments missing url or from another host" do
    login admins(:super)
    template = mail_templates(:member_activated)
    blob = ActiveStorage::Blob.create_and_upload!(
      io: file_fixture("logo.png").open,
      filename: "migrated-foto.png",
      content_type: "image/png"
    )
    expected_path = Rails.application.routes.url_helpers.rails_service_blob_path(blob.signed_id, blob.filename)

    # Case 1: missing url attribute (e.g. legacy migrated attachment)
    template.update!(
      content_en: %(<p>Hi</p><action-text-attachment sgid="#{blob.attachable_sgid}" content-type="image/png" filename="migrated-foto.png" alt="FOTO"></action-text-attachment>)
    )
    get edit_mail_template_path(template)
    assert_response :success
    editor = Nokogiri::HTML5.parse(response.body).at_css('lexxy-editor[name="mail_template[content_en]"]')
    assert_includes editor["value"], %(url="#{expected_path}")

    # Case 2: absolute Active Storage url from another host gets normalized to relative path
    template.update!(
      content_en: %(<p>Hi</p><action-text-attachment sgid="#{blob.attachable_sgid}" url="https://admin.other.example#{expected_path}" content-type="image/png" filename="migrated-foto.png" alt="FOTO"></action-text-attachment>)
    )
    get edit_mail_template_path(template)
    assert_response :success
    editor = Nokogiri::HTML5.parse(response.body).at_css('lexxy-editor[name="mail_template[content_en]"]')
    assert_includes editor["value"], %(url="#{expected_path}")
    assert_not_includes editor["value"], "https://admin.other.example"
  end

  test "newsletter template update preserves marked_for_destruction body blocks on validation error" do
    login admins(:super)
    template = newsletter_templates(:dual)
    removed = template.editable_blocks.second
    kept = template.editable_blocks.first

    patch newsletter_template_path(template), params: {
      newsletter_template: {
        title_en: "",
        body_blocks_attributes: {
          "0" => { id: kept.id, kind: "content", position: "0", block_id: kept.block_id },
          "1" => { id: removed.id, _destroy: "1" }
        }
      }
    }

    assert_response :unprocessable_entity
    doc = Nokogiri::HTML5.parse(response.body)
    assert_not_nil doc.at_css(%(input[type="hidden"][name$="[id]"][value="#{removed.id}"]))
    assert_not_nil doc.at_css('input[type="hidden"][name$="[_destroy]"][value="1"]')
  end

  test "newsletter template edit and live preview show editable block boxes while newsletter preview omits them" do
    login admins(:super)
    template = newsletter_templates(:dual)

    get edit_newsletter_template_path(template)
    assert_response :success
    iframe = Nokogiri::HTML5.parse(response.body).at_css("iframe#mail_preview_en")
    assert_not_nil iframe
    edit_preview_doc = Nokogiri::HTML5.parse(iframe["srcdoc"])
    assert_not_nil edit_preview_doc.at_css(".content-block--preview#first")
    assert_equal "#first", edit_preview_doc.at_css(".content-block--preview#first .content-block__badge")&.text

    post preview_newsletter_templates_path, params: {
      newsletter_template: {
        title_en: "Preview Boxes",
        header_block_attributes: { role: "header", content_en: "<p>Header fixed</p>" },
        body_blocks_attributes: {
          "0" => {
            role: "body",
            kind: "content",
            position: "0",
            block_id: "intro",
            title_en: "Intro Title",
            content_en: "<p>Default copy</p>"
          },
          "1" => {
            role: "body",
            kind: "freeform",
            position: "1",
            content_en: "<p>Fixed middle</p>"
          },
          "2" => {
            role: "body",
            kind: "content",
            position: "2",
            block_id: "recipe",
            title_en: "Recipe",
            content_en: ""
          }
        }
      }
    }

    assert_response :success
    live_doc = Nokogiri::HTML5.parse(response.parsed_body.dig("previews", "en"))
    assert_equal 2, live_doc.css(".content-block--preview").size

    intro_box = live_doc.at_css(".content-block--preview#intro")
    assert_equal "#intro", intro_box.at_css(".content-block__badge")&.text
    assert_equal "Intro Title", intro_box.at_css("h2.content_title")&.text
    assert_includes intro_box.text, "Default copy"
    assert_nil intro_box.at_css(".content-block__placeholder")

    recipe_box = live_doc.at_css(".content-block--preview#recipe")
    assert_equal "#recipe", recipe_box.at_css(".content-block__badge")&.text
    assert_equal "Recipe", recipe_box.at_css("h2.content_title")&.text
    assert_not_nil recipe_box.at_css(".content-block__placeholder")

    post preview_newsletters_path, params: {
      newsletter: {
        newsletter_template_id: template.id,
        subject_en: "Regular Newsletter",
        blocks_attributes: {
          "0" => {
            block_id: template.editable_blocks.first.block_id,
            template_id: template.id,
            content_en: "<p>Actual newsletter text</p>"
          }
        }
      }
    }

    assert_response :success
    newsletter_preview_html = response.parsed_body.dig("previews", "en")
    assert_includes newsletter_preview_html, "Actual newsletter text"
    assert_not_includes newsletter_preview_html, "content-block--preview"
    assert_not_includes newsletter_preview_html, "content-block__badge"
    assert_not_includes newsletter_preview_html, "content-block__placeholder"
  end
end
