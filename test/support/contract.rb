# frozen_string_literal: true

require 'json'
require 'uri'

# Reads what the SDK sends and is answered against the API's document, openapi.json, as the
# repository holds it: the operation a request is, and each thing in it the document refuses, from
# its address, its key and its version to each parameter and its body; and what in an answer or an
# event's body the document's schema refuses. It reads the schema keywords the document uses, and
# refuses a schema with one it doesn't read, so that a document that comes to say more than this
# reads fails the specs rather than passing unread.
class Contract
  ANNOTATIONS = %w[description title default examples format].freeze
  METHODS = %w[get put post delete options head patch trace].freeze

  # The document's info.version, the version of the API it is.
  attr_reader :version
  # The document's operations, by their paths in order.
  attr_reader :operations
  # The schema and the example of the body each event posts, by the event's name.
  attr_reader :webhooks, :webhook_examples

  def self.load
    new(JSON.parse(File.read(File.expand_path('../../openapi.json', __dir__), encoding: 'UTF-8')))
  end

  def initialize(raw)
    @raw = raw
    @version = raw['info']['version']
    @server = URI.parse(raw['servers'][0]['url'])
    @operations = raw['paths'].sort.flat_map do |route, item|
      METHODS.select { |method| item.key?(method) }.map { |method| operation(route, method, item, item[method]) }
    end
    hooks = raw.fetch('webhooks', {}).sort
    @webhooks = hooks.to_h { |name, hook| [name, body_schema(hook['post'])] }
    @webhook_examples = hooks.to_h { |name, hook| [name, example(hook['post']['requestBody'])] }
  end

  # The operations the SDK offers: each one a team's API key can call, by the document's security,
  # but those of the pinning standard at /pins, which its own clients speak.
  def offered
    operations.select { |one| one[:takes_key] && one[:path] != '/pins' && !one[:path].start_with?('/pins/') }
  end

  # Reads a request, as the stand-in kept it, against the document, `version` the version its
  # Xip-Version must name: the operation's id, and what the document refuses, nothing where it fits.
  def read_request(sent, version)
    url = URI.parse(sent.url)
    verb = sent.method.to_s.upcase
    operation = operations.find { |one| one[:method] == verb && on_server?(url) && one[:pattern].match?(url.path) }
    return ['', ["#{verb} #{sent.url} is no operation of the document"]] if operation.nil?

    refused = []
    refused << 'Authorization is not one bearer key' unless sent.headers['Authorization'].to_s.match?(/\ABearer \S+\z/)
    refused << "Xip-Version is not #{version}" unless sent.headers['Xip-Version'] == version
    refused.concat(parameters_refused(operation, url, sent))
    refused.concat(body_refused(operation, sent))
    [operation[:id], refused]
  end

  # Reads an answer against the document: what in it the operation's answer for its status refuses.
  # An empty body is an answer that carries none.
  def read_answer(operation, status, body)
    answer = operation[:responses][status.to_s]
    return ["#{operation[:id]} gives no #{status}"] if answer.nil?

    content = resolve(answer)['content']
    return body.empty? ? [] : ["#{operation[:id]} carries no body"] if content.nil?

    lines = content['application/x-ndjson']
    return lines_refused(lines['schema'], body) if lines

    read, value = parsed(body)
    return ["#{operation[:id]}'s answer is no JSON"] unless read

    check(content['application/json']['schema'], value, 'answer')
  end

  # What the operation's Xip-Version parameter refuses in `version`.
  def version_refused(operation, version)
    parameter = operation[:parameters].find { |one| one['in'] == 'header' && one['name'] == 'Xip-Version' }
    return ["#{operation[:id]} takes no Xip-Version"] if parameter.nil?

    check_text(parameter['schema'], version, 'header Xip-Version')
  end

  # What the schema refuses in `value`, each at its place from `at`; none where it fits.
  def check(schema, value, at)
    schema.sort.flat_map { |keyword, rule| check_keyword(schema, keyword, rule, value, at) }
  end

  private

  def check_keyword(schema, keyword, rule, value, at)
    case keyword
    when '$ref' then check(pointer(rule), value, at)
    when 'type' then type?(rule, value) ? [] : ["#{at} is not of the type #{written(rule)}"]
    when 'enum' then enum_refused(rule, value, at)
    when 'const'
      written(value) == written(rule) ? [] : ["#{at} is #{written(value)}, not #{written(rule)}"]
    when 'minLength' then value.is_a?(String) && value.length < rule ? past(at, keyword, rule) : []
    when 'maxLength' then value.is_a?(String) && value.length > rule ? past(at, keyword, rule) : []
    when 'minimum' then value.is_a?(Numeric) && value < rule ? past(at, keyword, rule) : []
    when 'maximum' then value.is_a?(Numeric) && value > rule ? past(at, keyword, rule) : []
    when 'exclusiveMinimum' then value.is_a?(Numeric) && value <= rule ? past(at, keyword, rule) : []
    when 'minItems' then value.is_a?(Array) && value.size < rule ? past(at, keyword, rule) : []
    when 'maxItems' then value.is_a?(Array) && value.size > rule ? past(at, keyword, rule) : []
    when 'pattern' then pattern_refused(rule, value, at)
    when 'items'
      value.is_a?(Array) ? value.each_with_index.flat_map { |one, index| check(rule, one, "#{at}[#{index}]") } : []
    when 'properties' then properties_refused(rule, value, at)
    when 'required'
      value.is_a?(Hash) ? rule.reject { |name| value.key?(name) }.map { |name| "#{at}.#{name} is missing" } : []
    when 'additionalProperties' then additional_refused(schema, rule, value, at)
    when 'propertyNames'
      value.is_a?(Hash) ? value.keys.flat_map { |name| check(rule, name, "#{at} name #{name}") } : []
    when 'anyOf', 'oneOf' then choice_refused(keyword, rule, value, at)
    else
      ANNOTATIONS.include?(keyword) ? [] : ["#{at}: the contract reads no #{keyword}, which its schema gives"]
    end
  end

  def past(at, keyword, rule)
    ["#{at} is past its #{keyword} of #{rule}"]
  end

  def enum_refused(rule, value, at)
    return [] if rule.any? { |one| written(one) == written(value) }

    ["#{at} is #{written(value)}, none of #{written(rule)}"]
  end

  # The document's patterns are anchored once at each end, as JSON Schema writes them: Ruby's ^ and
  # $ are a line's, so each becomes the text's.
  def pattern_refused(rule, value, at)
    return [] unless value.is_a?(String)

    whole = Regexp.new(rule.sub(/\A\^/) { '\A' }.sub(/\$\z/) { '\z' })
    whole.match?(value) ? [] : ["#{at} is not of the pattern #{written(rule)}"]
  end

  def properties_refused(members, value, at)
    return [] unless value.is_a?(Hash)

    members.sort.flat_map { |name, member| value.key?(name) ? check(member, value[name], "#{at}.#{name}") : [] }
  end

  def additional_refused(schema, rule, value, at)
    return [] unless value.is_a?(Hash)

    value.sort.flat_map do |name, member|
      next [] if schema.fetch('properties', {}).key?(name)
      next check(rule, member, "#{at}.#{name}") if rule.is_a?(Hash)

      rule == false ? ["#{at}.#{name} is no member it takes"] : []
    end
  end

  def choice_refused(keyword, members, value, at)
    fits = members.count { |member| check(member, value, at).empty? }
    refused = keyword == 'anyOf' ? fits.zero? : fits != 1
    refused ? ["#{at} fits #{fits} of its #{keyword}"] : []
  end

  # A parameter's text, read as its schema's type, against the schema.
  def check_text(schema, text, at)
    return check(schema, text, at) unless resolve(schema)['type'] == 'integer'
    return ["#{at} is #{text}, no integer"] unless text.match?(/\A-?[0-9]+\z/)

    check(schema, Integer(text, 10), at)
  end

  def parameters_refused(operation, url, sent)
    values = operation[:names].zip(operation[:pattern].match(url.path).captures).to_h
    query = URI.decode_www_form(url.query.to_s).group_by(&:first).transform_values { |pairs| pairs.map(&:last) }
    taken = []
    refused = operation[:parameters].flat_map do |parameter|
      name = parameter['name']
      given = case parameter['in']
              when 'query'
                taken << name
                query.fetch(name, [])
              when 'header' then Array(sent.headers[name])
              when 'path' then values.key?(name) ? [URI.decode_uri_component(values[name])] : []
              else []
              end
      given_refused(parameter, given, "#{parameter['in']} #{name}")
    end
    extra = query.keys - taken
    refused + extra.map { |name| "query #{name} is no parameter of #{operation[:id]}" }
  end

  def given_refused(parameter, given, at)
    return parameter['required'] ? ["#{at} is missing"] : [] if given.empty?
    return ["#{at} is sent #{given.size} times"] if given.size > 1

    check_text(parameter['schema'], given.first, at)
  end

  def body_refused(operation, sent)
    body = sent.body.to_s
    return body.empty? ? [] : ['a body the operation takes none of'] if operation[:body].nil?

    refused = []
    refused << 'the body is not sent as JSON' unless sent.headers['Content-Type'].to_s.start_with?('application/json')
    read, value = parsed(body)
    refused.concat(read ? check(operation[:body], value, 'body') : ['the body is no JSON'])
  end

  def lines_refused(schema, body)
    body.chomp.split("\n").each_with_index.flat_map do |line, index|
      read, value = parsed(line)
      read ? check(schema, value, "line #{index + 1}") : ["line #{index + 1} is no JSON"]
    end
  end

  def operation(route, method, item, entry)
    security = entry['security'] || @raw['security'] || []
    given = [item, entry].flat_map { |owner| owner.fetch('parameters', []) }.map { |value| resolve(value) }
    success = entry['responses'].keys.sort.find { |status| status.match?(/\A[23][0-9]{2}\z/) }
    answer = resolve(entry['responses'][success])
    # The path on the document's server, each {name} in it a segment of its own.
    parts = (@server.path + route).split(/\{[^}]+\}/, -1).map { |part| Regexp.escape(part) }
    {
      id: entry['operationId'],
      method: method.upcase,
      path: route,
      takes_key: security.size == 1 && security[0].key?('apiKey'),
      parameters: given.to_h { |parameter| [[parameter['in'], parameter['name']], parameter] }.values,
      names: route.scan(/\{([^}]+)\}/).flatten,
      pattern: Regexp.new("\\A#{parts.join('([^/]+)')}\\z"),
      body: entry.key?('requestBody') ? body_schema(entry) : nil,
      request_example: entry.key?('requestBody') ? example(entry['requestBody']) : '',
      responses: entry['responses'],
      success: success.to_i,
      type: answer.fetch('content', {}).keys.first.to_s,
      example: example(entry['responses'][success])
    }
  end

  # The example an answer or a body gives: a text as it is, any other value as the JSON it writes.
  def example(holder)
    media = resolve(holder).fetch('content', {}).sort.map(&:last).find { |one| one.key?('example') }
    return '' if media.nil?

    media['example'].is_a?(String) ? media['example'] : written(media['example'])
  end

  def body_schema(entry)
    media = resolve(entry['requestBody']).dig('content', 'application/json')
    raise 'A body in openapi.json is not JSON.' if media.nil?

    media['schema']
  end

  # The object a $ref names, if the value holds one, or the value.
  def resolve(value)
    value = pointer(value['$ref']) while value.key?('$ref')
    value
  end

  def pointer(ref)
    found = ref.start_with?('#/') ? @raw : nil
    ref.delete_prefix('#/').split('/').each do |segment|
      found &&= found[segment.gsub('~1', '/').gsub('~0', '~')]
    end
    raise "#{ref} names nothing in the document" unless found.is_a?(Hash)

    found
  end

  def on_server?(url)
    [url.scheme, url.host, url.port] == [@server.scheme, @server.host, @server.port]
  end

  def written(value)
    JSON.generate(value)
  end

  # Whether a text is JSON, and the value it reads as.
  def parsed(text)
    [true, JSON.parse(text.dup.force_encoding(Encoding::UTF_8))]
  rescue JSON::ParserError
    [false, nil]
  end

  def type?(rule, value)
    Array(rule).any? do |name|
      case name
      when 'null' then value.nil?
      when 'boolean' then [true, false].include?(value)
      when 'string' then value.is_a?(String)
      when 'number' then value.is_a?(Numeric)
      when 'integer' then value.is_a?(Integer) || (value.is_a?(Float) && (value % 1).zero?)
      when 'array' then value.is_a?(Array)
      when 'object' then value.is_a?(Hash)
      else false
      end
    end
  end
end
