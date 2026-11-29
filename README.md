# tus-ruby-server

A Ruby server for the [tus resumable upload protocol]. It implements the core
1.0 protocol, along with the following extensions:

* [`creation`][creation] (and `creation-defer-length`)
* [`creation-with-upload`][creation-with-upload]
* [`concatenation`][concatenation]
* [`checksum`][checksum]
* [`expiration`][expiration]
* [`termination`][termination]

## Installation

```sh
$ bundle add tus-server
```

## Usage

The gem provides a `Tus::Server` [Roda] app, which you can mount inside your
main application:

```rb
# config/routes.rb (Rails)
Rails.application.routes.draw do
  mount Tus::Server => "/files"
end
```

Then point your tus client (e.g. [tus-js-client] or [Uppy]) to this endpoint:

```js
// using tus-js-client
new tus.Upload(file, {
  endpoint: '/files',
  chunkSize: 5*1024*1024, // required unless you're using Falcon
  // ...
})
```

```js
// using Uppy
import Uppy from '@uppy/core'
import Tus from '@uppy/tus'

new Uppy().use(Tus, {
  endpoint: '/files',
  chunkSize: 5*1024*1024, // required unless you're using Falcon
})
```

By default uploaded files are stored in the `data/` directory. To attach
uploaded files to database records, see [Shrine]'s [resumable uploads
walkthrough][shrine resumable walkthrough].

### Falcon

Web servers like Puma and Unicorn only call the app once the whole request body
has been received, so the tus client must split uploads into multiple chunks.

On [Falcon], the app is called as soon as the request headers arrive, so:

* the request body is written to storage as it comes in
* an interrupted upload keeps the data received so far, so clients don't need
  to chunk uploads
* slow uploads and downloads don't block other requests

```sh
$ bundle add falcon
$ falcon serve # reads config.ru
```

To run tus-ruby-server as a standalone app, give it its own rackup file:

```rb
# tus.ru
require "tus/server"

# ... configure tus-ruby-server ...

map "/files" do
  run Tus::Server
end
```
```sh
$ falcon serve --config tus.ru
```

## Storage

### Filesystem

By default `Tus::Server` stores uploaded files in the `data/` directory. You
can configure a different directory, which will be created if it doesn't exist:

```rb
require "tus/storage/filesystem"

Tus::Server.opts[:storage] = Tus::Storage::Filesystem.new("public/tus")
```

Files get 0644 permissions and directories get 0755 by default, which you can
change:

```rb
Tus::Storage::Filesystem.new("data", permissions: 0600, directory_permissions: 0777)
```

#### Serving files

To have your frontend server (Nginx, Apache) serve files from the download
endpoint instead of the Ruby app, use the [`Rack::Sendfile`][Rack::Sendfile]
middleware:

```rb
# Rails
Rails.application.config.action_dispatch.x_sendfile_header = "X-Accel-Redirect" # Nginx
# or "X-Sendfile" for Apache and lighttpd
```
```rb
# config.ru
use Rack::Sendfile, "X-Accel-Redirect" # Nginx
# or "X-Sendfile" for Apache and lighttpd
```

### Amazon S3

`Tus::Storage::S3` uploads files to S3 using the multipart API. It requires the
[aws-sdk-s3] gem:

```sh
$ bundle add aws-sdk-s3
```

```rb
require "tus/storage/s3"

# You can omit AWS credentials if you're authenticating in other ways
Tus::Server.opts[:storage] = Tus::Storage::S3.new(
  bucket:            "my-app", # required
  access_key_id:     "abc",
  secret_access_key: "xyz",
  region:            "eu-west-1",
)
```

To store files in a subdirectory, specify a `:prefix`:

```rb
Tus::Storage::S3.new(prefix: "tus", **options)
```

The `name` and `type` upload metadata are saved as the S3 object's
`Content-Disposition` and `Content-Type`. The disposition is "inline" by
default, which you can change to "attachment" to force a download:

```rb
Tus::Storage::S3.new(disposition: "attachment", **options)
```

`:upload_options` are forwarded to [`Aws::S3::Client#create_multipart_upload`]:

```rb
Tus::Storage::S3.new(upload_options: { acl: "public-read" }, **options)
```

All other options are forwarded to [`Aws::S3::Client#initialize`]:

```rb
Tus::Storage::S3.new(
  use_accelerate_endpoint: true,
  logger: Logger.new(STDOUT),
  retry_limit: 5,
  http_open_timeout: 10,
  # ...
)
```

With [concatenation], you can set how many partial uploads are copied to the
final upload concurrently (defaults to `10`):

