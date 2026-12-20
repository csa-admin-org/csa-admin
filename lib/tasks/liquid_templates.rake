# frozen_string_literal: true

namespace :liquid_templates do
  desc "Convert stored mail and newsletter templates to canonical Lexxy-compatible Liquid HTML (set DRY_RUN=1 to preview)"
  task convert: :environment do
    dry_run = ENV["DRY_RUN"].present? && ENV["DRY_RUN"] != "0"
    result = Liquid::TemplateConverter.convert_all!(dry_run: dry_run, io: $stdout)
    abort("Conversion encountered #{result.errors.size} Liquid error(s)") if result.errors.any?
  end
end
