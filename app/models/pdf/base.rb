# frozen_string_literal: true

module PDF
  class Base
    VIEW_PATHS = [ Rails.root.join("app/views") ].freeze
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
      bytes =
        if variant.processed?
          download_variant_bytes(variant) || regenerate_variant_bytes(attachment, transformations, variant)
        else
          process_variant_bytes(variant)
        end
      bytes_data_uri(bytes, content_type: variant.content_type || "image/png")
    end

    def download_variant_bytes(variant)
      variant.download
    rescue ActiveStorage::FileNotFoundError
      nil
    end

    def regenerate_variant_bytes(attachment, transformations, variant)
      variant.destroy
      variant.blob.variant_records.reset
      process_variant_bytes(attachment.variant(transformations))
    end

    def process_variant_bytes(variant)
      if ActiveStorage::Record.connection.current_transaction.joinable?
        transform_variant_bytes(variant)
      else
        variant.processed.download
      end
    end

    def transform_variant_bytes(variant)
      bytes =
        variant.blob.open do |input|
          variant.variation.transform(input) do |output|
            output.binmode
            output.rewind
            output.read
          end
        end

      ActiveStorage::Record.connection.current_transaction.after_commit do
        ActiveStorage::TransformJob.perform_later(variant.blob, variant.variation.transformations)
      end

      bytes
    end

    def asset_data_uri(path, content_type:)
      bytes_data_uri(File.binread(path), content_type: content_type)
    end

    def bytes_data_uri(bytes, content_type:)
      "data:#{content_type};base64,#{[ bytes ].pack("m0")}"
    end
  end
end
