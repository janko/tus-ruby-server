require "test_helper"
require "fileutils"
require "timeout"

[Tus::Locker::Memory, Tus::Locker::Filesystem].each do |locker_class|
  describe locker_class do
    before do
      @locker = locker_class == Tus::Locker::Filesystem ? locker_class.new("data/locks") : locker_class.new
    end

    after do
      FileUtils.rm_rf("data")
    end

    it "yields and returns the block's result" do
      assert_equal :result, @locker.lock("foo", timeout: 1) { :result }
    end

    it "allows locking again after the lock is released" do
      @locker.lock("foo", timeout: 1) {}
      assert_equal :again, @locker.lock("foo", timeout: 1) { :again }
    end

    it "releases the lock when the block raises" do
      assert_raises(RuntimeError) { @locker.lock("foo", timeout: 1) { raise "boom" } }
      assert_equal :again, @locker.lock("foo", timeout: 1) { :again }
    end

    it "doesn't block locks of other uploads" do
      @locker.lock("foo", timeout: 1) do
        assert_equal :bar, @locker.lock("bar", timeout: 0.1) { :bar }
      end
    end

    it "asks the holder to release, and waits until it does" do
      holding  = Queue.new
      released = Queue.new
      events   = []

      holder = Thread.new do
        @locker.lock("foo", timeout: 1, release: -> { released << true }) do
          holding << true
          released.pop
          events << :holder_done
        end
      end

      holding.pop
      @locker.lock("foo", timeout: 1) { events << :waiter_locked }
      holder.join

      assert_equal [:holder_done, :waiter_locked], events
    end

    it "raises Tus::Locked when the lock isn't released in time" do
      holding = Queue.new
      finish  = Queue.new

      holder = Thread.new do
        @locker.lock("foo", timeout: 1) do
          holding << true
          finish.pop
        end
      end

      holding.pop
      assert_raises(Tus::Locked) { @locker.lock("foo", timeout: 0.2) {} }

      finish << true
      holder.join
    end
  end
end

describe Tus::Locker::Filesystem do
  before do
    @locker = Tus::Locker::Filesystem.new("data/locks", poll_interval: 0.01)
  end

  after do
    FileUtils.rm_rf("data")
  end

  it "creates the directory" do
    assert File.directory?("data/locks")
  end

  it "removes the lock file when released" do
    @locker.lock("foo", timeout: 1) do
      assert File.exist?("data/locks/foo.lock")
    end

    refute File.exist?("data/locks/foo.lock")
  end

  it "locks across processes" do
    skip "fork isn't supported" unless Process.respond_to?(:fork) && RUBY_ENGINE == "ruby"

    locked_reader, locked_writer = IO.pipe
    finish_reader, finish_writer = IO.pipe

    pid = fork do
      locked_reader.close
      finish_writer.close

      @locker.lock("foo", timeout: 1) do
        locked_writer.puts "locked"
        finish_reader.gets
      end

      exit!(0)
    end

    locked_writer.close
    finish_reader.close
    locked_reader.gets

    assert_raises(Tus::Locked) { @locker.lock("foo", timeout: 0.2) {} }

    finish_writer.puts "finish"
    assert_equal :locked, @locker.lock("foo", timeout: 2) { :locked }
  ensure
    Process.wait(pid) if pid
  end
end
