# frozen_string_literal: true

# Lists a team folder's folders and files with a key that reaches the folder. It only reads. Run it
# from a clone of this repository:
#
#   bundle install
#   XIPDRIVE_API_KEY=xd_key_live_… XIPDRIVE_FOLDER_ID=… bundle exec ruby examples/quickstart.rb

require 'xipdrive-sdk'

# Says each item of the folder, oldest first, a page at a time. The API's refusal stops it with the
# refusal's code.
def quickstart(client, folder_id, say)
  cursor = nil
  loop do
    page = client.list_folder_items(folder_id, starting_after: cursor)
    page.data.each { |item| say.call("#{item.type}\t#{item.id}\t#{item.name}") }
    cursor = page.next_cursor
    break unless page.has_more && cursor
  end
rescue XipDriveSdk::ApiError => e
  refusal = e.refusal
  raise if refusal.nil?

  abort "refused: #{refusal.error.code}"
end

if $PROGRAM_NAME == __FILE__
  begin
    client = XipDriveSdk::Client.new(ENV['XIPDRIVE_API_KEY'].to_s)
    quickstart(client, ENV['XIPDRIVE_FOLDER_ID'].to_s, method(:puts))
  rescue XipDriveSdk::ApiError, ArgumentError => e
    abort e.message
  end
end
