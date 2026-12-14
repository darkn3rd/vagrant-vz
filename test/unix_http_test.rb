# frozen_string_literal: true

require "socket"
require "tmpdir"
require "test_helper"
require "vagrant-vz/unix_http"

class UnixHttpTest < Minitest::Test
  Http = VagrantPlugins::VZ::UnixHttp

  # Serves one canned response on a fresh unix socket, and returns what the
  # client sent.
  def serve(response)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "api.sock")
      server = UNIXServer.new(path)
      received = nil
      thread = Thread.new do
        conn = server.accept
        received = conn.readpartial(4096)
        conn.write(response)
        conn.close
      end
      result = yield path
      thread.join
      return [result, received]
    ensure
      server&.close
    end
  end

  def test_returns_the_body_and_sends_json
    body, sent = serve("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n{}") do |path|
      Http.request(path, "POST", "/x", { a: 1 })
    end
    assert_equal "{}", body
    assert_match %r{\APOST /x HTTP/1\.1\r\n}, sent
    assert_includes sent, %({"a":1})
  end

  def test_decodes_chunked_bodies
    reply = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n2\r\nde\r\n0\r\n\r\n"
    body, = serve(reply) { |path| Http.request(path, "GET", "/") }
    assert_equal "abcde", body
  end

  def test_error_status_raises_with_status_and_body
    error = nil
    serve("HTTP/1.1 500 Internal\r\nContent-Length: 4\r\n\r\nboom") do |path|
      error = assert_raises(Http::Error) { Http.request(path, "GET", "/") }
    end
    assert_equal 500, error.status
    assert_includes error.message, "boom"
  end

  def test_missing_socket_raises
    assert_raises(Http::Error) { Http.request("/nonexistent/api.sock", "GET", "/") }
  end
end
