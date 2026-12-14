# frozen_string_literal: true

# What every spec loads first. The environment is stripped of every credential before the SDK or a
# spec loads, so that no spec has a key from the shell to reach the API with.

require 'support/credentials'
Credentials.strip(ENV)

require 'minitest/autorun'
require 'xipdrive-sdk'
require 'support/answers'
require 'support/stand_in'
require 'support/contract'
