# frozen_string_literal: true

require "uri"

module SlackTidy
  # Masks secrets in headers, URLs and free text before anything is logged or printed.
  module Redactor
    MASK = "[REDACTED]"
    SENSITIVE_HEADERS = %w[
      authorization x-api-key proxy-authorization x-amz-security-token x-amz-signature
      x-amz-content-sha256 x-amz-date cookie set-cookie
    ].freeze
    SENSITIVE_PARAMS = /(token|key|secret|signature|password|credential)/i
    TOKEN_PATTERNS = [
      /xox[abeprs]-[A-Za-z0-9-]+/,
      /sk-ant-[A-Za-z0-9_-]+/,
      %r{Bearer\s+[A-Za-z0-9._~+/=-]+}i,
      /AKIA[0-9A-Z]{16}/
    ].freeze

    module_function

    def headers(hash)
      hash.to_h.to_h do |name, value|
        [name, sensitive_header?(name) ? MASK : value]
      end
    end

    def sensitive_header?(name)
      name = name.to_s.downcase
      SENSITIVE_HEADERS.include?(name) || name.start_with?("x-amz-")
    end

    def text(string)
      TOKEN_PATTERNS.reduce(string.to_s) { |memo, pattern| memo.gsub(pattern, MASK) }
    end

    # Returns the URL without query string values for sensitive parameters.
    def url(value)
      uri = URI.parse(value.to_s)
      uri.userinfo = "#{uri.user}:#{MASK}" if uri.password
      uri.query = mask_query(uri.query) if uri.query
      uri.to_s
    rescue URI::InvalidURIError
      text(value)
    end

    # Masks only the password of a proxy URL, keeping the user name visible.
    def proxy(value)
      return value if value.nil?

      uri = URI.parse(value.to_s)
      uri.password = "***" if uri.password
      uri.to_s
    rescue URI::InvalidURIError
      "[unparseable proxy URL]"
    end

    def mask_query(query)
      query.split("&").map do |pair|
        key, = pair.split("=", 2)
        key =~ SENSITIVE_PARAMS ? "#{key}=#{MASK}" : pair
      end.join("&")
    end
    private_class_method :mask_query
  end
end
