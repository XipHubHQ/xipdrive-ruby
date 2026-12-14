# frozen_string_literal: true

module XipDriveSdk
  # A part's upload address lets whoever holds it write to the file, so inspect and to_s, which p,
  # pp and puts use, print it as *. to_hash and to_json keep it, and so does a logger that writes
  # JSON. You read it from its own attribute.
  module Unprinted
    def inspect
      "#<#{self.class.name} #{Unprinted.hidden(to_hash)}>"
    end

    alias to_s inspect

    # Without this, Ruby's JSON would write what to_s gives, and the address would be lost.
    def to_json(*args)
      to_hash.to_json(*args)
    end

    def self.hidden(value)
      case value
      when Hash then value.to_h { |name, held| [name, name.to_s == 'url' ? '*' : hidden(held)] }
      when Array then value.map { |held| hidden(held) }
      else value
      end
    end
  end

  [Upload, UploadPartsInner, UploadPartUrls, UploadPartUrlsPartsInner].each { |model| model.prepend(Unprinted) }

  private_constant :Unprinted
end
