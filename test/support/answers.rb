# frozen_string_literal: true

# The API's answers the specs are given, each as the document gives it.
module Answers
  # An id as the API makes one.
  ID = '01JCB5K2M3N4P5Q6R7S8T9V0W1'

  AT = '2026-11-02T14:05:09.100Z'

  # An address an answer may carry, whose signature is what an error or a printout must not show.
  ELSEWHERE = 'https://storage.example.com/a?signature=example'

  module_function

  def item(changed = {})
    {
      'id' => ID,
      'type' => 'file',
      'space_id' => ID,
      'parent_id' => ID,
      'name' => 'report.txt',
      'created_at' => AT,
      'size_bytes' => 1,
      'media_type' => 'text/plain',
      'doc_type' => nil,
      'scan' => 'clean'
    }.merge(changed)
  end

  def page(name, next_cursor)
    {
      'data' => [item('name' => name)],
      'has_more' => !next_cursor.nil?,
      'next_cursor' => next_cursor,
      'previous_cursor' => nil
    }
  end

  def upload(changed = {})
    {
      'id' => ID,
      'size_bytes' => 1,
      'part_size_bytes' => 16_777_216,
      'part_count' => 1,
      'expires_at' => AT,
      'parts' => [{ 'part_number' => 1, 'url' => ELSEWHERE, 'expires_at' => AT }]
    }.merge(changed)
  end

  def refusal(code)
    error = { 'code' => code, 'details' => [], 'request_id' => ID,
              'doc_url' => 'https://developer.xipdrive.com/docs/api/' }
    { 'error' => error }
  end
end
