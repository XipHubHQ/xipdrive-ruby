# frozen_string_literal: true

# What RubyGems publishes: the gem xipdrive-sdk at the version openapi-generator.yaml gives
# XipDriveSdk::VERSION, its author, its license and links, the SDK's files, and the gems the
# client requires, at the versions it takes. scripts/build.rb holds its name and its version to the
# settings, and builds it.
require_relative 'lib/xipdrive-sdk/version'

Gem::Specification.new do |spec|
  spec.name = 'xipdrive-sdk'
  spec.version = XipDriveSdk::VERSION
  spec.summary = "XipDrive's API for Ruby."
  spec.authors = ['XipDrive']
  spec.homepage = 'https://github.com/XipHubHQ/xipdrive-ruby'
  spec.license = 'MIT'
  spec.metadata = {
    'source_code_uri' => 'https://github.com/XipHubHQ/xipdrive-ruby',
    'documentation_uri' => 'https://developer.xipdrive.com/docs/sdks/',
    'bug_tracker_uri' => 'https://xipdrive.com/contact/'
  }
  spec.required_ruby_version = '>= 3.3'
  spec.files = Dir['lib/**/*.rb'] + %w[LICENSE README.md]
  spec.require_paths = ['lib']

  spec.add_dependency 'faraday', '>= 2.0', '< 3.0'
  spec.add_dependency 'faraday-multipart', '~> 1.0'
  spec.add_dependency 'marcel', '~> 1.0'
end