```rb
Tus::Storage::S3.new(concurrency: { concatenation: 20 }, **options)
```

To use an S3-compatible service (e.g. MinIO), pass its `endpoint` and
`force_path_style: true`.

#### Limits

The S3 Multipart Upload API has the following limits:

| Item                               | Specification                         |
| ----                               | -------------                         |
| Part size                          | 5 MB to 5 GB, last part can be < 5 MB |
| Maximum number of parts per upload | 10,000                                |
| Maximum object size                | 5 TB                                  |

So if your tus client chunks uploads, the chunk size must be **5 MB or
larger**. For files larger than 50 GB, the chunk size must be at least
`ceil(max_length / max_multipart_parts)`.

If your S3-compatible service has different limits, pass them in:

```rb
Tus::Storage::S3.new(limits: {
  min_part_size:       5 * 1024 * 1024,
  max_part_size:       5 * 1024 * 1024 * 1024,
  max_multipart_parts: 10_000,
  max_object_size:     5 * 1024 * 1024 * 1024,
}, **options)
```

#### Serving files

Set `:redirect_download` to have the download endpoint redirect to the S3
object URL instead of streaming the file through the app:

```rb
Tus::Server.opts[:redirect_download] = true
```

You can pass a block to customize the URL. It's evaluated in the context of the
`Tus::Server` instance, and receives options that `Tus::Storage::S3#file_url`
accepts (see [`Aws::S3::Object#get`]):

```rb
Tus::Server.opts[:redirect_download] = -> (uid, info, **options) do
  storage.file_url(uid, info, expires_in: 10, **options) # link expires after 10 seconds
end
```

### MongoDB GridFS

`Tus::Storage::Gridfs` stores files in [GridFS] using the [Mongo] gem:

```sh
$ bundle add mongo
```

```rb
require "tus/storage/gridfs"

client = Mongo::Client.new("mongodb://127.0.0.1:27017/mydb")
Tus::Server.opts[:storage] = Tus::Storage::Gridfs.new(client: client)
```

You can change the bucket prefix (defaults to `fs`) and the chunk size
(defaults to 256 KB):

```rb
Tus::Storage::Gridfs.new(client: client, prefix: "fs_temp", chunk_size: 1*1024*1024)
```

With [concatenation], the length of each partial upload except the last one
must be a multiple of `:chunk_size`.

### Other storages

A custom storage needs to implement the following interface:

```rb
def create_file(uid, info = {})            ... end
def concatenate(uid, part_uids, info = {}) ... end
def patch_file(uid, io, info = {})         ... end
def update_info(uid, info)                 ... end
def read_info(uid)                         ... end
def get_file(uid, info = {}, range: nil)   ... end
def file_url(uid, info = {}, **options)    ... end # optional
def delete_file(uid, info = {})            ... end
def expire_files(expiration_date)          ... end
```

## Hooks

You can register code to run on the following events:

* `before_create` – before the upload is created
* `after_create` – after the upload is created
* `after_finish` – after the last chunk is stored
* `after_terminate` – after the upload is deleted

Each hook receives the upload ID (`String`) and upload information
(`Tus::Info`):

```rb
Tus::Server.after_finish do |uid, info|
  uid  #=> "c0b67b04a9eccb4b1202000de628964f"
  info #=> #<Tus::Info>

  info.length        #=> 10      (Upload-Length)
  info.offset        #=> 0       (Upload-Offset)
  info.metadata      #=> {...}   (Upload-Metadata)
  info.expires       #=> #<Time> (Upload-Expires)

  info.partial?      #=> false   (Upload-Concat)
  info.final?        #=> false   (Upload-Concat)

  info.defer_length? #=> false   (Upload-Defer-Length)
end
```

Hooks are evaluated inside the `Tus::Server` (Roda) instance, so they can
access the request and response, for example to add authentication:

```rb
Tus::Server.before_create do |uid, info|
  authenticated = Authentication.call(request.headers["Authorization"])

  unless authenticated
    response.status = 403 # Forbidden
    response.write("Not authenticated")
    request.halt # return response now
  end
end
```

For hooks around every request, use Roda's [hooks][roda hooks] plugin:

```rb
Tus::Server.plugin :hooks
Tus::Server.before do
  # called before each request
end
Tus::Server.after do
  # called after each request
end
```

You can also add Rack middleware to `Tus::Server`:

```rb
Tus::Server.use SomeRackMiddleware
```

## Maximum size

File size is unlimited by default, but you can set a maximum:

```rb
Tus::Server.opts[:max_size] = 5 * 1024*1024*1024 # 5GB
```

## Expiration

Each upload gets an expiration date, which is refreshed on each PATCH request.
Uploads expire 7 days after they were last updated by default:

