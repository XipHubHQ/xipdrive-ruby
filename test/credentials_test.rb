# frozen_string_literal: true

# The specs run with no credential in their environment.

require 'test_helper'

class CredentialsTest < Minitest::Test
  def test_the_environment_holds_no_credential
    assert_empty Credentials.left(ENV), 'test_helper.rb strips each before any spec loads'
  end

  def test_strip_takes_a_key_a_token_and_xipdrives_variables_and_keeps_the_rest
    environment = {
      'XIPDRIVE_API_KEY' => 'stand-in',
      'XIPDRIVE_FOLDER_ID' => 'stand-in',
      'GITHUB_TOKEN' => 'stand-in',
      'PLAIN_SETTING' => 'kept'
    }

    removed = Credentials.strip(environment)

    assert_equal %w[GITHUB_TOKEN XIPDRIVE_API_KEY XIPDRIVE_FOLDER_ID], removed
    assert_equal({ 'PLAIN_SETTING' => 'kept' }, environment)
  end
end
