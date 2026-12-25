# frozen_string_literal: true

# The client: it starts only with a key a header can carry, sends its key to the API alone, keeps
# it out of everything printed or logged, follows no redirect, reads what the API answers, and
# answers a failure with one error, which keeps the API's refusal and the status and nothing else
# of an answer.

require 'test_helper'
require 'logger'
require 'pp'
require 'stringio'

class ClientTest < Minitest::Test
  ID = Answers::ID
  ELSEWHERE = Answers::ELSEWHERE
  REFUSAL = JSON.generate(Answers.refusal('authentication_failed'))

  def item_stand_in
    StandIn.answering(200, Answers.item)
  end

  def failure_of(&call)
    assert_raises(XipDriveSdk::ApiError, &call)
  end

  # Everything an error shows of itself.
  def shown(error)
    [error.message, error.to_s, error.inspect, error.pretty_inspect, error.full_message(highlight: false)].join
  end

  def test_the_client_refuses_to_start_without_a_key
    [nil, '', '  ', :key].each do |key|
      error = assert_raises(ArgumentError) { XipDriveSdk::Client.new(key) }

      assert_equal 'xipdrive: no API key', error.message
    end
  end

  def test_a_key_no_header_can_carry_is_refused_and_shown_nowhere
    ["example-key\n", 'example key', 'example-kéy', "a\tb"].each do |key|
      error = assert_raises(ArgumentError) { XipDriveSdk::Client.new(key) }

      assert_equal 'xipdrive: the API key holds a space, a line break or a non-ASCII character', error.message
      assert_nil error.cause
      refute_includes error.message, key
    end
  end

  def test_an_item_at_the_top_of_its_space_is_read
    stand_in = StandIn.answering(200, Answers.item('parent_id' => nil))

    assert_nil stand_in.client.get_item(ID).parent_id
  end

  def test_a_last_import_of_a_file_the_key_may_not_download_is_read
    set = {
      'id' => ID, 'name' => 'Rows', 'key_keyword_id' => ID, 'keyword_ids' => [ID], 'row_count' => 1,
      'last_import' => { 'at' => Answers::AT, 'item_id' => nil, 'row_count' => 1 }, 'importing' => false
    }
    stand_in = StandIn.answering(200, { 'data' => [set], 'has_more' => false,
                                        'next_cursor' => nil, 'previous_cursor' => nil })

    last = stand_in.client.list_autofill_sets.data.first.last_import

    assert_equal 1, last.row_count
    assert_nil last.item_id
  end

  def test_a_header_value_a_request_cannot_carry_is_refused_with_nothing_sent
    ["qz9k\r\nmore", "qz9k\n", "qz9k\u00e4"].each do |key|
      stand_in = StandIn.answering(201, '{}')

      error = assert_raises(ArgumentError, key.inspect) { stand_in.client.create_upload(key, {}) }

      assert_includes error.message, 'Idempotency-Key'
      refute_includes shown(error), 'qz9k'
      assert_empty stand_in.requests, key.inspect
    end
  end

  def test_a_base_url_that_is_not_https_is_refused
    [
      'http://api.xipdrive.com', 'ftp://api.xipdrive.com', 'http://localhost.example.com',
      'http://127.0.0.1.example.com', 'https:api.xipdrive.com', 'https:', 'http:', 'https:/items',
      'api.xipdrive.com', 'not an address', '', nil
    ].each do |address|
      error = assert_raises(ArgumentError, address.inspect) do
        XipDriveSdk::Client.new(StandIn::KEY, base_url: address)
      end

      assert_equal 'xipdrive: the base URL is not https', error.message, address.inspect
      assert_nil error.cause
    end
  end

  def test_the_client_calls_the_apis_own_address_unless_given_another_and_sends_the_key_there
    usual = item_stand_in

    usual.client.get_item(ID)

    assert_equal ["https://api.xipdrive.com/items/#{ID}"], usual.requests.map(&:url)
    {
      'https://api.example.com/' => 'https://api.example.com/items/',
      'https://api.example.com/v1' => 'https://api.example.com/v1/items/',
      'http://localhost:8080' => 'http://localhost:8080/items/',
      'http://127.0.0.1:3000' => 'http://127.0.0.1:3000/items/',
      'http://[::1]:3000' => 'http://[::1]:3000/items/'
    }.each do |address, expected|
      other = item_stand_in

      other.client(base_url: address).get_item(ID)

      assert_equal ["#{expected}#{ID}"], other.requests.map(&:url), address
      assert_equal "Bearer #{StandIn::KEY}", other.requests.first.headers['Authorization'], address
    end
  end

  def test_each_request_carries_the_key_the_version_and_the_sdks_name
    stand_in = item_stand_in

    stand_in.client.get_item(ID)

    headers = stand_in.requests.first.headers
    assert_equal "Bearer #{StandIn::KEY}", headers['Authorization']
    assert_equal XipDriveSdk::API_VERSION, headers['Xip-Version']
    assert_equal "xipdrive-ruby/#{XipDriveSdk::VERSION}", headers['User-Agent']
  end

  def test_the_settings_send_the_key_to_no_other_address
    stand_in = item_stand_in
    client = stand_in.client do |config|
      config.scheme = 'http'
      config.host = 'api.example.com'
      config.base_path = '/elsewhere'
      config.server_index = 1
    end

    client.get_item(ID)

    assert_equal ["https://api.xipdrive.com/items/#{ID}"], stand_in.requests.map(&:url)
  end

  def test_a_request_changed_to_another_address_goes_without_the_key
    %w[http://api.xipdrive.com https://api.xipdrive.com.example.com https://api.xipdrive.com:8443
       https://example.com].each do |address|
      stand_in = item_stand_in
      elsewhere = Class.new(Faraday::Middleware) do
        define_method(:call) do |env|
          env.url = URI.parse("#{address}/items")
          @app.call(env)
        end
      end

      stand_in.client { |config| config.use(elsewhere) }.get_item(ID)

      assert_nil stand_in.requests.first.headers['Authorization'], address
    end
  end

  def test_each_client_keeps_its_key_to_itself
    a = item_stand_in
    b = item_stand_in

    a.client('key-a').get_item(ID)
    b.client('key-b').get_item(ID)

    assert_equal 'Bearer key-a', a.requests.first.headers['Authorization']
    assert_equal 'Bearer key-b', b.requests.first.headers['Authorization']
  end

  def test_each_wait_of_a_call_is_90_seconds_unless_the_client_is_given_another_timeout
    usual = item_stand_in
    own = item_stand_in

    usual.client.get_item(ID)
    own.client { |config| config.timeout = 5 }.get_item(ID)

    assert_equal 90, usual.requests.first.timeout
    assert_equal 5, own.requests.first.timeout
  end

  def test_the_client_shows_no_key_when_printed
    client = item_stand_in.client('example-key')
    client.get_item(ID)

    [client, XipDriveSdk::Client.new('example-key')].each do |made|
      [made.inspect, made.pretty_inspect, made.api_client.inspect, made.api_client.config.inspect].each do |printed|
        refute_includes printed, 'example-key'
      end
    end
  end

  def test_a_logger_of_yours_never_sees_the_key
    log = StringIO.new
    stand_in = item_stand_in
    client = stand_in.client('example-key') do |config|
      config.configure_faraday_connection do |connection|
        connection.response(:logger, Logger.new(log), headers: true, bodies: true)
      end
    end

    client.get_item(ID)

    assert_equal 'Bearer example-key', stand_in.requests.first.headers['Authorization']
    assert_includes log.string, 'api.xipdrive.com'
    refute_includes log.string, 'example-key'
  end

  def test_a_redirect_is_not_followed
    stand_in = StandIn.answering(302, '', { 'Location' => 'https://api.example.com/items' })

    error = failure_of { stand_in.client.get_item(ID) }

    assert_equal 302, error.code
    assert_nil error.refusal
    assert_equal 1, stand_in.requests.size
  end

  def test_a_files_content_is_answered_as_the_address_its_redirect_names
    stand_in = StandIn.answering(302, '', { 'Location' => ELSEWHERE })

    address = stand_in.client.get_file_content(ID)

    assert_equal ELSEWHERE, address
    assert_equal ["https://api.xipdrive.com/files/#{ID}/content"], stand_in.requests.map(&:url)
  end

  def test_a_downloads_other_answers_are_errors_that_quote_nothing
    [200, 204, 301, 302, 307, 403, 500].each do |status|
      stand_in = StandIn.answering(status, ELSEWHERE)

      error = failure_of { stand_in.client.get_file_content(ID) }

      assert_equal status, error.code
      assert_nil error.response_body
      assert_nil error.response_headers
      assert_nil error.cause
      refute_includes shown(error), 'signature=example'
    end
  end

  def test_a_refusal_is_read_in_the_apis_words
    stand_in = StandIn.answering(401, REFUSAL)

    error = failure_of { stand_in.client('example-key').get_item(ID) }

    assert_equal 401, error.code
    assert_instance_of XipDriveSdk::ErrorBody, error.refusal
    assert_equal 'authentication_failed', error.refusal.error.code
    assert_equal ID, error.refusal.error.request_id
    assert_equal REFUSAL, error.response_body
    assert_nil error.response_headers
    refute_includes shown(error), 'example-key'
  end

  def test_an_answer_that_is_no_refusal_leaves_nothing_but_its_status
    bodies = [
      '', 'null', '[]', '{}', '<html>signature=example</html>', '{"message":"signature=example"}',
      '{"error":{"code":"signature=example"}}', REFUSAL.sub('"details":[]', '"details":[{}]'),
      REFUSAL.sub('"details":[]', '"details":["signature=example"]'), "#{REFUSAL} signature=example"
    ]
    [301, 307, 400, 401, 404, 429, 500, 502, 503].each do |status|
      bodies.each do |body|
        stand_in = StandIn.answering(status, body, { 'Location' => ELSEWHERE })

        error = failure_of { stand_in.client.get_item(ID) }

        assert_equal status, error.code, body
        assert_nil error.refusal, body
        assert_nil error.response_body, body
        assert_nil error.response_headers, body
        assert_nil error.cause, body
        refute_includes shown(error), 'signature=example', body
      end
    end
  end

  def test_a_call_that_gets_no_answer_raises_an_error_with_no_code_and_no_cause
    [Faraday::TimeoutError, Faraday::ConnectionFailed, Faraday::SSLError].each do |failure|
      stand_in = StandIn.new { |_sent| raise failure, 'signature=example' }

      error = failure_of { stand_in.client('example-key').get_item(ID) }

      assert_nil error.code
      assert_nil error.refusal
      assert_nil error.cause
      refute_includes shown(error), 'signature=example'
      refute_includes shown(error), 'example-key'
    end
  end

  def test_an_answer_that_cant_be_read_is_quoted_by_no_error
    trailed = "#{JSON.generate(Answers.item)} signature=example"
    no_time = JSON.generate(Answers.item('created_at' => 'signature=example'))
    ['<html>signature=example</html>', trailed, no_time, '', 'null', '"signature=example"'].each do |body|
      stand_in = StandIn.answering(200, body)

      error = failure_of { stand_in.client.get_item(ID) }

      assert_equal 200, error.code, body
      assert_includes error.message, 'The answer could not be read.', body
      assert_nil error.response_body, body
      assert_nil error.response_headers, body
      assert_nil error.cause, body
      refute_includes shown(error), 'signature=example', body
    end
  end

  def test_the_audit_trails_lines_are_answered_as_they_came
    lines = "{\"kind\":\"event\",\"seq\":41}\n{\"kind\":\"checkpoint\",\"seq\":41}\n"
    [lines, ''].each do |body|
      stand_in = StandIn.answering(200, body.b, { 'Content-Type' => 'application/x-ndjson' })

      answered = stand_in.client.list_audit_events(after: 40, limit: 500)

      assert_equal body, answered
      assert_equal Encoding::UTF_8, answered.encoding
    end
  end

  def test_an_answer_that_is_no_audit_trail_is_quoted_by_no_error
    stand_in = StandIn.answering(200, '<html>signature=example</html>', { 'Content-Type' => 'text/html' })

    error = failure_of { stand_in.client.list_audit_events(after: 40, limit: 500) }

    assert_includes error.message, 'The answer could not be read.'
    assert_nil error.response_body
    refute_includes shown(error), 'signature=example'
  end

  def test_an_answer_that_gains_a_member_and_a_value_is_read
    changed = { 'type' => 'shortcut', 'scan' => 'quarantined', 'colour' => 'red' }
    stand_in = StandIn.answering(200, Answers.item(changed))

    item = stand_in.client.get_item(ID)

    assert_equal 'shortcut', item.type
    assert_equal 'quarantined', item.scan
  end

  def test_a_size_past_thirty_two_bits_is_read_and_sent
    size = 5_000_000_000
    item = StandIn.answering(200, Answers.item('size_bytes' => size))
    opened = StandIn.answering(201, Answers.upload('size_bytes' => size, 'parts' => []))

    assert_equal size, item.client.get_item(ID).size_bytes
    upload = opened.client.create_file_upload('open-1', XipDriveSdk::CreateUpload.new(size_bytes: size))

    assert_equal size, upload.size_bytes
    assert_equal size, JSON.parse(opened.requests.first.body)['size_bytes']
  end

  def test_an_event_of_a_type_the_sdk_was_made_before_is_read_with_its_data
    event = { 'id' => ID, 'type' => 'file.signed', 'api_version' => XipDriveSdk::API_VERSION,
              'created_at' => Answers::AT, 'data' => { 'file_id' => ID } }
    stand_in = StandIn.answering(200, event)

    read = stand_in.client.get_event(ID)

    assert_equal 'file.signed', read.type
    assert_equal({ file_id: ID }, read.data)
  end

  def test_a_keyword_of_every_kind_is_read_and_of_one_the_sdk_was_made_before
    keywords = [
      { 'id' => ID, 'name' => 'Amount', 'kind' => 'money', 'currency' => 'USD' },
      { 'id' => ID, 'name' => 'State', 'kind' => 'list', 'options' => [{ 'id' => ID, 'name' => 'Open' }] },
      { 'id' => ID, 'name' => 'Stars', 'kind' => 'rating' }
    ]
    stand_in = StandIn.answering(200, { 'data' => keywords, 'has_more' => false, 'next_cursor' => nil,
                                        'previous_cursor' => nil })

    read = stand_in.client.list_keywords.data

    assert_equal 'USD', read[0].currency
    assert_equal 'Open', read[1].options[0].name
    assert_equal 'rating', read[2].kind
  end

  def test_a_files_keyword_is_its_value_or_its_mask
    values = [
      { 'keyword_id' => ID, 'name' => 'Amount', 'kind' => 'money',
        'value' => { 'amount_minor' => 1250, 'currency' => 'USD' } },
      { 'keyword_id' => ID, 'name' => 'Account', 'kind' => 'text', 'masked' => '0001' }
    ]
    stand_in = StandIn.answering(200, { 'values' => values })

    read = stand_in.client.get_file_keywords(ID).values

    assert_equal({ amount_minor: 1250, currency: 'USD' }, read[0].value)
    assert_equal '0001', read[1].masked
    assert_nil read[1].value
  end

  def test_a_keywords_value_is_sent_as_it_is_given
    stand_in = StandIn.answering(200, { 'values' => [] })
    given = ['AC0001', 12, { 'amount_minor' => 1250, 'currency' => 'USD' }]
    set = given.map { |value| XipDriveSdk::SetKeywordsSetInner.new(keyword_id: ID, value: value) }

    stand_in.client.set_file_keywords(ID, 'set-1', set_keywords: XipDriveSdk::SetKeywords.new(set: set))

    sent = JSON.parse(stand_in.requests.first.body)['set']
    assert_equal given, sent.map { |each| each['value'] }
  end

  def test_a_completed_upload_names_no_type_only_when_told
    stand_in = StandIn.answering(201, Answers.item)
    client = stand_in.client
    upload = ->(more) { XipDriveSdk::CompleteFileUpload.new({ name: 'report.txt', parts: [] }.merge(more)) }

    client.complete_file_upload(ID, 'complete-1', upload.call({}))
    client.complete_file_upload(ID, 'complete-2', upload.call(doc_type_id: nil))
    client.complete_file_upload(ID, 'complete-3', upload.call(doc_type_id: ID))

    first, second, third = stand_in.requests.map { |sent| JSON.parse(sent.body) }
    refute first.key?('doc_type_id')
    assert second.key?('doc_type_id')
    assert_nil second['doc_type_id']
    assert_equal ID, third['doc_type_id']
  end

  def test_a_type_is_taken_off_only_when_nil_is_said
    stand_in = StandIn.answering(200, { 'values' => [] })
    client = stand_in.client

    client.set_file_type(ID, 'type-1', XipDriveSdk::SetType.new)
    client.set_file_type(ID, 'type-2', XipDriveSdk::SetType.new(doc_type_id: nil))

    first, second = stand_in.requests.map { |sent| JSON.parse(sent.body) }
    refute first.key?('doc_type_id')
    assert second.key?('doc_type_id')
    assert_nil second['doc_type_id']
  end

  def test_a_parts_upload_address_is_not_printed
    stand_in = StandIn.answering(201, Answers.upload)

    upload = stand_in.client.create_file_upload('open-1', XipDriveSdk::CreateUpload.new(size_bytes: 1))

    part = upload.parts[0]
    assert_equal ELSEWHERE, part.url
    [upload, part].each do |held|
      refute_includes [held.inspect, held.to_s, held.pretty_inspect].join, 'signature=example'
      assert_includes held.to_json, 'signature=example'
    end
  end
end
