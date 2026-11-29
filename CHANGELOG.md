## HEAD

* Delete the upload and call the `after_terminate` hook when the data of a creation request is rejected, as the client never receives its URL (@janko)

* Save data at the upload offset in GridFS storage, so data left by a failed request no longer corrupts the upload (@janko)

* Don't send an invalid `Range` header in `S3#get_file` for empty uploads (@janko)

* Don't include the query string of the creation request in the `Location` header (@janko)

* Respond with `413 Payload Too Large` instead of raising `NoMethodError` when a request with `Upload-Checksum` and without `Content-Length` has too much data (@janko)

* Parse `Upload-Length` with leading zeros as decimal, instead of as octal or raising `ArgumentError` (@janko)

* Fix `TypeError` in `Gridfs#patch_file` for a request without data when the last GridFS chunk is incomplete (@janko)

* Fix `S3#patch_file` uploading empty parts forever when a deferred-length upload is given a length of `0` (@janko)

* Accept a PATCH request without data that sets `Upload-Length` on a deferred-length upload which already has all its data (@janko)

* Respond with `403 Forbidden` to every PATCH request to a completed upload, instead of calling the `after_finish` hook again for an empty request without `Content-Length` (@janko)

* Fix `NoMethodError` for PATCH requests without a Rack input, which Rack 3 allows for requests without a body (@janko)

* Drop Unicorn support (@janko)

* Remove deprecated `:download_url` server option, and `:thread_count` and `:concurrency` S3 storage options (@janko)

* Fix `LoadError` on Ruby 3.4+ when the `base64` gem isn't in the bundle (@janko)

* Respond with `404 Not Found` instead of raising for upload ids that aren't made of word characters, like `..` (@janko)

* Reject `Upload-Metadata` keys with non-ASCII characters after the first one (@janko)

* Use `type` metadata and ignore invalid media types for the content type in `Gridfs#create_file` (@janko)

* Require `mongo` 2.6 or newer in GridFS storage (@janko)

* Remove unused `Tus::Checksum#match?`, `Tus::Info#remaining_length` and `Tus::Input::Unicorn` (@janko)

* Respond with `403 Forbidden` to every PATCH request to a final upload (@janko)

* Reject `Upload-Defer-Length` values other than `1`, creation requests with both `Upload-Length` and `Upload-Defer-Length`, and duplicate `Upload-Metadata` keys (@janko)

* Ignore `type` metadata that isn't a valid media type, because it's used in the `Content-Type` header (@janko)

* Allow the `Upload-Checksum` request header and expose the `Upload-Expires` and `Tus-Checksum-Algorithm` response headers in CORS (@janko)

* Finalize empty uploads on creation and call the `after_finish` hook for them, and create an empty object for them in S3 storage (@janko)

* Require Ruby 3.2 or newer (@janko)

* Save the data received so far when a client disconnects or times out mid-request on Falcon (@janko)

* Lock uploads during HEAD, PATCH and DELETE requests, and ask in-process lock holders to save what they received and release the lock (@janko)

* Add `:locker` and `:lock_timeout` options, with `Tus::Locker` locking uploads through lock files (@janko)

* Write data at the upload offset in filesystem storage, so overlapping retries don't duplicate data (@janko)

* Replace the info file atomically in filesystem storage (@janko)

* Add `creation-with-upload` extension, which accepts upload data in the creation request (@janko)

* Add `:disposition` option to S3 storage for the `Content-Disposition` of S3 objects (@janko)

* Fix `S3#get_file` yielding response headers on newer `aws-sdk-s3` versions (@janko)

* Fix creating GridFS uploads with newer `mongo` versions (@janko)

* Don't use a thread pool in `S3#concatenate` (@janko)

## 2.3.0 (2019-05-14)

* Allow uploading files larger than 50 GB to S3 storage by scaling the part size according to upload length (@janko)

* Allow S3 limits to be overriden via the `:limits` option (@janko)

* Reject uploads larger than 5 TB in `S3#create_file` (@janko)

* Remove superfluous `#head_object` operation from `S3#concatenate` (@janko)

* Validate that partial uploads are finished on the concatenation request (@janko)

* Unparallelize validating partial uploads for concatentation (@janko)

* Move total length calculation for concatenation into `Tus::Server` (@janko)

* Allow `Upload-Concat` and `Upload-Defer-Length` headers in CORS headers (@janko)

* Always override `:content_disposition` option with the value from `:upload_options` in `S3#create_file` (@janko)

