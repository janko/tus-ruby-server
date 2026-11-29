# frozen-string-literal: true

module Tus
  # Generates various checksums for given IO objects. The following algorithms
  # are supported:
  #
  # * SHA1
  # * SHA256
  # * SHA384
  # * SHA512
  # * MD5
  # * CRC32
  class Checksum
    CHUNK_SIZE = 16*1024
    DIGESTS    = { "sha1" => :SHA1, "sha256" => :SHA256, "sha384" => :SHA384, "sha512" => :SHA512, "md5" => :MD5 }

    attr_reader :algorithm

    def self.generate(algorithm, input)
      new(algorithm).generate(input)
    end

    def initialize(algorithm)
      @algorithm = algorithm
    end

    def generate(io)
      hash = algorithm.to_s == "crc32" ? crc32(io) : digest(DIGESTS.fetch(algorithm.to_s), io)
      io.rewind
      hash
    end

    private

    def crc32(io)
      require "zlib"
      crc = Zlib.crc32("")
      while (data = io.read(CHUNK_SIZE, buffer ||= String.new))
        crc = Zlib.crc32(data, crc)
      end
      [crc.to_s].pack("m0") # Base64
    end

    def digest(name, io)
      require "digest"
      digest = Digest.const_get(name).new
      while (data = io.read(CHUNK_SIZE, buffer ||= String.new))
        digest.update(data)
      end
      digest.base64digest
    end
  end
end
