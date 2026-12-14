#!/bin/sh
# Makes the SDK from openapi.json, the API's document: scripts/sdk-document.jq writes the document
# it is generated from, openapi-generator 7.17.0 generates the client from that with
# openapi-generator.yaml, and this script cuts from what it wrote the debug switch, some of its
# comments and its credential settings, hands every answer that isn't a success to the SDK's own
# reading, drops the cause of a call that got no answer, writes api_version.rb from the document's
# info.version and server, and adds to the entry the generator wrote the lines that require the
# SDK's own files. Nothing it writes is edited by hand. client.rb, reads_answers.rb and
# unprinted.rb are the SDK's own, which it leaves as they are. The generator is
# openapi-generator-cli on the PATH or, where OPENAPI_GENERATOR_JAR names one, that jar run by
# java. Nothing is fetched.
set -eu
cd "$(dirname "$0")/.."

generator() {
  if [ -n "${OPENAPI_GENERATOR_JAR:-}" ]; then
    java -jar "$OPENAPI_GENERATOR_JAR" "$@"
  else
    openapi-generator-cli "$@"
  fi
}
have=$(generator version)
if [ "$have" != 7.17.0 ]; then
  echo "openapi-generator is $have, and this SDK is generated with 7.17.0." >&2
  exit 1
fi

if ! version=$(jq -er '.info.version | select(test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$"))' openapi.json); then
  echo "openapi.json's info.version is not a day, as 2026-09-26 is." >&2
  exit 1
