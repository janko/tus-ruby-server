Warning[:deprecated] = true

ENV["MT_NO_EXPECTATIONS"] = "1"

require "minitest/test"
require "rack"
require "rack/test"

require "tus-server"

class MinitestWorld
  include Minitest::Assertions
  attr_accessor :assertions

  def initialize
    @assertions = 0
  end

  def request(verb, path, headers: {}, input: nil)
    env = { method: verb.to_s.upcase }

    headers.each do |name, value|
      key = name.upcase.tr("-", "_")
      key = "HTTP_#{key}" unless %w[CONTENT_TYPE CONTENT_LENGTH].include?(key)
      env[key] = value.b
    end

    if input
      # Test with non-rewindable Rack input, as that requirement will hopefully
      # be removed from Rack in the near future.
      rack_input = StringIO.new(input.b)
      rack_input.instance_eval { def rewind; raise Errno::ESPIPE, "Illegal seek"; end }
      env[:input] = rack_input
      env["CONTENT_LENGTH"] ||= input.bytesize.to_s
    else
      env["test.no_input"] = true
    end

    @session.request(path, env)
    @session.last_response
  end

  def header(response, name)
    response.headers[name]
  end
end

World do
  MinitestWorld.new
end

Before do
  @server = Class.new(Tus::Server)
  @storage = @server.opts[:storage] = Tus::Storage::Filesystem.new("data")

  app = Rack::Builder.new
  app.use Rack::Lint
  # Chunked requests don't have a Content-Length, which rack-test always sets,
  # along with the Rack input.
  app.use Class.new {
    def initialize(app); @app = app; end
    def call(env)
      env.delete("CONTENT_LENGTH") if env["HTTP_TRANSFER_ENCODING"] == "chunked"
      # Rack 3 allows requests without a body to have no Rack input.
      env.delete("rack.input") if env.delete("test.no_input")
      @app.call(env)
    end
  }
  app.run Rack::URLMap.new("/files" => @server)

  @session = Rack::Test::Session.new(app.to_app, "localhost")
end

After do
  FileUtils.rm_rf("data")
end