```rb
Tus::Server.opts[:expiration_time] = 2*24*60*60 # 2 days
```

Expired files aren't deleted automatically. Set up a recurring task that calls
`#expire_files` on the storage:

```rb
expiration_time = Tus::Server.opts[:expiration_time]
tus_storage     = Tus::Server.opts[:storage]
expiration_date = Time.now.utc - expiration_time

tus_storage.expire_files(expiration_date)
```

## Download

Tus-ruby-server also provides a GET endpoint that streams the uploaded file
from the storage. It supports [Range requests], so the file URL can be used as
`src` in `<video>` and `<audio>` tags. See the storage sections above for how
to offload serving files from the app.

The endpoint uses these `Upload-Metadata` values when they're available:

* `type` – sets the `Content-Type` response header
* `name` – sets the `Content-Disposition` response header

The disposition is "inline" by default, which you can change to "attachment"
to force a download:

```rb
Tus::Server.opts[:disposition] = "attachment"
```

## Checksum

The `checksum` extension supports SHA1, SHA256, SHA384, SHA512, MD5 and CRC32.

## Locking

HEAD, PATCH and DELETE requests lock the upload, so that two requests can't
modify it at the same time. This happens when a client loses its connection
and resumes before the server notices, especially on Falcon, where the
original request keeps waiting for data.

When a request finds the upload locked by another request in the same process,
it asks that request to stop reading its body and save what it received, then
waits for the lock. If the lock isn't released within 20 seconds, it responds
with `423 Locked`. You can change the timeout:

```rb
Tus::Server.opts[:lock_timeout] = 10 # seconds
```

With filesystem storage, uploads are locked with lock files in `data/locks/`,
which works across processes on the same host. Other storages lock only within
the current process by default. If your processes share a local disk, use lock
files with them too:

```rb
Tus::Server.opts[:locker] = Tus::Locker::Filesystem.new("tmp/tus-locks")
```

A request holding a lock in another process can't be asked to release it, so a
client resuming through a different process may get `423 Locked` until the
original request times out. When running on multiple servers, route requests
for the same upload to the same server (e.g. with sticky sessions).

A custom locker needs to implement the following interface:

```rb
# Yields while holding the lock; raises Tus::Locked after `timeout` seconds.
# Calls `release` when another request wants the lock.
def lock(uid, timeout:, release: nil) ... end
```

## Tests

```sh
$ bundle exec rake test # unit tests
$ bundle exec cucumber  # acceptance tests
```

Set `MONGO=1` to also run MongoDB tests.

## License

[MIT](/LICENSE.txt)

[Roda]: https://github.com/jeremyevans/roda
[roda hooks]: http://roda.jeremyevans.net/rdoc/classes/Roda/RodaPlugins/Hooks.html
[tus resumable upload protocol]: http://tus.io/
[tus-js-client]: https://github.com/tus/tus-js-client
[Uppy]: https://uppy.io
[creation]: http://tus.io/protocols/resumable-upload.html#creation
[creation-with-upload]: http://tus.io/protocols/resumable-upload.html#creation-with-upload
[concatenation]: http://tus.io/protocols/resumable-upload.html#concatenation
[checksum]: http://tus.io/protocols/resumable-upload.html#checksum
[expiration]: http://tus.io/protocols/resumable-upload.html#expiration
[termination]: http://tus.io/protocols/resumable-upload.html#termination
[GridFS]: https://www.mongodb.com/docs/manual/core/gridfs/
[Mongo]: https://github.com/mongodb/mongo-ruby-driver
[Shrine]: https://github.com/shrinerb/shrine
[aws-sdk-s3]: https://github.com/aws/aws-sdk-ruby/tree/master/gems/aws-sdk-s3
[`Aws::S3::Client#initialize`]: http://docs.aws.amazon.com/sdk-for-ruby/v3/api/Aws/S3/Client.html#initialize-instance_method
[`Aws::S3::Client#create_multipart_upload`]: http://docs.aws.amazon.com/sdk-for-ruby/v3/api/Aws/S3/Client.html#create_multipart_upload-instance_method
[Range requests]: https://tools.ietf.org/html/rfc7233
[Rack::Sendfile]: https://www.rubydoc.info/github/rack/rack/master/Rack/Sendfile
[`Aws::S3::Object#get`]: https://docs.aws.amazon.com/sdk-for-ruby/v3/api/Aws/S3/Object.html#get-instance_method
[shrine resumable walkthrough]: https://github.com/shrinerb/shrine/wiki/Adding-Resumable-Uploads
[Falcon]: https://github.com/socketry/falcon
