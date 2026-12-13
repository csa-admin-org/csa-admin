# frozen_string_literal: true

# Variant generation raises CSAAdmin::UnprocessableUpload when a blob is labeled
# as an image but the bytes are not a format libvips can load (AppSignal #458).
# Preview/variant processing raises FileNotFoundError when the blob record
# exists but the object is missing from storage (AppSignal #370).
Rails.autoloaders.each do |loader|
  loader.on_load("ActiveStorage::Representations::BaseController") do |klass, _path|
    klass.class_eval do
      private

      def set_representation
        @representation = @blob.representation(params[:variation_key]).processed
      rescue ActiveSupport::MessageVerifier::InvalidSignature,
        ActiveStorage::FileNotFoundError,
        CSAAdmin::UnprocessableUpload
        head :not_found
      end
    end
  end
end
