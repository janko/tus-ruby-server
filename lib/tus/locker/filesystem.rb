# frozen-string-literal: true

require "tus/locker/memory"
require "tus/errors"

require "pathname"

module Tus
  module Locker
    # Locks uploads across processes on the same host, using `flock` on a lock
    # file per upload. Within a process it goes through Tus::Locker::Memory
    # first, so a request can ask an in-process holder to release the lock.
    # A holder in another process can't be asked; the request waits for it
    # until the timeout.
    #
    # Lock files are removed when the lock is released. Use a directory on a
    # local disk, as `flock` is unreliable on network filesystems like NFS.
    class Filesystem
      attr_reader :directory

      def initialize(directory, poll_interval: 0.1)
        @directory     = Pathname(directory)
        @poll_interval = poll_interval

        @directory.mkpath
      end

      # Yields while holding the lock for the given upload. Raises Tus::Locked
      # if the lock couldn't be acquired within `timeout` seconds.
      def lock(uid, timeout:, release: nil)
        deadline = now + timeout

        Memory.new.lock(uid, timeout: timeout, release: release) do
          file = acquire(uid, deadline)

          begin
            yield
          ensure
            # Remove the lock file while still holding the lock; waiters that
            # opened it notice the path changed and open it again.
            begin
              lock_path(uid).unlink
            rescue Errno::ENOENT
            end

            file.close
          end
        end
      end

      private

      def acquire(uid, deadline)
        path = lock_path(uid)

        loop do
          file = File.open(path, File::RDWR | File::CREAT, 0644)

          until file.flock(File::LOCK_EX | File::LOCK_NB)
            if now >= deadline
              file.close
              raise Tus::Locked, "upload #{uid} is locked"
            end

            sleep @poll_interval
          end

          return file if same_file?(path, file)

          # The holder removed the lock file after we opened it, so our lock
          # is on a deleted file. Try again with the current one.
          file.close
        end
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
end
