Feature: Creation With Upload

  Scenario: Uploading part of the data
    When I create a file
      """
      Upload-Length: 11
      Content-Type: application/offset+octet-stream

      hello
      """
    Then I should see response status "201 Created"
    And I should see response headers
      """
      Upload-Length: 11
      Upload-Offset: 5
      """

    When I append " world" to the created file
    And I make a GET request to the created file
      """
      """
    Then I should see "hello world"

  Scenario: Uploading all of the data
    Given I've registered an after_finish hook
    When I create a file
      """
      Upload-Length: 11
      Content-Type: application/offset+octet-stream

      hello world
      """
    Then I should see response status "201 Created"
    And I should see response headers
      """
      Upload-Offset: 11
      """
    And the after_finish hook should have been called

    When I make a GET request to the created file
      """
      """
    Then I should see "hello world"

  Scenario: Deferred length
    When I make a POST request to "/files"
      """
      Tus-Resumable: 1.0.0
      Upload-Defer-Length: 1
      Content-Type: application/offset+octet-stream

      hello
      """
    Then I should see response status "201 Created"
    And I should see response headers
      """
      Upload-Offset: 5
      Upload-Defer-Length: 1
      """

  Scenario: Empty body
    When I make a POST request to "/files"
      """
      Tus-Resumable: 1.0.0
      Upload-Length: 11
      Content-Type: application/offset+octet-stream
      Content-Length: 0
      """
    Then I should see response status "201 Created"
    And I should see response headers
      """
      Upload-Offset: 0
      """

  Scenario: Body without the resumable Content-Type
    When I make a POST request to "/files"
      """
      Tus-Resumable: 1.0.0
      Upload-Length: 11
      Content-Type: text/plain

      hello
      """
    Then I should see response status "201 Created"
    And I should see response headers
      """
      Upload-Offset: 0
      """

  Scenario: Data larger than Upload-Length
    When I make a POST request to "/files"
      """
      Tus-Resumable: 1.0.0
      Upload-Length: 5
      Content-Type: application/offset+octet-stream

      hello world
      """
    Then I should see response status "413 Payload Too Large"
    And I should see "Size of this chunk surpasses Upload-Length"
    And I should not see "Location" response header

  Scenario: Data larger than Tus-Max-Size with deferred length
    Given I've set max size to 5
    When I make a POST request to "/files"
      """
      Tus-Resumable: 1.0.0
      Upload-Defer-Length: 1
      Content-Type: application/offset+octet-stream

      hello world
      """
    Then I should see response status "413 Payload Too Large"
    And I should see "Size of this chunk surpasses Tus-Max-Size"

  Scenario: Correct Upload-Checksum
    When I make a POST request to "/files"
      """
      Tus-Resumable: 1.0.0
      Upload-Length: 11
      Content-Type: application/offset+octet-stream
      Upload-Checksum: sha1 Kq5sNclPz7QV2+lfQIuc6R7oRu0=

      hello world
      """
    Then I should see response status "201 Created"
    And I should see response headers
      """
      Upload-Offset: 11
      """

  Scenario: Incorrect Upload-Checksum
    Given I've registered an after_terminate hook
    When I make a POST request to "/files"
      """
      Tus-Resumable: 1.0.0
      Upload-Length: 11
      Content-Type: application/offset+octet-stream
      Upload-Checksum: sha1 foobar

      hello world
      """
    Then I should see response status "460 Checksum Mismatch"
    And I should not see "Location" response header
    And no upload should exist
    And the after_terminate hook should have been called

  Scenario: Data larger than Upload-Length with chunked encoding
    When I make a POST request to "/files"
      """
      Tus-Resumable: 1.0.0
      Upload-Length: 5
      Content-Type: application/offset+octet-stream
      Transfer-Encoding: chunked

      hello world
      """
    Then I should see response status "413 Payload Too Large"
    And I should not see "Location" response header
    And no upload should exist

  Scenario: Final upload
    Given I've created a file
      """
      Upload-Length: 5
      Upload-Concat: partial
      """
    When I make a POST request to "/files"
      """
      Tus-Resumable: 1.0.0
      Upload-Concat: final;/files/foo
      Content-Type: application/offset+octet-stream

      hello
      """
    Then I should see response status "400 Bad Request"
    And I should see "Cannot upload data to a final upload"
