# frozen-string-literal: true

module Tus
  Error           = Class.new(StandardError)
  NotFound        = Class.new(Error)
  MaxSizeExceeded = Class.new(Error)
  Locked          = Class.new(Error)
  Interrupted     = Class.new(Error)
end
