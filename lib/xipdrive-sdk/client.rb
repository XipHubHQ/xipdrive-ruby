# frozen_string_literal: true

# The client your API key makes, over the generated code.

require 'uri'

module XipDriveSdk
  # Calls XipDrive's API. Every method of the API is a method of the client, named as the API's
  # document names it. Each request to the API carries your key as Authorization, and Xip-Version
  # with the version of the document. A call that makes something takes the Idempotency-Key you
  # make; the client makes up none. No redirect is followed.
  class Client < XipDriveApi
    # The seconds a call waits to connect, to send, and for each part of the answer, unless the
    # block sets another timeout.
    TIMEOUT_SECONDS = 90

    # Makes a client from your API key.
    #
    # @param api_key [String] your API key
    # @param base_url [String] where the API answers, https://api.xipdrive.com unless you name
    #   another: your key is sent to that address alone, over https, or over http on localhost
    # @yieldparam config [XipDriveSdk::Configuration] the client's own settings, before its first
    #   call
    # @raise [ArgumentError] if no key is given, a header can't carry it, or the base URL is not
    #   https
    def initialize(api_key, base_url: ORIGIN)
      raise ArgumentError, 'xipdrive: no API key' if !api_key.is_a?(String) || api_key.b.strip.empty?
      # A key is printable ASCII with no space, whole.
      unless api_key.b.match?(/\A[!-~]+\z/n)
        raise ArgumentError, 'xipdrive: the API key holds a space, a line break or a non-ASCII character'
      end

      address = address_of(base_url)
      config = Configuration.new
      config.timeout = TIMEOUT_SECONDS
      yield config if block_given?
      super(KeyedApiClient.new(config, address, bearing(api_key)))
    end

    private

    # Where a client calls, one slash at its end gone: https, or http on this machine, by its name
    # or a loopback address written out, so that no name is looked up.
    def address_of(base_url)
      address = parsed(base_url.to_s.delete_suffix('/'))
      host = address&.host.to_s
      local = host == 'localhost' || host == '[::1]' || host.match?(/\A127(\.[0-9]{1,3}){3}\z/)
      safe = !host.empty? && (address.scheme.casecmp?('https') || (local && address.scheme.casecmp?('http')))
      raise ArgumentError, 'xipdrive: the base URL is not https' unless safe

      address
    end

    def parsed(text)
      URI.parse(text)
    rescue URI::Error
      nil
    end

    # The one place the API key is kept: inside the function that puts it on a request. No variable
    # of the client holds it, so printing the client shows no key.
    def bearing(api_key)
      ->(headers) { headers['Authorization'] = "Bearer #{api_key}" }
    end
  end

  # Puts the key on a copy of a request's headers, for the API's address alone, and gives the
  # headers back before anything else reads them, so that no response, error or log holds the key.
  class Signer < Faraday::Middleware
    def initialize(app, address, sign)
      super(app)
      @address = address
      @sign = sign
    end

    def call(env)
      url = env.url
      unless [url.scheme, url.host, url.port] == [@address.scheme.downcase, @address.host, @address.port]
        return @app.call(env)
      end

      unsigned = env.request_headers
      begin
        env.request_headers = unsigned.dup
        @sign.call(env.request_headers)
        @app.call(env)
      ensure
        env.request_headers = unsigned
      end
    end
  end

  # The generated client, calling the client's address with the key and the version on each request.
  class KeyedApiClient < ApiClient
    def initialize(config, address, sign)
      # After the block of Client.new, so that its settings name no other address.
      config.scheme = address.scheme.downcase
      config.host = address.port == address.default_port ? address.host : "#{address.host}:#{address.port}"
      config.base_path = address.path
      config.server_index = nil
      super(config)
      default_headers['Xip-Version'] = API_VERSION
      @address = address
      @sign = sign
    end

    # Refuses, before anything is sent, a header value that is not printable ASCII: the Faraday
    # adapter that writes it is yours to choose, and one that checks nothing sends a line break as it
    # stands, which starts a second request, your API key with it. The error never quotes the value.
    def call_api(http_method, path, opts = {})
      default_headers.merge(opts[:header_params] || {}).each do |name, value|
        next if value.to_s.b.match?(/\A[ -~]*\z/n)

        raise ArgumentError, "xipdrive: the #{name} header holds a line break or a non-ASCII character"
      end
      super
    end

    def build_connection
      connection = super
      # Last, so that nothing before it, a logger of yours among them, sees the key.
      connection.builder.use(Signer, @address, @sign)
      connection
    end
  end

  private_constant :Signer, :KeyedApiClient
end
