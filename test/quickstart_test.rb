# frozen_string_literal: true

# The quickstart, walked against a stand-in that answers as the document says: it lists a folder's
# items, every page of them, sends no request that writes, and stops on a refusal with its code.

require 'test_helper'
require_relative '../examples/quickstart'

class QuickstartTest < Minitest::Test
  ID = Answers::ID

  def test_the_quickstart_lists_every_page_of_a_folder_and_only_reads
    stand_in = StandIn.new do |sent|
      second = sent.url.include?('starting_after=next')
      [200, JSON.generate(second ? Answers.page('second.txt', nil) : Answers.page('first.txt', 'next'))]
    end
    said = []

    quickstart(stand_in.client, ID, said.method(:push))

    assert_equal ["file\t#{ID}\tfirst.txt", "file\t#{ID}\tsecond.txt"], said
    assert_equal 2, stand_in.requests.size
    document = Contract.load
    stand_in.requests.each do |sent|
      assert_equal :get, sent.method
      assert_equal ['listFolderItems', []], document.read_request(sent, XipDriveSdk::API_VERSION)
    end
  end

  def test_a_refusal_stops_the_quickstart_with_its_code
    stand_in = StandIn.answering(401, Answers.refusal('authentication_failed'))
    said = []
    stopped = nil

    capture_io do
      stopped = assert_raises(SystemExit) { quickstart(stand_in.client, ID, said.method(:push)) }
    end

    assert_equal 'refused: authentication_failed', stopped.message
    assert_equal 1, stand_in.requests.size
    assert_empty said
  end
end
