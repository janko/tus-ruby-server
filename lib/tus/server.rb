# frozen-string-literal: true

require "roda"
require "rack/rewindable_input"

require "tus/storage/filesystem"
require "tus/locker/memory"
require "tus/locker/filesystem"
require "tus/info"
require "tus/input"
require "tus/checksum"
require "tus/errors"

require "content_disposition"

require "securerandom"
require "time"

module Tus
  class Server < Roda
    SUPPORTED_VERSIONS = ["1.0.0"]
    SUPPORTED_EXTENSIONS = [
      "creation", "creation-defer-length", "creation-with-upload",
      "termination",
      "expiration",
      "concatenation",
      "checksum",
    ]
    SUPPORTED_CHECKSUM_ALGORITHMS = %w[sha1 sha256 sha384 sha512 md5 crc32]
    RESUMABLE_CONTENT_TYPE = "application/offset+octet-stream"
    HOOKS = %i[before_create after_create after_finish after_terminate]
    LOCKED_METHODS = %w[HEAD PATCH DELETE]

    opts[:max_size]          = nil
    opts[:expiration_time]   = 7*24*60*60
    opts[:disposition]       = "inline"
    opts[:redirect_download] = nil
    opts[:hooks]             = {}
    opts[:locker]            = nil
    opts[:lock_timeout]      = 20

    plugin :all_verbs
    plugin :default_headers, {"Content-Type" => ""}
    plugin :delete_empty_headers
    plugin :request_headers
    plugin :not_allowed

    HOOKS.each do |hook|
      define_singleton_method(hook) do |&block|
        opts[:hooks][hook] = block
      end

      define_method(hook) do |*args|
        instance_exec(*args, &opts[:hooks][hook]) if opts[:hooks][hook]
      end
    end

    route do |r|
      if request.headers["X-HTTP-Method-Override"]
        request.env["REQUEST_METHOD"] = request.headers["X-HTTP-Method-Override"]
      end

      response.headers.update(
        "Tus-Resumable" => SUPPORTED_VERSIONS.first,
      )

      handle_cors!
      validate_tus_resumable! unless request.options? || request.get?

      r.is ['', true] do
        # OPTIONS /
        r.options do
          response.headers.update(
            "Tus-Version"            => SUPPORTED_VERSIONS.join(","),
            "Tus-Extension"          => SUPPORTED_EXTENSIONS.join(","),
            "Tus-Max-Size"           => max_size.to_s,
            "Tus-Checksum-Algorithm" => SUPPORTED_CHECKSUM_ALGORITHMS.join(","),
          )

          no_content!
        end

        # POST /
        r.post do
          validate_upload_defer_length! if request.headers["Upload-Defer-Length"]
          validate_upload_length! unless request.headers["Upload-Concat"].to_s.start_with?("final") || request.headers["Upload-Defer-Length"]
          validate_upload_metadata! if request.headers["Upload-Metadata"]
          validate_upload_concat! if request.headers["Upload-Concat"]

          uid  = SecureRandom.hex
          info = Tus::Info.new(
            "Upload-Length"       => request.headers["Upload-Length"],
            "Upload-Offset"       => "0",
            "Upload-Defer-Length" => request.headers["Upload-Defer-Length"],
            "Upload-Metadata"     => request.headers["Upload-Metadata"],
            "Upload-Concat"       => request.headers["Upload-Concat"],
            "Upload-Expires"      => (Time.now + expiration_time).httpdate,
          )

          before_create(uid, info)

          # creation-with-upload: the request body holds the first chunk of data
          upload_data = request.content_type == RESUMABLE_CONTENT_TYPE &&
                        request.content_length != "0" &&
                        info.length != 0

          if upload_data
            error!(400, "Cannot upload data to a final upload") if info.final?
            validate_content_length!(request.content_length.to_i, info) if request.content_length
          end

          if info.final?
            length = lock_uploads(info.partial_uploads) do
              validate_partial_uploads!(info.partial_uploads).tap do
                storage.concatenate(uid, info.partial_uploads, info.to_h)
              end
            end

            info["Upload-Length"] = length.to_s
            info["Upload-Offset"] = length.to_s
          else
            storage.create_file(uid, info.to_h)
          end

          after_create(uid, info)

          # an empty upload is complete as soon as it's created
          finish_upload!(uid, info) if info.length == 0 && !info.final?

          storage.update_info(uid, info.to_h)

          if upload_data
            upload_data!(uid, info)
            storage.update_info(uid, info.to_h)
          end

          response.headers.update(info.headers)

          file_url = "#{request.url.chomp("/")}/#{uid}"
          created!(file_url)
        end
      end

      r.is String do |uid|
        # OPTIONS /{uid}
        r.options do
          response.headers.update(
            "Tus-Version"            => SUPPORTED_VERSIONS.join(","),
            "Tus-Extension"          => SUPPORTED_EXTENSIONS.join(","),
            "Tus-Max-Size"           => max_size.to_s,
            "Tus-Checksum-Algorithm" => SUPPORTED_CHECKSUM_ALGORITHMS.join(","),
          )

          no_content!
        end

        # GET /{uid}
        r.get do
          info = read_info!(uid)

          validate_upload_finished!(info)

          if redirect_download
            redirect_url = instance_exec(uid, info.to_h,
              content_type:        info.type,
              content_disposition: ContentDisposition.(disposition: opts[:disposition], filename: info.name),
              &redirect_download)

            r.redirect redirect_url
          else
            range = handle_range_request!(info.length)

            response.headers["Content-Disposition"] = ContentDisposition.(disposition: opts[:disposition], filename: info.name)
            response.headers["Content-Type"]        = info.type if info.type
            response.headers["ETag"]                = %(W/"#{uid}")

            body = storage.get_file(uid, info.to_h, range: range)

            r.halt response.finish_with_body(body)
          end
        end

        # HEAD, PATCH and DELETE run while holding the upload's lock, and read
        # the upload info only once they have it.
        lock_upload(uid) do
          info = read_info!(uid)

          # HEAD /{uid}
          r.head do
            response.headers.update(info.headers)
            response.headers["Cache-Control"] = "no-store"

            no_content!
          end

          # PATCH /{uid}
          r.patch do
            error!(403, "Cannot modify a final upload") if info.final?

            if info.defer_length? && request.headers["Upload-Length"]
              validate_upload_length!

              info["Upload-Length"]       = request.headers["Upload-Length"]
              info["Upload-Defer-Length"] = nil
            end

            validate_content_type!
            validate_upload_offset!(info)

            upload_data!(uid, info)

            storage.update_info(uid, info.to_h)
            response.headers.update(info.headers)

            no_content!
          end

          # DELETE /{uid}
          r.delete do
            storage.delete_file(uid, info.to_h)

            after_terminate(uid, info)

            no_content!
          end
        end
      end
    end

    # Yields while holding the lock for the given upload, if the request is one
    # that reads or modifies upload state (HEAD, PATCH, DELETE). If another
    # request in this process holds the lock, it's asked to stop reading its
    # request body and save what it received. Responds with 423 Locked if the
    # lock isn't released within the lock timeout.
    def lock_upload(uid, &block)
      return yield unless LOCKED_METHODS.include?(request.request_method)

      lock_uploads([uid], &block)
    end

    # Yields while holding locks for all given uploads, acquired in sorted
    # order to avoid deadlocks.
    def lock_uploads(uids, &block)
      uids = uids.uniq.sort

      acquire = uids.reverse.inject(block) do |inner, uid|
        -> { locker.lock(uid, timeout: lock_timeout, release: method(:interrupt_upload)) { inner.call } }
      end

      begin
        acquire.call
      rescue Tus::Locked
        response.headers["Retry-After"] = "1"
        error!(423, "Upload is locked by another request")
      end
    end

    # Called when another request wants the lock this request holds. Makes the
    # request body appear finished, so that the data received so far is saved
    # and the lock is released.
    def interrupt_upload
      @upload_interrupted = true
      @upload_input.interrupt! if @upload_input
    end

    def read_info!(uid)
      Tus::Info.new(storage.read_info(uid))
    rescue Tus::NotFound
      error!(404, "Upload Not Found")
    end

    # Writes the request body to the upload at its current offset, then updates
    # the offset and expiration, and finalizes the upload if it's complete.
    # Shared by PATCH and creation-with-upload POST requests.
    def upload_data!(uid, info)
      input = get_input(info)

      validate_content_length!(request.content_length.to_i, info) if request.content_length

      begin
        if request.headers["Upload-Checksum"]
          input = Rack::RewindableInput.new(input) unless input.rewindable?
          validate_upload_checksum!(input)
        end

        bytes_uploaded = storage.patch_file(uid, input, info.to_h)
      rescue Tus::MaxSizeExceeded
        validate_content_length!(input.pos, info)
      rescue Tus::NotFound
        error!(404, "Upload Not Found")
      end

      info["Upload-Offset"]  = (info.offset + bytes_uploaded).to_s
      info["Upload-Expires"] = (Time.now + expiration_time).httpdate

      finish_upload!(uid, info) if info.offset == info.length # last chunk
    end

    def finish_upload!(uid, info)
      storage.finalize_file(uid, info.to_h) if storage.respond_to?(:finalize_file)

      after_finish(uid, info)
    end

    # Wraps the Rack input (request body) into a Tus::Input object, applying a
    # size limit if one exists.
    def get_input(info)
      offset = info.offset
      total  = info.length || max_size
      limit  = total - offset if total

      @upload_input = Tus::Input.new(request.body, limit: limit)
      @upload_input.interrupt! if @upload_interrupted
      @upload_input
    end

    def validate_content_type!
      error!(415, "Invalid Content-Type header") if request.content_type != RESUMABLE_CONTENT_TYPE
    end

    def validate_tus_resumable!
      client_version = request.headers["Tus-Resumable"]

      unless SUPPORTED_VERSIONS.include?(client_version)
        response.headers["Tus-Version"] = SUPPORTED_VERSIONS.join(",")
        error!(412, "Unsupported version")
      end
    end

    def validate_upload_length!
      upload_length = request.headers["Upload-Length"]

      error!(400, "Missing Upload-Length header") if upload_length.to_s == ""
      error!(400, "Invalid Upload-Length header") if upload_length.to_s =~ /\D/
      error!(400, "Invalid Upload-Length header") if upload_length.to_i < 0

      if max_size && upload_length.to_i > max_size
        error!(413, "Upload-Length header too large")
      end
    end

    def validate_upload_offset!(info)
      upload_offset = request.headers["Upload-Offset"]

      error!(400, "Missing Upload-Offset header") if upload_offset.to_s == ""
      error!(400, "Invalid Upload-Offset header") if upload_offset =~ /\D/
      error!(400, "Invalid Upload-Offset header") if upload_offset.to_i < 0

      if upload_offset.to_i != info.offset
        error!(409, "Upload-Offset header doesn't match current offset")
      end
    end

    def validate_content_length!(size, info)
      if info.length
        error!(403, "Cannot modify completed upload") if info.offset == info.length
        error!(413, "Size of this chunk surpasses Upload-Length") if info.offset + size > info.length
      elsif max_size
        error!(413, "Size of this chunk surpasses Tus-Max-Size") if info.offset + size > max_size
      end
    end

    def validate_upload_finished!(info)
      error!(403, "Cannot download unfinished upload") unless info.length == info.offset
    end

    def validate_upload_metadata!
      upload_metadata = request.headers["Upload-Metadata"]

      keys = upload_metadata.split(",").map do |string|
        key, value = string.split(" ", 2)

        error!(400, "Invalid Upload-Metadata header") if key.nil?
        error!(400, "Invalid Upload-Metadata header") if key.ord > 127
        error!(400, "Invalid Upload-Metadata header") if key =~ /,| /

        error!(400, "Invalid Upload-Metadata header") if value =~ /[^a-zA-Z0-9+\/=]/

        key
      end

      error!(400, "Duplicate key in Upload-Metadata header") if keys.uniq.size != keys.size
    end

    def validate_upload_defer_length!
      upload_defer_length = request.headers["Upload-Defer-Length"]

      error!(400, "Invalid Upload-Defer-Length header") if upload_defer_length != "1"

      if request.headers["Upload-Length"]
        error!(400, "Upload-Length and Upload-Defer-Length headers can't both be set")
      end
    end

    def validate_upload_concat!
      upload_concat = request.headers["Upload-Concat"]

      error!(400, "Invalid Upload-Concat header") if upload_concat !~ /^(partial|final)/

      if upload_concat.start_with?("final")
        string = upload_concat.split(";").last
        string.split(" ").each do |url|
          error!(400, "Invalid Upload-Concat header") if url !~ /#{request.script_name}\/\w+$/
        end
      end
    end

    # Validates that each partial upload exists and is marked as one, and at the
    # same time calculates the sum of part lengths.
    def validate_partial_uploads!(part_uids)
      length = 0

      part_uids.each do |part_uid|
        begin
          part_info = storage.read_info(part_uid)
        rescue Tus::NotFound
          error!(400, "Partial upload not found")
        end

        part_info = Tus::Info.new(part_info)

        error!(400, "Upload is not partial") unless part_info.partial?

        unless part_info.length == part_info.offset
          error!(400, "Partial upload is not finished")
        end

        length += part_info.length
      end

      if max_size && length > max_size
        error!(400, "The sum of partial upload lengths exceeds Tus-Max-Size")
      end

      length
    end

    def validate_upload_checksum!(input)
      algorithm, checksum = request.headers["Upload-Checksum"].split(" ")

      error!(400, "Invalid Upload-Checksum header") if algorithm.nil? || checksum.nil?
      error!(400, "Invalid Upload-Checksum header") unless SUPPORTED_CHECKSUM_ALGORITHMS.include?(algorithm)

      generated_checksum = Tus::Checksum.generate(algorithm, input)
      error!(460, "Upload-Checksum value doesn't match generated checksum") if generated_checksum != checksum
    end

    # Handles partial responses requested in the "Range" header. Implementation
    # is mostly copied from Rack::File.
    def handle_range_request!(length)
      if Rack.release >= "2.0"
        ranges = Rack::Utils.get_byte_ranges(request.headers["Range"], length)
      else
        ranges = Rack::Utils.byte_ranges(request.env, length)
      end

      # we support ranged requests
      response.headers["Accept-Ranges"] = "bytes"

      if ranges.nil? || ranges.length > 1
        # no ranges, or multiple ranges (which we don't support)
        response.status = 200
        range = 0..length-1
      elsif ranges.empty?
        # unsatisfiable range
        response.headers["Content-Range"] = "bytes */#{length}"
        error!(416, "Byte range unsatisfiable")
      else
        range = ranges[0]
        response.status = 206
        response.headers["Content-Range"] = "bytes #{range.begin}-#{range.end}/#{length}"
      end

      response.headers["Content-Length"] = range.size.to_s

      range
    end

    def redirect_download
      value = opts[:redirect_download]

      if opts[:download_url]
        value ||= opts[:download_url]
        warn "[TUS-RUBY-SERVER DEPRECATION] The :download_url option has been renamed to :redirect_download."
      end

      value = storage.method(:file_url) if value == true

      value
    end

    def handle_cors!
      origin = request.headers["Origin"]

      return if origin.to_s == ""

      response.headers["Access-Control-Allow-Origin"] = origin

      if request.options?
        response.headers["Access-Control-Allow-Methods"] = "POST, GET, HEAD, PATCH, DELETE, OPTIONS"
        response.headers["Access-Control-Allow-Headers"] = "Authorization, Origin, X-Requested-With, X-Request-ID, X-HTTP-Method-Override, Content-Type, Upload-Length, Upload-Offset, Tus-Resumable, Upload-Metadata, Upload-Defer-Length, Upload-Concat, Upload-Checksum"
        response.headers["Access-Control-Max-Age"]       = "86400"
      else
        response.headers["Access-Control-Expose-Headers"] = "Upload-Offset, Location, Upload-Length, Tus-Version, Tus-Resumable, Tus-Max-Size, Tus-Extension, Upload-Metadata, Upload-Defer-Length, Upload-Concat, Upload-Expires, Tus-Checksum-Algorithm"
      end
    end

    def no_content!
      response.status = 204
      request.halt
    end

    def created!(location)
      response.status = 201
      response.headers["Location"] = location
      request.halt
    end

    def error!(status, message)
      response.status = status
      response.write(message) unless request.head?
      response.headers["Content-Type"] = "text/plain"
      request.halt
    end

    def storage
      opts[:storage] || Tus::Storage::Filesystem.new("data")
    end

    # Defaults to a filesystem locker next to filesystem storage, and to an
    # in-process locker for other storages.
    def locker
      return opts[:locker] if opts[:locker]

      if storage.is_a?(Tus::Storage::Filesystem)
        Tus::Locker::Filesystem.new(storage.directory.join("locks"))
      else
        Tus::Locker::Memory.new
      end
    end

    def lock_timeout
      opts[:lock_timeout]
    end

    def max_size
      opts[:max_size]
    end

    def expiration_time
      opts[:expiration_time]
    end

    def expiration_interval
      opts[:expiration_interval]
    end
  end
end
