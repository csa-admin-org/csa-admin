# frozen_string_literal: true

# Variant generation raises CSAAdmin::UnprocessableUpload when a blob is labeled
# as an image but the bytes are not a format libvips can load (AppSignal #458).
Rails.autoloaders.each do |loader|
  loader.on_load("ActiveStorage::Representations::BaseController") do |klass, _path|
    klass.rescue_from(CSAAdmin::UnprocessableUpload) { head :not_found }
  end
end
