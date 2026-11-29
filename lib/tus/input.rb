# frozen-string-literal: true

require "tus/input/unicorn"
require "tus/errors"

module Tus
  # Wrapper around the Rack input, which adds the ability to limit the amount of
  # bytes that will be read from the Rack input. If there are more bytes in the
  # Rack input than the specified limit, a Tus::MaxSizeExceeded exception is
  # raised.
  #
  # The input can also be interrupted, after which it behaves as if it reached
  # the end, so that the data received so far is saved.
  class Input
    prepend Tus::Input::Unicorn

    def initialize(input, limit: nil)
      @input       = input
      @limit       = limit
      @pos         = 0
      @interrupted = false
      @reader      = nil
    end

    def read(length = nil, outbuf = nil)
      return eof(length, outbuf) if @interrupted

      begin
        # Fibers can only be resumed by the thread that created them, and Ruby
        # can't tell us a fiber's thread, so we record it.
        @reader = [Thread.current, Fiber.current]
        data = @input.read(*length, *outbuf)
      rescue Tus::Interrupted
        return eof(length, outbuf)
      rescue IOError, Errno::ECONNRESET, Errno::EPIPE
        # The client disconnected or the read timed out (e.g. EOFError and
        # IO::TimeoutError on Falcon), so we save the data received so far.
        @interrupted = true
        return eof(length, outbuf)
      ensure
        @reader = nil
      end

      @pos += data.bytesize if data
      raise MaxSizeExceeded if @limit && @pos > @limit

      data
    end

    # Makes further reads return end of input. If a fiber in this thread is
    # waiting for data in #read (e.g. a stalled upload on Falcon), raises into
    # it through the fiber scheduler so that it stops waiting.
    def interrupt!
      @interrupted = true

      thread, fiber = @reader
      return unless thread == Thread.current

      scheduler = Fiber.scheduler if Fiber.respond_to?(:scheduler)
      scheduler.raise(fiber, Tus::Interrupted) if scheduler.respond_to?(:raise)
    rescue FiberError
      # the fiber can't be resumed right now; it will see the flag on next read
    end

    def interrupted?
      @interrupted
    end

    def pos
      @pos
    end

    def rewind
      @input.rewind
      @pos = 0
    end

    def rewindable?
      @input.is_a?(Tempfile) ||               # Puma, Thin
      @input.is_a?(StringIO) ||               # WEBRick, Puma, Thin
      @input.class.name.end_with?("TeeInput") # Unicorn, Passenger
    end

    def close
      # Rack input shouldn't be closed, we just support the interface
    end

    private

    def eof(length, outbuf)
      outbuf.clear if outbuf
      return nil if length

      outbuf || String.new
    end
  end
end
