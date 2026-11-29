# frozen-string-literal: true

require "tus/errors"

require "pathname"
require "tmpdir"

module Tus
  # Locks uploads, so that only one request at a time can read or modify an
  # upload. It uses `flock` on a lock file per upload, which works across
  # threads, fibers and processes on the same host.
  #
  # A request waiting for the lock asks the holder to release it, by calling
  # the holder's `release` callback. Only a holder in the same process can be
  # asked; a holder in another process is waited for until the timeout.
  #
  # Lock files are removed when the lock is released. Use a directory on a
  # local disk, as `flock` is unreliable on network filesystems like NFS.
  class Locker
    MUTEX   = Mutex.new
    HOLDERS = {} # uid => release callback of the request holding the lock

    attr_reader :directory

    def initialize(directory = File.join(Dir.tmpdir, "tus-locks"), poll_interval: 0.05)
      @directory     = Pathname(directory)
      @poll_interval = poll_interval
    end

    # Yields while holding the lock for the given upload. Raises Tus::Locked
    # if the lock couldn't be acquired within `timeout` seconds. The `release`
    # callable is invoked when another request wants the lock.
    def lock(uid, timeout:, release: nil)
      file = acquire(uid, timeout)

      begin
        MUTEX.synchronize { HOLDERS[uid] = release }
        yield
      ensure
        MUTEX.synchronize { HOLDERS.delete(uid) }

        # Remove the lock file while still holding the lock; waiters that
        # opened it notice the path changed and open it again.
        begin
          lock_path(uid).unlink
        rescue Errno::ENOENT
        end

        file.close
      end
    end

    private

    def acquire(uid, timeout)
      deadline = now + timeout
      path     = lock_path(uid)

      loop do
        directory.mkpath # each time, as temporary directories get cleaned up
        file = File.open(path, File::RDWR | File::CREAT, 0644)

        until file.flock(File::LOCK_EX | File::LOCK_NB)
          if now >= deadline
            file.close
            raise Tus::Locked, "upload #{uid} is locked"
          end

          request_release(uid)
          sleep @poll_interval
        end

        return file if same_file?(path, file)

        # The holder removed the lock file after we opened it, so our lock
        # is on a deleted file. Try again with the current one.
        file.close
      end
    end

    # Asks the holder to release the lock, if it's in this process and hasn't
    # been asked yet.
    def request_release(uid)
      release = MUTEX.synchronize { HOLDERS.delete(uid) }

      # Called outside the mutex, because it can switch to the holder's fiber,
      # which needs the mutex to unlock.
      release.call if release
    end

    def same_file?(path, file)
      current = File.stat(path)
      locked  = file.stat

      current.dev == locked.dev && current.ino == locked.ino
    rescue Errno::ENOENT
      false
    end

    def lock_path(uid)
      directory.join("#{uid}.lock")
    end

    def now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
