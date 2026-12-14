# frozen_string_literal: true

# Stands in for XipDrive's API: it keeps each request a client sends, as it would go over the
# network, and answers with what the spec gives it, so that no spec reaches the network.
class StandIn
  KEY = 'xd_key_live_example'

  # A request as it reached the adapter. Its headers are read by name in any case.
  Sent = Struct.new(:method, :url, :headers, :body, :timeout, keyword_init: true)

  # Faraday's adapter that hands each request to the stand-in in place of the network.
  class Adapter < Faraday::Adapter
    def initialize(app, stand_in)
      super(app)
      @stand_in = stand_in
    end

    def call(env)
      super
      status, body, headers = @stand_in.take(env)
      save_response(env, status, body, { 'Content-Type' => 'application/json' }.merge(headers || {}))
    end
  end

  attr_reader :requests

  # One that answers every request with a status, a body, written as JSON where it is no text, and
  # headers.
  def self.answering(status, body, headers = {})
    text = body.is_a?(String) ? body : JSON.generate(body)
    new { |_sent| [status, text, headers] }
  end

  # Answers every request with what the block gives for it.
  def initialize(&answer)
    @answer = answer
    @requests = []
  end

  # A client's settings hold its adapter, and so the stand-in: printed, it shows none of what it
  # keeps, so that a spec reads what the client itself would show.
  def inspect
    '#<StandIn>'
  end

  def take(env)
    sent = Sent.new(
      method: env.method,
      url: env.url.to_s,
      headers: env.request_headers.dup,
      body: env.body,
      timeout: env.request.timeout
    )
    @requests << sent
    @answer.call(sent)
  end

  # A client whose every request comes here. The block is given its settings, where there is one.
  def client(key = KEY, base_url: XipDriveSdk::ORIGIN)
    XipDriveSdk::Client.new(key, base_url: base_url) do |config|
      config.configure_faraday_connection { |connection| connection.adapter(Adapter, self) }
      yield config if block_given?
    end
  end
end
