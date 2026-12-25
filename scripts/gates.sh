#!/bin/sh
# The repository's gate, run before every push and by CI on each pull request: the SDK as
# openapi.json generates it, failing on any drift, and the release named alike in both places of the
# settings, then the build, which reads every Ruby file, builds the gem as RubyGems would publish it
# and loads every file of the SDK by `require 'xipdrive-sdk'`. scripts/test.sh runs the specs. It
# takes openapi-generator, jq and Ruby from the PATH, and installs nothing: run `bundle install`
# first.
set -eu
cd "$(dirname "$0")/.."
# The scan for keys before each push, .githooks/pre-push, is turned on in each clone that runs the gate.
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then git config core.hooksPath .githooks || true; fi

sh scripts/generate.sh

# What the generator writes, by the list it wrote now and the one the commit holds, and
# api_version.rb: a generated file that differs from the commit, is new to it or is gone from it
# fails the gate.
generated=$({
  cat .openapi-generator/FILES
  git show HEAD:./.openapi-generator/FILES 2>/dev/null || true
} | grep -E '^lib/([A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+\.rb$' | sort -u)
# $generated is split into its paths on purpose, one a line.
# shellcheck disable=SC2086
changed=$(git status --porcelain --untracked-files=all -- lib/xipdrive-sdk/api_version.rb .openapi-generator $generated)
if [ -n "$changed" ]; then
  echo "The SDK differs from what openapi.json generates: run scripts/generate.sh and commit it." >&2
  echo "$changed" >&2
  # The difference itself, a new file's too, so that a run's log shows what the generator wrote.
  printf '%s\n' "$changed" | sed -n 's/^?? //p' | while IFS= read -r file; do
    git add -N -- "$file"
  done
  # shellcheck disable=SC2086
  git --no-pager diff -- lib/xipdrive-sdk/api_version.rb .openapi-generator $generated >&2
  exit 1
fi

version=$(sed -n 's/^gemVersion: //p' openapi-generator.yaml)
agent=$(sed -n 's/^httpUserAgent: //p' openapi-generator.yaml)
if [ -z "$version" ] || [ "$agent" != "xipdrive-ruby/$version" ]; then
  echo "openapi-generator.yaml's httpUserAgent, $agent, isn't xipdrive-ruby/ and its gemVersion, $version: name the release in both." >&2
  exit 1
fi

bundle exec ruby scripts/build.rb
echo "Gates: GREEN"
