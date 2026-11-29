require "test_helper"
require "rack/mock"
require "fileutils"
require "timeout"

begin
  require "async"
rescue LoadError
end

describe "Tus::Server upload locking" do
  # Request body which hands out chunks as the test pushes them, and blocks the
  # reading thread in between, like a client that's slow or disconnected.
  class QueueInput
    def initialize
      @chunks = Queue.new
    end

    def push(chunk)
      @chunks << chunk
    end

    def read(length = nil, outbuf = nil)
      chunk = @chunks.pop
      outbuf ? outbuf.replace(chunk.to_s) : chunk
    end
  end

  # Request body backed by a pipe, which returns whatever data is available,
  # and blocks the reading fiber in the fiber scheduler while waiting.
  class PipeInput
    def initialize(io)
      @io = io
    end

    def read(length = nil, outbuf = nil)
      @io.readpartial(length || 16*1024, outbuf)
    rescue EOFError
      outbuf.clear if outbuf
      length ? nil : ""
    end
  end

  before do
    @app = Class.new(Tus::Server)
    @app.opts[:storage]      = Tus::Storage::Filesystem.new("data")
    @app.opts[:lock_timeout] = 2
  end

  after do
    FileUtils.rm_rf("data")
  end

  def create_upload(length)
    response = Rack::MockRequest.new(@app).post("/",
      "HTTP_TUS_RESUMABLE"  => "1.0.0",
      "HTTP_UPLOAD_LENGTH"  => length.to_s,
    )
    assert_equal 201, response.status

    response.location.split("/").last
  end

  def patch(uid, input, offset: 0)
    env = Rack::MockRequest.env_for("/#{uid}",
      :method              => "PATCH",
      :input               => input,
      "CONTENT_TYPE"       => "application/offset+octet-stream",
      "HTTP_TUS_RESUMABLE" => "1.0.0",
      "HTTP_UPLOAD_OFFSET" => offset.to_s,
    )
    env.delete("CONTENT_LENGTH") # a streamed body of unknown length

    Rack::MockResponse.new(*@app.call(env))
  end

  def head(uid)
    Rack::MockRequest.new(@app).request("HEAD", "/#{uid}", "HTTP_TUS_RESUMABLE" => "1.0.0")
  end

  def wait_until(timeout: 2)
    Timeout.timeout(timeout) { sleep 0.01 until yield }
  end

  def release_requested?(uid)
    Tus::Locker::Memory::MUTEX.synchronize do
      lock = Tus::Locker::Memory::LOCKS[uid]
      lock && lock.release_requested
    end
  end

  it "makes a request wait for the lock, and asks the holder to stop reading" do
    uid   = create_upload(100)
    input = QueueInput.new
    input.push("hello")

    patch_thread = Thread.new { patch(uid, input) }

    # the PATCH has saved nothing yet and is waiting for the next chunk
    wait_until { Tus::Locker::Memory::LOCKS.key?(uid) }
    head_thread = Thread.new { head(uid) }

    # the waiting request asked the holder to release; the holder is still
    # blocked in a read, and stops at its next one
    wait_until { release_requested?(uid) }
    input.push(" world")

    patch_response = patch_thread.value
    head_response  = head_thread.value

    assert_equal 204,  patch_response.status
    assert_equal "11", patch_response.headers["Upload-Offset"]
    assert_equal 204,  head_response.status
    assert_equal "11", head_response.headers["Upload-Offset"]
  end

  it "responds with 423 Locked when the lock isn't released in time" do
    @app.opts[:lock_timeout] = 0.2

    uid   = create_upload(100)
    input = QueueInput.new

    patch_thread = Thread.new { patch(uid, input) }
    wait_until { Tus::Locker::Memory::LOCKS.key?(uid) }

    response = head(uid)

    assert_equal 423, response.status
    assert_equal "1", response.headers["Retry-After"]
  ensure
    input.push(nil) if input
    patch_thread.join if patch_thread
  end

  it "keeps a final concatenation from using a partial upload that's being written" do
    @app.opts[:lock_timeout] = 0.2

    response = Rack::MockRequest.new(@app).post("/",
      "HTTP_TUS_RESUMABLE" => "1.0.0",
      "HTTP_UPLOAD_LENGTH" => "5",
      "HTTP_UPLOAD_CONCAT" => "partial",
    )
    partial_uid = response.location.split("/").last

    input = QueueInput.new
    patch_thread = Thread.new { patch(partial_uid, input) }
    wait_until { Tus::Locker::Memory::LOCKS.key?(partial_uid) }

    response = Rack::MockRequest.new(@app).post("/",
      "HTTP_TUS_RESUMABLE" => "1.0.0",
      "HTTP_UPLOAD_CONCAT" => "final;/#{partial_uid}",
    )

    assert_equal 423, response.status
  ensure
    input.push(nil) if input
    patch_thread.join if patch_thread
  end

  it "interrupts a request that's waiting for data in the fiber scheduler" do
    skip "async isn't available" unless defined?(Async)

    uid = create_upload(100)
    reader, writer = IO.pipe

    patch_response = head_response = nil

    Timeout.timeout(5) do
      Async do |task|
        patch_task = task.async { patch(uid, PipeInput.new(reader)) }

        writer.write("hello")
        # let the PATCH save "hello" and block waiting for more data
        sleep 0.1

        # the writer stays open, as if the client stalled; the HEAD request
        # makes the PATCH stop waiting and save what it has
        head_response  = head(uid)
        patch_response = patch_task.wait
      end
    end

    assert_equal 204, patch_response.status
    assert_equal "5", patch_response.headers["Upload-Offset"]
    assert_equal 204, head_response.status
    assert_equal "5", head_response.headers["Upload-Offset"]
  ensure
    writer.close if writer
    reader.close if reader
  end

  it "saves the data received before the client stopped sending" do
    uid    = create_upload(100)
    chunks = ["hello"]

    input = Object.new
    input.define_singleton_method(:read) do |length = nil, outbuf = nil|
      # Falcon raises IO::TimeoutError when the client stops sending data
      chunk = chunks.shift or raise IO::TimeoutError, "Timeout while waiting for IO"
      outbuf ? outbuf.replace(chunk) : chunk
    end

    response = patch(uid, input)

    assert_equal 204, response.status
    assert_equal "5", response.headers["Upload-Offset"]
    assert_equal "5", head(uid).headers["Upload-Offset"]
  end

  it "doesn't lock GET requests" do
    @app.opts[:lock_timeout] = 0.2

    uid     = create_upload(0)
    holding = Queue.new
    finish  = Queue.new

    holder = Thread.new do
      Tus::Locker::Filesystem.new("data/locks").lock(uid, timeout: 1) do
        holding << true
        finish.pop
      end
    end
    holding.pop

    assert_equal 200, Rack::MockRequest.new(@app).get("/#{uid}").status
    assert_equal 423, head(uid).status
  ensure
    finish << true if finish
    holder.join if holder
  end
end
