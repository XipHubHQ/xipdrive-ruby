# frozen_string_literal: true

# Keeps every credential out of the specs. test_helper.rb strips each before any spec loads:
# anything in the environment shaped like a credential, or named for XipDrive, goes. The day a real
# key sits in a developer's shell, a spec that could reach the API still has nothing to reach it
# with, and the specs keep saying so.
module Credentials
  # A variable that is a secret in itself, in any case.
  SECRET = /TOKEN|SECRET|PASSWORD|CREDENTIAL|AUTH|APIKEY|API_KEY|_KEY\z|_KEYS\z|COOKIE|PRIVATE/i

  # The variables XipDrive's own examples read, such as XIPDRIVE_API_KEY.
  XIPDRIVE = /\AXIPDRIVE_/i

  # The name of each such variable in the environment, sorted.
  def self.left(environment)
    environment.keys.select { |name| name.match?(SECRET) || name.match?(XIPDRIVE) }.sort
  end

  # Removes each such variable from the environment, answering the names it removed, sorted.
  def self.strip(environment)
    left(environment).each { |name| environment.delete(name) }
  end
end