fi
if ! origin=$(jq -er '.servers
  | select(length == 1 and (.[0] | keys) == ["url"])
  | .[0].url | select(test("^https://[a-z0-9.-]+$"))' openapi.json); then
  echo "openapi.json's servers aren't one https address." >&2
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
jq -f scripts/sdk-document.jq openapi.json > "$work/openapi.json"

# The Ruby files the last run wrote go first, so that one the document no longer makes doesn't stay,
# and api_version.rb, this script's.
if [ -f .openapi-generator/FILES ]; then
  grep -E '^lib/([A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+\.rb$' .openapi-generator/FILES | while IFS= read -r file; do
    rm -f "./$file"
  done
fi
rm -f lib/xipdrive-sdk/api_version.rb

generator generate -g ruby -i "$work/openapi.json" -o . -c openapi-generator.yaml

# The generator's debug switch writes each request and answer to the log whole. It comes out of the
# three files that have it: the blocks that log, in api_client.rb and in each call, and
# configuration.rb's setting and its default. A generator that writes it another way stops here.
for file in lib/xipdrive-sdk/api_client.rb lib/xipdrive-sdk/api/xip_drive_api.rb; do
  if ! awk '
      !inside && /^ +if (@api_client[.])?config[.]debugging$/ {
        match($0, /^ +/); close_line = substr($0, 1, RLENGTH) "end"; inside = 1; blocks++; next
      }
      inside { if ($0 == close_line) inside = 0; next }
      { print }
      END { exit !(blocks > 0 && !inside) }
    ' "$file" > "$work/cut.rb"; then
    echo "openapi-generator wrote its debug switch another way in $file: see how to leave it out." >&2
    exit 1
  fi
  cat "$work/cut.rb" > "$file"
done
if ! awk '
    /^    # Set this to enable\/disable debugging[.]/ { comment = 1 }
    comment { if (/^    attr_accessor :debugging$/) { comment = 0; lines++ } next }
    /^      @debugging = false$/ { lines++; next }
    { print }
    END { exit !(lines == 2 && !comment) }
  ' lib/xipdrive-sdk/configuration.rb > "$work/cut.rb"; then
  echo "openapi-generator wrote its debug setting another way: see how to leave it out." >&2
  exit 1
fi
cat "$work/cut.rb" > lib/xipdrive-sdk/configuration.rb
if grep -r -n -E '[.@:]debugging|logger[.]debug' lib; then
  echo "The debug switch is still in the lines above: see how to leave it out." >&2
  exit 1
fi

# Three comments of the generator's in configuration.rb come out too: its two examples of a logger,
# which, copied, write every body to the log, and its line that the timeout defaults to 0, which it
# doesn't here. A generator that writes one another way stops here.
if ! awk '
    /^    # Default to 0 [(]never times out[)][.]$/ { timeouts++; next }
    /^    #   config[.]set_faraday_middleware[(]:response, :logger, .*bodies: true/ { examples++; next }
    /^    # c[.]configure_faraday_connection do [|]conn[|]$/ { held = $0 "\n"; next }
    held != "" {
      held = held $0 "\n"
      if ($0 == "    #") { if (held ~ /bodies: true/) examples++; else printf "%s", held; held = "" }
      next
    }
    { print }
    END { exit !(timeouts == 1 && examples == 2 && held == "") }
  ' lib/xipdrive-sdk/configuration.rb > "$work/cut.rb"; then
  echo "openapi-generator wrote its logger examples or its timeout another way: see how to leave them out." >&2
  exit 1
fi
cat "$work/cut.rb" > lib/xipdrive-sdk/configuration.rb
if grep -r -n -E 'bodies: true|never times out' lib; then
  echo "One of those comments is still in the lines above: see how to leave it out." >&2
  exit 1
fi

# The generator's own ways to hand the client a key come out too, since nothing set there reaches
# XipDriveSdk::Client, which takes your API key as it is made: XipDriveSdk.configure in the entry;
# configuration.rb's key, token, username and password settings, their defaults and the methods that
# read them; and api_client.rb's basic_auth. A generator that writes one another way stops here.
if ! awk '
    inside { if ($0 ~ /^ +def /) defs = defs $0 ";"; if ($0 == "end") inside = 0; next }
    /^module XipDriveSdk$/ { inside = 1; blocks++; next }
    /^$/ { blank++; next }
    { while (blank > 0) { print ""; blank-- } print }
    END { exit !(blocks == 1 && !inside && defs == "    def configure;") }
  ' lib/xipdrive-sdk.rb > "$work/cut.rb"; then
  echo "openapi-generator wrote XipDriveSdk.configure another way: see how to leave it out." >&2
  exit 1
fi
cat "$work/cut.rb" > lib/xipdrive-sdk.rb
if ! awk '
    inside { if ($0 == "    end") { inside = 0; after = 1 } next }
    /^    #/ { held = held $0 "\n"; next }
    /^    attr_accessor :(api_key|api_key_prefix|username|password|access_token|access_token_getter)$/ {
      held = ""; members++; after = 1; next
    }
    /^    def (api_key_with_prefix|access_token_with_refresh|basic_auth_token)([(]|$)/ {
      held = ""; members++; inside = 1; next
    }
    /^      @api_key(_prefix)? = [{][}]$/ { defaults++; next }
    after && /^$/ { after = 0; next }
    { after = 0; printf "%s", held; held = ""; print }
    END { printf "%s", held; exit !(members == 9 && defaults == 2 && !inside) }
  ' lib/xipdrive-sdk/configuration.rb > "$work/cut.rb"; then
  echo "openapi-generator wrote its credential settings another way: see how to leave them out." >&2
  exit 1
fi
cat "$work/cut.rb" > lib/xipdrive-sdk/configuration.rb
if ! awk '
    inside { if ($0 == "    end") { inside = 0; after = 1 } next }
    /^    def basic_auth[(]conn[)]$/ { inside = 1; methods++; next }
    /^        basic_auth[(]conn[)]$/ { calls++; next }
    after && /^$/ { after = 0; next }
    { after = 0; print }
    END { exit !(methods == 1 && calls == 1 && !inside) }
  ' lib/xipdrive-sdk/api_client.rb > "$work/cut.rb"; then
  echo "openapi-generator wrote basic_auth another way: see how to leave it out." >&2
  exit 1
fi
cat "$work/cut.rb" > lib/xipdrive-sdk/api_client.rb
if grep -n -E 'username|password|access_token|api_key|basic_auth|[.]configure do' \
  lib/xipdrive-sdk.rb lib/xipdrive-sdk/configuration.rb lib/xipdrive-sdk/api_client.rb; then
  echo "A credential setting is still in the lines above: see how to leave it out." >&2
  exit 1
fi

# An answer that isn't a success raises the generator's error with the answer's headers, body and
# reason in it. reads_answers.rb reads it instead: the block becomes one line that hands it the
# answer. And the error of a call that got no answer carries no cause.
if ! awk -v gone="'" '
    !inside && /^        unless response[.]success[?]$/ {
      inside = 1; blocks++
      print "        return answered_otherwise(response, opts) unless response.success?"
      next
    }
    inside { if ($0 == "        end") inside = 0; next }
    $0 == "        fail ApiError.new(" gone "Connection timed out" gone ")" ||
    $0 == "        fail ApiError.new(" gone "Connection failed" gone ")" { causes++; print $0 ", cause: nil"; next }
    { print }
    END { exit !(blocks == 1 && causes == 2 && !inside) }
  ' lib/xipdrive-sdk/api_client.rb > "$work/cut.rb"; then
  echo "openapi-generator wrote its reading of a failed call another way: see how to replace it." >&2
  exit 1
fi
cat "$work/cut.rb" > lib/xipdrive-sdk/api_client.rb
if grep -n -E 'response_headers: response|response_body: response[.]body|reason_phrase' lib/xipdrive-sdk/api_client.rb; then
  echo "An error still holds an answer in the lines above: see how to replace it." >&2
  exit 1
fi

# The generator writes a comment's quotes, backticks and equals signs as HTML does: each goes back
# as the document wrote it.
cat > "$work/words.sed" <<'SED'
/^[[:space:]]*#/{
s/&#39;/'/g
s/&#x60;/`/g
s/&#x3D;/=/g
s/&quot;/"/g
s/&lt;/</g
s/&gt;/>/g
s/&amp;/\&/g
}
SED
grep -E '^lib/([A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+\.rb$' .openapi-generator/FILES | while IFS= read -r file; do
  sed -E -f "$work/words.sed" "$file" > "$work/cut.rb"
  cat "$work/cut.rb" > "$file"
done
if grep -r -n -E '&(#[0-9]+|#x[0-9a-fA-F]+|amp|lt|gt|quot);' lib; then
  echo "A line above still holds one of HTML's characters: see how to write it back." >&2
  exit 1
fi

cat > lib/xipdrive-sdk/api_version.rb <<VERSION
# frozen_string_literal: true

# Written by scripts/generate.sh from openapi.json's info.version and server. Do not edit.

module XipDriveSdk
  # The version of XipDrive's API this SDK is generated from, which every request names in its
  # Xip-Version header.
  API_VERSION = '$version'

  # Where the API answers.
  ORIGIN = '$origin'
end
VERSION

cat >> lib/xipdrive-sdk.rb <<'ENTRY'

# Added by scripts/generate.sh to the entry the generator wrote: the SDK's own files.
require 'xipdrive-sdk/api_version'
require 'xipdrive-sdk/reads_answers'
require 'xipdrive-sdk/client'
require 'xipdrive-sdk/unprinted'
ENTRY
