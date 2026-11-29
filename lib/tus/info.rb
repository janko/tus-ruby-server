# frozen-string-literal: true

require "time"

module Tus
  # Holds request headers and other information about tus uploads.
  class Info
    HEADERS = %w[
      Upload-Length
      Upload-Offset
      Upload-Defer-Length
      Upload-Metadata
      Upload-Concat
      Upload-Expires
    ]

    def initialize(hash)
      @hash = hash
    end

    def [](key)
      @hash[key]
    end

    def []=(key, value)
      @hash[key] = value
    end

    def to_h
      @hash
    end

    def headers
      @hash.select { |key, value| HEADERS.include?(key) && !value.nil? }
    end

    # Parsed as decimal, as Integer() would read a leading zero as octal.
    def length
      Integer(@hash["Upload-Length"], 10) if @hash["Upload-Length"]
    end

    def offset
      Integer(@hash["Upload-Offset"], 10) if @hash["Upload-Offset"]
    end

    def metadata
      parse_metadata(@hash["Upload-Metadata"])
    end

    def name
      metadata.values_at("name", "filename").compact.first
    end

    # A token as defined in RFC 9110.
    TOKEN = /[!#$%&'*+\-.^_`|~0-9A-Za-z]+/
    # A media type with optional parameters, e.g. "text/plain; charset=utf-8".
    MEDIA_TYPE = /\A#{TOKEN}\/#{TOKEN}(?:[ \t]*;[ \t]*#{TOKEN}=(?:#{TOKEN}|"[^"\\\x00-\x1f\x7f]*"))*\z/

    # Returns the media type from metadata. Returns nil if it isn't a valid
    # media type, because it's used as a header value, where it could otherwise
    # inject headers.
    def type
      type = metadata.values_at("type", "content_type").compact.first
      type if type && type.b.match?(MEDIA_TYPE)
    end

    def expires
      Time.parse(@hash["Upload-Expires"])
    end

    def partial?
      @hash["Upload-Concat"] == "partial"
    end

    def final?
      @hash["Upload-Concat"].to_s.start_with?("final")
    end

    def partial_uploads
      urls = @hash["Upload-Concat"].split(";").last.split(" ")
      urls.map { |url| url.split("/").last }
    end

    def defer_length?
      @hash["Upload-Defer-Length"] == "1"
    end

    private

    def parse_metadata(string)
      return {} if string == nil || string == ""

      string.split(",").to_h do |pair|
        key, value = pair.split(" ")
        [key, value&.unpack1("m")] # Base64
      end
    end
  end
end