* Apply `name`/`type` metadata to `:content_type`/`:content_disposition` options in `S3#create_file` (@janko)

* Use `content_disposition` gem for `:content_disposition` option in `S3#create_file` (@janko)

* Remove checks whether multipart upload was successfully aborted in S3 storage (@janko)

* Don't return any `Content-Type` when type is not specified in metadata (@janko)

* Add `ETag` header to download endpoint to prevent `Rack::ETag` buffering file content (@janko)

* Take `:prefix` into account in `Tus::Storage::S3#expire_files` (@janko)

## 2.2.1 (2018-12-19)

* Use `content_disposition` gem to generate `Content-Disposition` in download endpoint (@janko)

## 2.2.0 (2018-12-02)

* Add `before_create`, `after_create`, `after_finish`, and `after_terminate` hooks (@janko)

* Rename `Tus::Info#concatenation?` to `Tus::Info#final?` (@janko)

* Use `Storage#concurrency` for parallelized retrieval of partial uploads in `Upload-Concat` validation (@janko)

* Replace `:thread_count` with `:concurrency` in S3 storage (@janko)

* Validate that sum of partial uploads doesn't exceed `Tus-Max-Size` on concatenation (@janko)

* Drop MRI 2.2 support (@janko)

* Accept absolute URLs of partial uploads when creating a final upload (@janko)

## 2.1.2 (2018-10-21)

* Make tus-ruby-server fully work with non-rewindable Rack input (@janko)

## 2.1.1 (2018-05-26)

* Rename `:download_url` option to `:redirect_download` (@janko)

## 2.1.0 (2018-05-15)

* Add `:download_url` server option for redirecting to a download URL (@janko)

* Allow application servers to serve files stored on disk via the `Rack::Sendfile` middleware (@janko)

* Reject `Upload-Metadata` which contains key-value pairs separated by spaces (@janko)

* Don't overwite info file if it already exists in `Tus::Storage::FileSystem` (@janko)

## 2.0.2 (2017-12-24)

* Handle `name` and `type` metadata for Uppy compatibility (@janko)

## 2.0.1 (2017-11-13)

* Add back support for Roda 2.x (@janko)

## 2.0.0 (2017-11-13)

* Upgrade to Roda 3 (@janko)

* Remove deprecated support for aws-sdk 2.x in `Tus::Storage::S3` (@janko)

* Drop official support for MRI 2.1 (@janko)

* Add generic `Tus::Response` class that storages can use (@janko)

* Remove `Tus::Response#length` (@janko)

* Remove deprecated Goliath integration (@janko)

* Return `400 Bad Request` instead of `404 Not Found` when some partial uploads are missing in a concatenation request (@janko)

* Use Rack directly instead of Roda's `streaming` plugin for downloding (@janko)

## 1.2.1 (2017-11-05)

* Improve communication when handling `aws-sdk 2.x` fallback in `Tus::Storage::S3` (@janko)

## 1.2.0 (2017-09-18)

* Deprecate `aws-sdk` 2.x in favour of the new `aws-sdk-s3` gem (@janko)

## 1.1.3 (2017-09-17)

* Return `Accept-Ranges: bytes` response header in download endpoint (@janko)

## 1.1.2 (2017-09-12)

* Add support for the new `aws-sdk-s3` gem (@janko)

## 1.1.1 (2017-07-23)

* Restore backwards compatibility with MRI 2.1 and MRI 2.2 that was broken in previous release (@janko)

## 1.1.0 (2017-07-23)

* Ignore retryable networking errors in `Tus::Storage::S3#patch_file` for resiliency (@janko)

