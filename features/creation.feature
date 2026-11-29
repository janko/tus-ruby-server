Feature: Creation

  Scenario: Valid Upload-Length
    When I make a POST request to "/files"
      """
      Tus-Resumable: 1.0.0
      Upload-Length: 100
      """
    Then I should see response status "201 Created"
    And "Location" response header should match "^http://localhost/files/\w+$"
    And I should not see "Content-Type" response header

  Scenario: Upload-Length with leading zeros
    Given I've created a file
      """
      Upload-Length: 09
      """
    When I make a PATCH request to the created file
      """
      Tus-Resumable: 1.0.0
      Upload-Offset: 0
      Content-Type: application/offset+octet-stream

      123456789
      """
    Then I should see response status "204 No Content"
    And I should see response headers
      """
      Upload-Offset: 9
      """

    When I make a GET request to the created file
      """
      """
    Then I should see response status "200 OK"
    And I should see "123456789"

  Scenario: Query string in the URL
    When I make a POST request to "/files?token=abc"
      """
      Tus-Resumable: 1.0.0
      Upload-Length: 100
      """
    Then I should see response status "201 Created"
    And "Location" response header should match "^http://localhost/files/\w+$"

  Scenario: Invalid Upload-Length
    When I make a POST request to "/files"
      """
      Tus-Resumable: 1.0.0
      Upload-Length: foo
      """
    Then I should see response status "400 Bad Request"

    When I make a POST request to "/files"
      """
      Tus-Resumable: 1.0.0
      Upload-Length: -1
      """
    Then I should see response status "400 Bad Request"

  Scenario: Too large Upload-Length
    Given I've set max size to 10
    When I make a POST request to "/files"
      """
      Tus-Resumable: 1.0.0
      Upload-Length: 100
      """
    Then I should see response status "413 Request entity too large"

  Scenario: Missing Tus-Resumable
    When I make a POST request to "/files"
      """
      Upload-Length: 100
      """
    Then I should see response status "412 Precondition Failed"
