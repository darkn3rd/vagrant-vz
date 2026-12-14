# frozen_string_literal: true

require "json"
require "socket"
require "timeout"

module VagrantPlugins
  module VZ
    # Minimal HTTP/1.1 client over a unix socket, for vfkit's REST API and
    # gvproxy's services API. Neither needs more than one request per
    # connection, so every request sends "Connection: close" and reads to EOF.
    module UnixHttp
      class Error < StandardError
        attr_reader :status

        def initialize(message, status: nil)
          super(message)
          @status = status
        end
      end

      module_function

      # Returns the response body. Raises UnixHttp::Error when the socket
      # can't be reached, the reply is malformed, or the status isn't 2xx.
      def request(socket_path, method, path, body = nil, timeout: 5)
        payload = body.nil? ? "" : JSON.dump(body)
        raw = Timeout.timeout(timeout) do
          UNIXSocket.open(socket_path.to_s) do |sock|
            sock.write("#{method} #{path} HTTP/1.1\r\nHost: localhost\r\n" \
                       "Content-Type: application/json\r\nContent-Length: #{payload.bytesize}\r\n" \
                       "Connection: close\r\n\r\n#{payload}")
            sock.read
          end
        end
        parse(raw)
      rescue SystemCallError, IOError, Timeout::Error => e
        raise Error, "#{socket_path}: #{e.message}"
      end

      def parse(raw)
        head, body = raw.to_s.split("\r\n\r\n", 2)
        status = head.to_s[%r{\AHTTP/1\.\d (\d{3})}, 1].to_i
        raise Error, "no HTTP response" if status.zero?

        body = dechunk(body.to_s) if head =~ /^transfer-encoding:\s*chunked/i
        body = body.to_s
        raise Error.new("HTTP #{status}: #{body.strip}", status: status) unless (200..299).cover?(status)

        body
      end

      def dechunk(body)
        out = +""
        until body.empty?
          size_line, body = body.split("\r\n", 2)
          size = size_line.to_i(16)
          break if size.zero? || body.nil?

          out << body.byteslice(0, size)
          body = body.byteslice(size + 2..) || ""
        end
        out
      end
    end
  end
end
