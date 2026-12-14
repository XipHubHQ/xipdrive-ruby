#!/bin/sh
# The SDK's specs. test/test_helper.rb strips every variable shaped like a credential before a spec
# runs, and each spec stands in for the API, so none reaches the network. It installs nothing: run
# `bundle install` first.
set -eu
cd "$(dirname "$0")/.."

# The helper loads first, so that the environment is stripped before any spec file does.
bundle exec ruby -Ilib -Itest -e 'require "test_helper"; Dir.glob("test/**/*_test.rb").sort.each { |file| require File.expand_path(file) }'
