# frozen_string_literal: true

module PDF
  class Base
    VIEW_PATHS = [ Rails.root.join("app/views") ].freeze
    STALE_VARIANT_AGE = 5.minutes
    TEST_LOGO_PNG = Base64.decode64(
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="
    ).freeze

    class ViewContext < ActionView::Base.with_empty_template_cache
      include PDFHelper
    end

    def content_type
      "application/pdf"
    end

    def render
      Sghtmltopdf.render(render_html, **render_options)
    end

    def render_file(path)
      Sghtmltopdf.render_to_file(render_html, path.to_s, **render_options)
    end

    def render_html
      ViewContext
        .with_view_paths(VIEW_PATHS, layout_assigns.merge(view_assigns))
        .render(template: template_path, layout: "layouts/pdf")
    end

    private

    def template_path
      raise NotImplementedError
    end

    def stylesheets
      []
    end

    def view_assigns
      {}
    end

    def title
      nil
    end

    def creation_date
      Time.current
    end

    def layout_assigns
      {
        title: title,
        stylesheets: Array(stylesheets)
      }
    end

    def render_options
      {
        title: title,
        author: Current.org.name,
        creator: Current.org.name,
        creation_date: creation_date
      }.compact
    end

    def org_logo_data_uri
      @org_logo_data_uri ||=
        if Rails.env.test? && Thread.current[:render_pdf_images] != true
          bytes_data_uri(TEST_LOGO_PNG, content_type: "image/png")
        elsif Current.org.logo.attached?
          variant_data_uri(Current.org.logo, :pdf)
        else
          asset_data_uri(Rails.root.join("app/assets/images/logo.png"), content_type: "image/png")
        end
    end

    def variant_data_uri(attachment, transformations)
      variant = attachment.variant(transformations)
      bytes = variant_bytes(variant)
      bytes_data_uri(bytes, content_type: variant.content_type || "image/png")
    end

    def variant_bytes(variant)
      if variant.processed?
        download_or_transform_variant_bytes(variant)
      elsif ActiveStorage::Record.connection.current_transaction.joinable?
        bytes = transform_variant_bytes(variant)
        enqueue_variant_transform(variant)
        bytes
      else
        variant.processed
        download_or_transform_variant_bytes(variant)
      end
    end

    def download_or_transform_variant_bytes(variant)
      variant.download || raise(ActiveStorage::FileNotFoundError)
    rescue ActiveStorage::FileNotFoundError
      bytes = transform_variant_bytes(variant)
      regenerate_stale_variant(variant) if stale_variant?(variant)
      bytes
    end

    def stale_variant?(variant)
      created_at = variant.image&.blob&.created_at
      created_at.nil? || created_at <= STALE_VARIANT_AGE.ago
    end

    def regenerate_stale_variant(variant)
      variant.destroy
      variant.blob.variant_records.reset
      enqueue_variant_transform(variant)
    end

    def transform_variant_bytes(variant)
      variant.blob.open do |input|
        variant.variation.transform(input) do |output|
          output.binmode
          output.rewind
          output.read
        end
      end
    end

    def enqueue_variant_transform(variant)
      if ActiveStorage::Record.connection.current_transaction.joinable?
        ActiveStorage::Record.connection.current_transaction.after_commit do
          ActiveStorage::TransformJob.perform_later(variant.blob, variant.variation.transformations)
        end
      else
        ActiveStorage::TransformJob.perform_later(variant.blob, variant.variation.transformations)
      end
    end

    def asset_data_uri(path, content_type:)
      bytes_data_uri(File.binread(path), content_type: content_type)
    end

    def bytes_data_uri(bytes, content_type:)
      "data:#{content_type};base64,#{[ bytes ].pack("m0")}"
    end
  end
end
