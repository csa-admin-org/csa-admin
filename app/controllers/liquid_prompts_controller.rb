# frozen_string_literal: true

class LiquidPromptsController < ApplicationController
  before_action :authenticate_admin!

  layout false

  def show
    @context = params[:context] == "tag" ? :tag : :output
    @catalog = build_catalog
    return head(:not_found) unless @catalog

    @variables = @context == :tag ? @catalog.tag_variables : @catalog.output_variables
    @include_blocks = @context == :output && params[:blocks] == "true"
  end

  private

  def build_catalog
    case params[:surface]
    when "mail_template"
      return unless MailTemplate::TITLES.include?(params[:title].to_s)

      Liquid::VariableCatalog.for_mail_template(params[:title])
    when "newsletter_template"
      Liquid::VariableCatalog.for_newsletter_template
    when "newsletter_block"
      Liquid::VariableCatalog.for_newsletter_block(public_only: params[:public] == "true")
    end
  end
end
