# frozen_string_literal: true

# How every ApiClient reads an answer, and what a failed call raises: the API's own refusal and the
# status, and nothing else of any answer.

require 'json'

module XipDriveSdk
  # What a call raises where it fails: the generator's, with the API's refusal read from its body.
  class ApiError
    # The API's refusal this error carries, whose error's code is the one to branch on; nil where it
    # carries none, as where no answer came.
    #
    # @return [XipDriveSdk::ErrorBody, nil]
    def refusal
      ApiError.refusal_in(response_body)
    end

    # The API's refusal a body reads as, by its schema, or nil.
    #
    # @api private
    def self.refusal_in(body)
      answer = JSON.parse(body.to_s.dup.force_encoding(Encoding::UTF_8))
      return nil unless answer.is_a?(Hash) && answer['error'].is_a?(Hash)

      refusal = ErrorBody.build_from_hash(answer)
      # A model's setters refuse a required member left out, but a list may hold what is no detail.
      refusal if refusal.error.details.all?
    rescue StandardError
      nil
    end
  end

  # What the SDK does in the generated ApiClient's place, whose reading would put a whole answer in
  # what it raises.
  module ReadsAnswers
    # A connection that can't be made safe is no answer either, and nothing it held goes on.
    def call_api(http_method, path, opts = {})
      super
    rescue Faraday::SSLError
      raise ApiError.new('Connection failed'), cause: nil
    end

    # The audit trail's JSON lines, as they came, and no other text; every other answer is a JSON
    # object. The generated code would give back nil, with no error, for an empty answer, null and
    # some others that are none.
    def deserialize(response, return_type)
      body = response.body.to_s
      if return_type == 'String'
        media_type = response.headers['Content-Type'].to_s.split(';').first.to_s.strip
        raise TypeError unless media_type.casecmp?('application/x-ndjson')

        return body.dup.force_encoding(Encoding::UTF_8)
      end
      raise TypeError unless body.lstrip.start_with?('{')

      super
    rescue StandardError
      # The errors of Ruby's JSON and Time quote what they read, and would go on as this one's cause.
      raise ApiError.new(code: response.status, message: 'The answer could not be read.'), cause: nil
    end

    private

    # An answer that isn't a success. A download's is the content's signed address, which the API
    # names in the Location of a 302; every other is raised.
    def answered_otherwise(response, opts)
      location = response.headers['Location'].to_s
      if response.status == 302 && opts[:operation] == :'XipDriveApi.get_file_content' && !location.empty?
        return location, response.status, response.headers
      end

      body = response.body.to_s
      raise ApiError.new(code: response.status, response_body: (body if ApiError.refusal_in(body)))
    end
  end

  ApiClient.prepend(ReadsAnswers)
  private_constant :ReadsAnswers
end
