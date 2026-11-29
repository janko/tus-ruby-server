# frozen-string-literal: true

require "tus/errors"

module Tus
  module Locker
    # Locks uploads within the current process, so that only one request at a
    # time can read or modify an upload. Lock state is shared by all instances
    # in the process, so creating a new instance per request is safe.
    #
    # When a lock is held, the waiting request first asks the holder to
    # release it (by calling the holder's `release` callback), then waits until
    # it's released or the timeout passes, in which case it raises
    # Tus::Locked.
    #
    # This locker doesn't coordinate between processes; use
    # Tus::Locker::Filesystem for that.
    class Memory
      Lock = Struct.new(:release, :release_requested)

      MUTEX    = Mutex.new
      RELEASED = ConditionVariable.new
      LOCKS    = {}

      # Yields while holding the lock for the given upload. Raises Tus::Locked
      # if the lock couldn't be acquired within `timeout` seconds. The
      # `release` callable is invoked when another request wants the lock.
      def lock(uid, timeout:, release: nil)
        lock = acquire(uid, timeout, release)

        begin
          yield
        ensure
          unlock(uid, lock)
        end
      end

      private

      def acquire(uid, timeout, release)
        deadline = now + timeout

        loop do
          release_holder = nil

          MUTEX.synchronize do
            holder = LOCKS[uid]

            if holder.nil?
              return LOCKS[uid] = Lock.new(release, false)
            elsif !holder.release_requested
              holder.release_requested = true
              release_holder = holder.release
            else
              remaining = deadline - now
              raise Tus::Locked, "upload #{uid} is locked" if remaining <= 0

              RELEASED.wait(MUTEX, remaining)
            end
          end

          # Called outside the mutex, because it can switch to the holder's
          # fiber, which needs the mutex to unlock.
          release_holder.call if release_holder
        end
      end

      def unlock(uid, lock)
        MUTEX.synchronize do
          LOCKS.delete(uid) if LOCKS[uid].equal?(lock)
          RELEASED.broadcast
        end
      end

      def now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