* Deprecate `Tus::Server::Goliath` in favour of [goliath-rack_proxy](https://github.com/janko/goliath-rack_proxy) (@janko)

* Reduce string allocations in MRI 2.3+ with `frozen-string-literal: true` magic comments (@janko)

## 1.0.0 (2017-07-17)

* Add Goliath integration (@janko)

* [BREAKING] Save data in `"#{uid}"` instead of `"#{uid}.file"` in `Tus::Storage::Filesystem` (@janko)

* Modify S3 storage to cache chunks into memory instead of disk, which reduces disk IO (@janko)

* [BREAKING] Require each storage to return the number of bytes uploaded in `#patch_file` (@janko)

* Make S3 storage upload all received data from `tus-js-client` that doesn't have max chunk size configured (@janko)

* Verify that all partial uploads have `Upload-Concat: partial` before concatenation (@janko)

* Include CORS and tus response headers in 404 responses (@janko)

* Improve streaming on dynamic Rack inputs such as `Unicorn::TeeInput` for S3 and Gridfs storage (@janko)

* Terminate HTTP connection to S3 when response is closed (@janko)

* Allow `Transfer-Encoding: chunked` to be used, meaning `Content-Length` can be blank (@janko)

* Remove newlines from the base64-encoded CRC32 signature (@janko)

* Lazily require `digest`, `zlib`, and `base64` standard libraries (@janko)

## 0.10.2 (2017-04-19)

* Allow empty metadata values in `Upload-Metadata` header (@lysenkooo)

## 0.10.1 (2017-04-13)

* Fix download endpoint returning incorrect response body in some cases in development (@janko)

* Remove `concatenation-unfinished` from list of supported extensions (@janko)

## 0.10.0 (2017-03-27)

* Fix invalid `Content-Disposition` header in GET requests to due mutation of `Tus::Server.opts[:disposition]` (@janko)

* Make `Response` object from `Tus::Server::S3` also respond to `#close` (@janko)

* Don't return `Content-Type` header when there is no content returned (@janko)

* Return `Content-Type: text/plain` when returning errors (@janko)

* Return `Content-Type: application/octet-stream` by default in the GET endpoint (@janko)

* Make UNIX permissions configurable via `:permissions` and `:directory_permissions` in `Tus::Storage::Filesystem` (@janko)

* Apply UNIX permissions `0644` for files and `0777` for directories in `Tus::Storage::Filesystem` (@janko)

* Fix `creation-defer-length` feature not working with unlimited upload size (@janko)

* Make the filesize of accepted uploads unlimited by default (@janko)

* Modify tus server to call `Storage#finalize_file` when the last chunk was uploaded (@janko)

* Don't require length of uploaded chunks to be a multiple of `:chunkSize` in `Tus::Storage::Gridfs` (@janko)

* Don't infer `:chunkSize` from first uploaded chunk in `Tus::Storage::Gridfs` (@janko)

* Add `#length` to `Response` objects returned from `Storage#get_file` (@janko)

## 0.9.1 (2017-03-24)

* Fix `Tus::Storage::S3` not properly supporting the concatenation feature (@janko)

## 0.9.0 (2017-03-24)

* Add Amazon S3 storage under `Tus::Storage::S3` (@janko)

* Make the checksum feature actually work by generating the checksum correctly (@janko)

* Make `Content-Disposition` header on the GET endpoint configurable (@janko)

* Change `Content-Disposition` header on the GET endpoint from "attachment" to "inline" (@janko)

* Delegate concatenation logic to individual storages, allowing the storages to implement it much more efficiently (@janko)

* Allow storages to save additional information in the info hash (@janko)

* Don't automatically delete expired files, instead require the developer to call `Storage#expire_files` in a recurring task (@janko)

* Delegate expiration logic to the individual storages, allowing the storages to implement it much more efficiently (@janko)

* Modify storages to raise `Tus::NotFound` when file wasn't found (@janko)

* Add `Tus::Error` which storages can use (@janko)

* In `Tus::Storage::Gridfs` require that each uploaded chunk except the last one can be distributed into even Mongo chunks (@janko)

* Return `403 Forbidden` in the GET endpoint when attempting to download an unfinished upload (@janko)

* Allow client to send `Upload-Length` on any PATCH request when `Upload-Defer-Length` is used (@janko)

* Support `Range` requests in the GET endpoint (@janko)

* Stream file content in the GET endpoint directly from the storage (@janko)

* Update `:length`, `:uploadDate` and `:contentType` Mongo fields on each PATCH request (@janko)

* Insert all sub-chunks in a single Mongo operation in `Tus::Storage::Gridfs` (@janko)

* Infer Mongo chunk size from the size of the first uploaded chunk (@janko)

* Add `:chunk_size` option to `Tus::Storage::Gridfs` (@janko)

* Avoid reading the whole request body into memory by doing streaming uploads (@janko)

## 0.2.0 (2016-11-23)

* Refresh `Upload-Expires` for the file after each PATCH request (@janko)

## 0.1.1 (2016-11-21)

* Support Rack 1.x in addition to Rack 2.x (@janko)

* Don't return 404 when deleting a non-existing file (@janko)

* Return 204 for OPTIONS requests even when the file is missing (@janko)

* Make sure that none of the "empty status codes" return content (@janko)
