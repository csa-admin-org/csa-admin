# frozen_string_literal: true

module Templatable
  extend ActiveSupport::Concern

  private

  def template_mail(member, from: nil, to: nil, stream: "outbound", tag: nil, headers: {}, **data)
    tag ||= params[:template]&.tag
    render_template(member, **data) do |subject, content|
      # params[:to] from ProcessJob takes precedence (per-recipient dispatch)
      recipient = params[:to] || Array(to).first || member.try(:active_emails)&.first

      content_mail(content, **{
        from: from,
        to: recipient,
        subject: sanitize_html(subject),
        message_stream: stream,
        tag: tag
      }.merge(headers).compact)
    end
  end

  def render_template(member, **data)
    locale = params[:locale] || member.language
    I18n.with_locale(locale) do
      set_data(data)
      yield render_subjet, render_content
    end
  end

  def set_data(data)
    @data = data.dup
    @template = params[:template]
    @data["organization"] = Liquid::OrganizationDrop.new(Current.org)
    preview_data =
      if @frozen_template_contents
        params[:use_preview_data] ? @template&.liquid_data_preview : nil
      else
        @template&.liquid_data_preview
      end
    @data.merge!(preview_data) if preview_data
    @data["subject"] = data["subject"] || @data["subject"] || @template&.subject
    set_template_content_blocks_data
  end

  def set_template_content_blocks_data
    return unless blocks = params.delete(:blocks)

    blocks.each do |b|
      content =
        if b.content_as_plain_text.present?
          render_rich_text_liquid(b.public_send("content_#{I18n.locale}"))
        else
          ""
        end
      @data[b.data_name] = Liquid::Template.parse(content).render(**@data)
    end
  end

  def render_subjet
    Liquid::Template.parse(@data["subject"]).render(**@data)
  end

  def render_content
    if @frozen_template_contents
      raw = @frozen_template_contents[I18n.locale.to_s] || @frozen_template_contents.values.first.to_s
      Liquid::Template.parse(raw).render(**@data)
    elsif @template.is_a?(Newsletter::Template)
      render_newsletter_template_blocks(@template)
    elsif @template.is_a?(TranslatedRichTexts)
      content = render_rich_text_liquid(@template.public_send("content_#{I18n.locale}"))
      Liquid::Template.parse(content).render(**@data)
    else
      Liquid::Template.parse(@template.content).render(**@data)
    end
  end

  def render_newsletter_template_blocks(template)
    locale = I18n.locale.to_s
    @template_preview = ActiveModel::Type::Boolean.new.cast(params[:template_preview])
    template.ordered_blocks.filter_map { |block|
      if block.editable?
        body =
          if block.block_id.present? && @data.key?("#{block.block_id}_content")
            @data["#{block.block_id}_content"].to_s.strip
          else
            raw = render_rich_text_liquid(block.public_send("content_#{locale}"))
            Liquid::Template.parse(raw).render(**@data).strip
          end
        if @template_preview
          render_newsletter_template_preview_block(block, locale: locale, body: body)
        else
          next if body.blank?

          title = block.title(locale).to_s.strip
          heading = title.present? ? %(<h2 class="content_title">#{ERB::Util.html_escape(title)}</h2>) : ""
          <<~HTML
            <div class="content-block" id="#{block.block_id}">
              #{heading}
              #{body}
            </div>
          HTML
        end
      else
        raw = render_rich_text_liquid(block.public_send("content_#{locale}"))
        next if raw.blank?

        Liquid::Template.parse(raw).render(**@data)
      end
    }.join("\n\n")
  end

  def render_newsletter_template_preview_block(block, locale:, body:)
    escaped_id = ERB::Util.html_escape(block.block_id.to_s)
    id_attr = escaped_id.present? ? %( id="#{escaped_id}") : ""
    badge = escaped_id.present? ? %(<span class="content-block__badge">##{escaped_id}</span>) : ""
    title = block.title(locale).to_s.strip
    heading = title.present? ? %(<h2 class="content_title">#{ERB::Util.html_escape(title)}</h2>) : ""
    has_content = body.present? && (sanitize_html(body).strip.present? || body.match?(/<(?:img|hr|table)\b/i))
    inner =
      if has_content
        body
      else
        placeholder = ERB::Util.html_escape(I18n.t("newsletters.template.editable_block_placeholder"))
        %(<p class="content-block__placeholder">#{placeholder}</p>)
      end
    <<~HTML
      <div class="content-block content-block--preview"#{id_attr}>
        #{badge}
        #{heading}
        #{inner}
      </div>
    HTML
  end

  def render_rich_text_liquid(rich_text)
    return "" unless rich_text&.body

    rendered = view_context.render_action_text_content(rich_text.body)
    Liquid::HtmlNormalizer.normalize(%(<div class="rich-text">#{rendered}</div>))
  end

  def sanitize_html(string)
    ActionView::Base.full_sanitizer.sanitize(string)
  end
end
