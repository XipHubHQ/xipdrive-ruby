# frozen_string_literal: true

# Each of the SDK's calls sends the request the API's document asks for: its method and path on the
# document's server, the key as a bearer token, the version, and every parameter and body as the
# document's schemas take them. Each request a call sends is read against the document itself. The
# stand-in answers each with the document's own example, which the SDK reads.

require 'test_helper'
require 'time'

class ContractTest < Minitest::Test
  ID = Answers::ID
  AT = Answers::AT
  LOCATION = 'https://storage.example.com/content?signature=example'

  # One request of each operation, with arguments the document takes and, where it takes a body, the
  # document's example of it.
  def calls
    body = ->(example, model) { model.build_from_hash(JSON.parse(example)) }
    {
      'getSpace' => ->(c, _) { c.get_space(ID) },
      'listSpaceItems' => ->(c, _) { c.list_space_items(ID, limit: 20, starting_after: 'cursor') },
      'listFolderItems' => ->(c, _) { c.list_folder_items(ID, limit: 20, ending_before: 'cursor') },
      'getItem' => ->(c, _) { c.get_item(ID) },
      'getFileContent' => ->(c, _) { c.get_file_content(ID, acknowledge_unscannable: 'true') },
      'listAuditEvents' => ->(c, _) { c.list_audit_events(after: 41, limit: 500) },
      'getAuditPublicKey' => ->(c, _) { c.get_audit_public_key },
      'listEvents' => lambda { |c, _|
        c.list_events(limit: 20, type: 'space.changed', created_at_gte: AT, created_at_lt: AT)
      },
      'getEvent' => ->(c, _) { c.get_event(ID) },
      'redeliverEvent' => lambda { |c, x|
        c.redeliver_event(ID, 'redeliver-1', redeliver_event: body.call(x, XipDriveSdk::RedeliverEvent))
      },
      'getFileKeywords' => ->(c, _) { c.get_file_keywords(ID) },
      'listKeywords' => ->(c, _) { c.list_keywords(limit: 20) },
      'listDocTypes' => ->(c, _) { c.list_doc_types(limit: 20) },
      'setFileKeywords' => lambda { |c, x|
        c.set_file_keywords(ID, 'set-1', set_keywords: body.call(x, XipDriveSdk::SetKeywords))
      },
      'setFileType' => ->(c, x) { c.set_file_type(ID, 'type-1', body.call(x, XipDriveSdk::SetType)) },
      'createUpload' => ->(c, x) { c.create_upload('create-1', body.call(x, XipDriveSdk::CreateUpload)) },
      'signUploadParts' => ->(c, x) { c.sign_upload_parts(ID, 'sign-1', body.call(x, XipDriveSdk::SignUploadParts)) },
      'completeUpload' => ->(c, x) { c.complete_upload(ID, 'complete-1', body.call(x, XipDriveSdk::CompleteUpload)) },
      'getPublication' => ->(c, _) { c.get_publication(ID) },
      'createFileUpload' => ->(c, x) { c.create_file_upload('open-1', body.call(x, XipDriveSdk::CreateUpload)) },
      'signFileUploadParts' => lambda { |c, x|
        c.sign_file_upload_parts(ID, 'sign-2', body.call(x, XipDriveSdk::SignUploadParts))
      },
      'completeFileUpload' => lambda { |c, x|
        c.complete_file_upload(ID, 'complete-2', body.call(x, XipDriveSdk::CompleteFileUpload))
      },
      'listAutofillSets' => ->(c, _) { c.list_autofill_sets(limit: 20) },
      'importAutofillSet' => lambda { |c, x|
        c.import_autofill_set(ID, 'import-1', body.call(x, XipDriveSdk::ImportAutofill))
      },
      'getAutofillImport' => ->(c, _) { c.get_autofill_import(ID, ID) },
      'importZip' => ->(c, x) { c.import_zip('import-2', body.call(x, XipDriveSdk::ImportZip)) },
      'getImport' => ->(c, _) { c.get_import(ID) }
    }
  end

  def method_of(operation_id)
    operation_id.gsub(/([a-z0-9])([A-Z])/, '\1_\2').downcase
  end

  def test_the_sdk_has_a_call_for_every_operation_it_offers_and_no_other
    offered = Contract.load.offered.map { |operation| operation[:id] }.sort

    assert_equal offered, calls.keys.sort
    generated = XipDriveSdk::XipDriveApi.public_instance_methods(false)
                                        .map(&:to_s)
                                        .grep(/_with_http_info\z/)
                                        .map { |name| name.delete_suffix('_with_http_info') }
    assert_equal offered.map { |id| method_of(id) }.sort, generated.sort
  end

  def test_the_version_the_sdk_names_is_the_one_xip_version_takes
    document = Contract.load

    assert_equal document.version, XipDriveSdk::API_VERSION
    document.offered.each do |operation|
      assert_empty document.version_refused(operation, XipDriveSdk::API_VERSION), operation[:id]
    end
  end

  def test_each_call_sends_its_request_as_the_document_asks_and_reads_its_example
    document = Contract.load
    all = calls
    document.offered.each do |operation|
      id = operation[:id]
      headers = {}
      headers['Location'] = LOCATION if operation[:success] == 302
      headers['Content-Type'] = operation[:type] unless operation[:type].empty?
      stand_in = StandIn.answering(operation[:success], operation[:example], headers)

      all.fetch(id).call(stand_in.client, operation[:request_example])

      assert_equal 1, stand_in.requests.size, id
      sent = stand_in.requests.first
      assert_equal "Bearer #{StandIn::KEY}", sent.headers['Authorization'], id
      assert_equal [id, []], document.read_request(sent, XipDriveSdk::API_VERSION), id
      assert_empty document.read_answer(operation, operation[:success], operation[:example]), id
    end
  end

  def test_each_body_the_webhooks_post_is_typed_by_the_sdk
    document = Contract.load
    typed = { 'space.changed' => XipDriveSdk::SpaceChangedEvent, 'webhook.test' => XipDriveSdk::WebhookTestEvent }

    assert_equal typed.keys, document.webhooks.keys
    typed.each do |name, model|
      example = JSON.parse(document.webhook_examples[name])
      written = model.build_from_hash(example).to_hash

      assert_empty document.check(document.webhooks[name], as_read(written, example), name), name
      assert_equal name, XipDriveSdk::Event.build_from_hash(example).type
    end
  end

  # The reader is held to failing too: each thing the document refuses in a request or an answer is
  # refused, by name, so that a spec reading the SDK's requests as fitting can fail.

  def test_the_reader_refuses_what_a_request_gets_wrong
    sent = StandIn::Sent.new(method: :get,
                             url: "https://api.xipdrive.com/folders/#{ID}/items?limit=101&sort=name",
                             headers: { 'Xip-Version' => '2025-01-01' }, body: nil)

    id, refused = Contract.load.read_request(sent, XipDriveSdk::API_VERSION)

    assert_equal 'listFolderItems', id
    assert_equal ['Authorization is not one bearer key',
                  "Xip-Version is not #{XipDriveSdk::API_VERSION}",
                  'query limit is past its maximum of 100',
                  'header Xip-Version is "2025-01-01", none of ["2026-09-26"]',
                  'query sort is no parameter of listFolderItems'].sort, refused.sort
  end

  def test_the_reader_refuses_what_an_answer_gets_wrong
    document = Contract.load
    get_space = document.offered.find { |operation| operation[:id] == 'getSpace' }

    refused = document.read_answer(get_space, 200, JSON.generate({ 'id' => ID, 'x' => 1 }))

    assert_includes refused, 'answer.title is missing'
    assert_includes refused, 'answer.x is no member it takes'
  end

  def test_the_reader_refuses_a_schema_keyword_it_does_not_read
    assert_equal ['value: the contract reads no multipleOf, which its schema gives'],
                 Contract.load.check({ 'multipleOf' => 2 }, 4, 'value')
  end

  private

  # A time is read as a Time: each is held to the example's at its place, and the example's own text
  # takes its place. Each member is read by its name as text.
  def as_read(written, example)
    case written
    when Hash then written.to_h { |name, member| [name.to_s, as_read(member, example && example[name.to_s])] }
    when Array then written.each_with_index.map { |one, index| as_read(one, example && example[index]) }
    when Time
      assert_equal Time.parse(example).to_i, written.to_i
      example
    else written
    end
  end
end
